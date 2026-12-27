// SPDX-License-Identifier: AGPL-3.0-only
/*
 * job.cpp: slicing jobs for the OrcaSlicer ABI shim (job_create … job_destroy).
 *
 * job_create reads the job document, builds libslic3r's config from the flat config
 * (libslic3r's defaults first, so a partial config works), and reads every model file,
 * so an unreadable model fails early (STL, OBJ, and 3MF, through Model::read_from_file; each
 * object in a 3MF is placed like a model of its own). job_run assembles the plate, places objects that
 * have no transform in a row centered on the bed (a transform is relative to the bed's center), then runs Print::process and
 * Print::export_gcode on the caller's thread with libslic3r's worker threads capped.
 *
 * Written for SlicerKit. Part of SlicerKitOrca (AGPL-3.0-only).
 */
#include "shim.hpp"

#include <libslic3r/BoundingBox.hpp>
#include <libslic3r/Exception.hpp>
#include <libslic3r/GCode/GCodeProcessor.hpp>
#include <libslic3r/GCode/ThumbnailData.hpp>
#include <libslic3r/Layer.hpp>
#include <libslic3r/Model.hpp>
#include <libslic3r/Print.hpp>
#include <libslic3r/PrintBase.hpp>
#include <libslic3r/Thread.hpp>
#include <libslic3r/TriangleMesh.hpp>

#include <tbb/global_control.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <unordered_map>

using namespace Slic3r;

namespace {

struct ObjectSpec {
    std::string name;
    std::string path;                     // a model file, or empty
    std::string mesh;                     // names an in-memory mesh, or empty
    bool has_transform = false;
    Transform3d transform = Transform3d::Identity();
    int copies = 1;
    std::unique_ptr<Model> model;         // the file's contents, read at job_create
};

struct VertexHash {
    size_t operator()(const std::array<uint32_t, 3> &key) const {
        size_t hash = key[0];
        hash = hash * 0x9e3779b97f4a7c15ull ^ key[1];
        hash = hash * 0x9e3779b97f4a7c15ull ^ key[2];
        return hash;
    }
};

struct Warning {
    std::string code;
    std::string message;
    std::vector<std::string> objects;
};

} // namespace

struct sk_job {
    sk_engine *engine = nullptr;
    DynamicPrintConfig config;
    std::vector<ObjectSpec> objects;
    std::map<std::string, TriangleMesh> meshes;
    std::string gcode_path;
    bool label_objects = true;
    std::string thumbnails;               // Orca's "thumbnails" value, such as "96x96/PNG"; empty for none
    int max_threads = 1;

    std::atomic<bool> cancelled{false};
    std::mutex mutex;                     // guards `active`
    Print *active = nullptr;              // the running print, for job_cancel

    bool has_result = false;
    double duration_s = 0, filament_mm = 0, filament_g = 0;
    int layers = 0;
    std::vector<Warning> warnings;
    std::string out_json;
};

namespace sk_orca {

namespace {

// libslic3r keeps some slicing state in process-wide globals (the brim and speed tables
// that Model::setExtruderParams and setPrintSpeedTable fill, the directories), so two
// prints running at once corrupt each other. Jobs take turns; one waiting for its turn
// still notices job_cancel.
std::timed_mutex g_slicing;

sk_status read_config(const json &document, DynamicPrintConfig &config) {
    reset_to_defaults(config);
    ConfigSubstitutionContext substitutions(ForwardCompatibilitySubstitutionRule::EnableSilent);
    for (const auto &[key, value] : document.items()) {
        if (!value.is_string())
            return fail(SK_ERR_INVALID_CONFIG, "job_create: setting \"" + key + "\" must be a string");
        if (config.def()->get(key) == nullptr)
            return fail(SK_ERR_INVALID_CONFIG, "job_create: unknown setting \"" + key + "\"");
        try {
            config.set_deserialize(key, value.get<std::string>(), substitutions);
        } catch (const std::exception &error) {
            return fail(SK_ERR_INVALID_CONFIG, "job_create: bad value for \"" + key + "\": " + error.what());
        }
    }
    return SK_OK;
}

// The ABI's transforms are 4x4, column-major (simd order), in millimeters.
bool read_transform(const json &value, Transform3d &out) {
    if (!value.is_array() || value.size() != 16) return false;
    Eigen::Matrix4d matrix;
    for (int column = 0; column < 4; ++column)
        for (int row = 0; row < 4; ++row) {
            const json &cell = value[column * 4 + row];
            if (!cell.is_number()) return false;
            matrix(row, column) = cell.get<double>();
        }
    out.matrix() = matrix;
    return true;
}

BoundingBoxf bed_box(const DynamicPrintConfig &config) {
    BoundingBoxf box;
    if (auto *area = config.option<ConfigOptionPoints>("printable_area"))
        for (const Vec2d &point : area->values) box.merge(point);
    if (!box.defined) box = BoundingBoxf(Vec2d(0, 0), Vec2d(200, 200));
    return box;
}

double printable_height(const DynamicPrintConfig &config) {
    if (auto *height = config.option<ConfigOptionFloat>("printable_height")) return height->value;
    return 0;
}

// Places every instance without an explicit transform in rows centered on the bed,
// 6 mm apart. A real arrange comes later (capability "arrange").
void place_on_bed(Model &model, const std::vector<bool> &placed_by_caller, const BoundingBoxf &bed) {
    const double gap = 6.0;
    struct Item { ModelObject *object; size_t instance; Vec2d size; };
    std::vector<Item> items;
    for (size_t i = 0; i < model.objects.size(); ++i) {
        if (placed_by_caller[i]) continue;
        ModelObject *object = model.objects[i];
        for (size_t k = 0; k < object->instances.size(); ++k) {
            BoundingBoxf3 box = object->instance_bounding_box(k, true);
            items.push_back({object, k, Vec2d(box.size().x(), box.size().y())});
        }
    }
    if (items.empty()) return;

    // Fill rows up to the bed's width, then center the whole block.
    const double bed_width = bed.size().x();
    std::vector<std::vector<size_t>> rows(1);
    double row_width = 0;
    for (size_t i = 0; i < items.size(); ++i) {
        double width = items[i].size.x();
        if (!rows.back().empty() && row_width + gap + width > bed_width) {
            rows.emplace_back();
            row_width = 0;
        }
        row_width += (rows.back().empty() ? 0 : gap) + width;
        rows.back().push_back(i);
    }
    std::vector<double> row_depth(rows.size(), 0), row_span(rows.size(), 0);
    double total_depth = 0;
    for (size_t r = 0; r < rows.size(); ++r) {
        for (size_t index : rows[r]) {
            row_depth[r] = std::max(row_depth[r], items[index].size.y());
            row_span[r] += (row_span[r] > 0 ? gap : 0) + items[index].size.x();
        }
        total_depth += (r > 0 ? gap : 0) + row_depth[r];
    }
    const Vec2d center = bed.center();
    double y = center.y() + total_depth / 2;
    for (size_t r = 0; r < rows.size(); ++r) {
        double x = center.x() - row_span[r] / 2;
        double row_center_y = y - row_depth[r] / 2;
        for (size_t index : rows[r]) {
            const Item &item = items[index];
            ModelInstance *instance = item.object->instances[item.instance];
            // The object is centered around its origin, so the offset is the footprint's center.
            instance->set_offset(Vec3d(x + item.size.x() / 2, row_center_y, instance->get_offset().z()));
            x += item.size.x() + gap;
        }
        y -= row_depth[r] + gap;
    }
}

// The first object instance that sticks out of the printable volume, or empty.
std::string first_outside(const Model &model, const BoundingBoxf &bed, double height) {
    const double tolerance = 0.01;
    for (const ModelObject *object : model.objects)
        for (size_t k = 0; k < object->instances.size(); ++k) {
            BoundingBoxf3 box = object->instance_bounding_box(k);
            if (box.min.x() < bed.min.x() - tolerance || box.min.y() < bed.min.y() - tolerance ||
                box.max.x() > bed.max.x() + tolerance || box.max.y() > bed.max.y() + tolerance ||
                (height > 0 && box.max.z() > height + tolerance))
                return object->name;
        }
    return {};
}

const char *stage_for(int percent) {
    if (percent < 15) return "slice";
    if (percent < 25) return "perimeters";
    if (percent < 50) return "infill";
    if (percent < 70) return "supports";
    return "gcode";
}

void set_if_defined(DynamicPrintConfig &config, const std::string &key, ConfigOption *option) {
    if (config.def()->get(key) != nullptr) config.set_key_value(key, option);
    else delete option;
}

// The name of the plate object a libslic3r object (a PrintObject or a ModelObject) belongs
// to, or empty.
std::string object_name(const ObjectBase *object) {
    if (auto *print_object = dynamic_cast<const PrintObject *>(object)) return print_object->model_object()->name;
    if (auto *model_object = dynamic_cast<const ModelObject *>(object)) return model_object->name;
    return {};
}

const PrintObject *print_object_with_id(const Print &print, size_t id) {
    for (const PrintObject *object : print.objects())
        if (object->id().id == id) return object;
    return nullptr;
}

// GCode::collect_layers_to_print throws SlicingErrors, one per object, and only for an
// object whose first layer has nothing to print.
ErrorDetail empty_first_layer(const Print &print, const SlicingErrors &errors) {
    ErrorDetail detail{"empty_first_layer", print.slicing_errors_message(errors)};
    for (const SlicingError &error : errors.errors_) {
        const PrintObject *object = print_object_with_id(print, error.objectId());
        if (object == nullptr) continue;
        detail.objects.push_back(object->model_object()->name);
        if (object->layer_count() > 0 && detail.height_mm < 0) detail.height_mm = object->get_layer(0)->print_z;
    }
    return detail;
}

ErrorDetail slicing_error(const Print &print, const SlicingError &error) {
    ErrorDetail detail{"slicing", error.what()};
    if (const PrintObject *object = print_object_with_id(print, error.objectId()))
        detail.objects.push_back(object->model_object()->name);
    return detail;
}

// Registers the running print for job_cancel; unregisters on scope exit.
struct ActivePrint {
    sk_job *job;
    ActivePrint(sk_job *job, Print *print) : job(job) {
        std::lock_guard<std::mutex> lock(job->mutex);
        job->active = print;
    }
    ~ActivePrint() {
        std::lock_guard<std::mutex> lock(job->mutex);
        job->active = nullptr;
    }
};

} // namespace

sk_status job_create(sk_engine *engine, const char *job_json, sk_job **out_job) {
    if (engine == nullptr || out_job == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_create: engine or out_job is NULL");
    *out_job = nullptr;
    try {
        json document = json::parse(job_json ? job_json : "");
        if (!document.is_object() || !document.contains("config") || !document["config"].is_object())
            return fail(SK_ERR_INVALID_ARGUMENT, "job_create: the job needs a \"config\" object");
        if (!document.contains("objects") || !document["objects"].is_array())
            return fail(SK_ERR_INVALID_ARGUMENT, "job_create: the job needs an \"objects\" array");
        const json outputs = document.value("outputs", json::object());
        const std::string gcode_path = outputs.value("gcode_path", std::string());
        if (gcode_path.empty())
            return fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"outputs\" needs a \"gcode_path\"");
        if (document["objects"].empty())
            return fail(SK_ERR_EMPTY_PLATE, "job_create: the plate has no objects");

        auto job = std::make_unique<sk_job>();
        job->engine = engine;
        job->gcode_path = gcode_path;
        const json options = document.value("options", json::object());
        job->label_objects = options.value("label_objects", true);
        job->max_threads = std::max(1, options.value("max_threads", engine->max_threads));
        for (const json &thumbnail : options.value("thumbnails", json::array())) {
            const int width = thumbnail.value("width", 0), height = thumbnail.value("height", 0);
            const std::string format = thumbnail.value("format", std::string("png"));
            static const std::map<std::string, std::string> formats = {{"png", "PNG"}, {"jpg", "JPG"}, {"qoi", "QOI"}};
            auto orca_format = formats.find(format);
            // Orca's own limit: each side under 1000 pixels.
            if (width < 1 || width > 999 || height < 1 || height > 999 || orca_format == formats.end())
                return fail(SK_ERR_INVALID_ARGUMENT, "job_create: thumbnails are 1 to 999 pixels a side, in png, jpg, or qoi");
            if (!job->thumbnails.empty()) job->thumbnails += ",";
            job->thumbnails += std::to_string(width) + "x" + std::to_string(height) + "/" + orca_format->second;
        }

        sk_status status = read_config(document["config"], job->config);
        if (status != SK_OK) return status;

        size_t index = 0;
        for (const json &item : document["objects"]) {
            ObjectSpec spec;
            spec.name = item.value("name", "Object " + std::to_string(index + 1));
            spec.path = item.value("path", std::string());
            spec.mesh = item.value("mesh", std::string());
            spec.copies = item.value("copies", 1);
            if (spec.copies < 1)
                return fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"" + spec.name + "\" needs at least one copy");
            if (item.contains("overrides") && !item["overrides"].empty())
                return fail(SK_ERR_UNSUPPORTED, "job_create: per-object overrides aren't supported yet");
            if (item.contains("transform")) {
                if (!read_transform(item["transform"], spec.transform))
                    return fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"" + spec.name + "\" has a bad transform");
                spec.has_transform = true;
            }
            if (spec.path.empty() == spec.mesh.empty())
                return fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"" + spec.name + "\" needs a \"path\" or a \"mesh\"");
            if (!spec.path.empty()) {
                try {
                    spec.model = std::make_unique<Model>(Model::read_from_file(spec.path, nullptr, nullptr, LoadStrategy::LoadModel));
                } catch (const std::bad_alloc &) {
                    throw;
                } catch (const std::exception &error) {
                    return fail(SK_ERR_UNREADABLE_MODEL, "job_create: can't read model at " + spec.path + ": " + error.what());
                }
                if (spec.model->objects.empty())
                    return fail(SK_ERR_UNREADABLE_MODEL, "job_create: no objects in " + spec.path);
            }
            job->objects.push_back(std::move(spec));
            ++index;
        }
        *out_job = job.release();
        clear_error();
        return SK_OK;
    } catch (const json::exception &error) {
        return fail(SK_ERR_INVALID_ARGUMENT, std::string("job_create: ") + error.what());
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "job_create: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("job_create: ") + error.what());
    } catch (...) {
        return fail(SK_ERR_INTERNAL, "job_create: unknown error");
    }
}

sk_status job_add_mesh(sk_job *job, const char *mesh_name, const float *vertices, size_t vertex_count,
                       const uint32_t *indices, size_t index_count) {
    if (job == nullptr || mesh_name == nullptr || vertices == nullptr || indices == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: a required argument is NULL");
    if (vertex_count == 0 || index_count == 0 || index_count % 3 != 0)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: the mesh needs vertices and whole triangles");
    try {
        // Identical vertices become one, as Orca's STL reader does: the slicer chains each
        // layer's outline along edges that triangles share, so a mesh sent as a triangle soup
        // (three vertices per triangle, as many importers give it) would leave the outlines
        // open and layers empty (h3ckman/SlicerKit#66). Triangles that collapse are dropped.
        indexed_triangle_set its;
        its.vertices.reserve(vertex_count);
        std::vector<int> joined(vertex_count);
        std::unordered_map<std::array<uint32_t, 3>, int, VertexHash> seen;
        seen.reserve(vertex_count);
        for (size_t i = 0; i < vertex_count; ++i) {
            float point[3];
            std::array<uint32_t, 3> key;
            for (int axis = 0; axis < 3; ++axis) {
                point[axis] = vertices[3 * i + axis];
                if (!std::isfinite(point[axis]))
                    return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: a vertex isn't a finite number");
                if (point[axis] == 0) point[axis] = 0;  // -0 and 0 are the same point
                std::memcpy(&key[axis], &point[axis], sizeof(float));
            }
            auto [entry, added] = seen.try_emplace(key, int(its.vertices.size()));
            if (added) its.vertices.emplace_back(point[0], point[1], point[2]);
            joined[i] = entry->second;
        }
        its.indices.reserve(index_count / 3);
        for (size_t i = 0; i < index_count; i += 3) {
            if (indices[i] >= vertex_count || indices[i + 1] >= vertex_count || indices[i + 2] >= vertex_count)
                return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: an index is out of range");
            const int a = joined[indices[i]], b = joined[indices[i + 1]], c = joined[indices[i + 2]];
            if (a == b || b == c || a == c) continue;
            its.indices.emplace_back(a, b, c);
        }
        if (its.indices.empty())
            return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: every triangle has zero area");
        job->meshes[mesh_name] = TriangleMesh(std::move(its));
        clear_error();
        return SK_OK;
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "job_add_mesh: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("job_add_mesh: ") + error.what());
    }
}

// A first cost model, to be calibrated on devices (docs/on-device.md): a fixed working
// set for libslic3r and its tables, plus a per-triangle cost; supports cost more.
sk_status job_estimate(sk_job *job, const char **out_estimate_json) {
    if (job == nullptr || out_estimate_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_estimate: job or out_estimate_json is NULL");
    *out_estimate_json = nullptr;
    try {
        size_t triangles = 0, instances = 0;
        json notes = json::array();
        for (const ObjectSpec &spec : job->objects) {
            instances += size_t(spec.copies);
            if (spec.model) {
                for (const ModelObject *object : spec.model->objects) triangles += object->facets_count();
            } else if (auto mesh = job->meshes.find(spec.mesh); mesh != job->meshes.end()) {
                triangles += mesh->second.facets_count();
            } else {
                notes.push_back("The mesh \"" + spec.mesh + "\" hasn't been added yet.");
            }
        }
        double peak = 150.0 * 1024 * 1024 + double(triangles) * 2048.0;
        const auto *supports = job->config.option<ConfigOptionBool>("enable_support");
        if (supports && supports->value) {
            peak *= 1.5;
            notes.push_back("Supports raise the estimate by half.");
        }
        job->out_json = json({{"triangles", triangles}, {"objects", instances},
                              {"peak_bytes_estimate", int64_t(peak)}, {"notes", notes}}).dump();
        *out_estimate_json = job->out_json.c_str();
        clear_error();
        return SK_OK;
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "job_estimate: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("job_estimate: ") + error.what());
    }
}

void job_cancel(sk_job *job) {
    if (job == nullptr) return;
    job->cancelled = true;
    std::lock_guard<std::mutex> lock(job->mutex);
    if (job->active) job->active->cancel();
}

sk_status job_run(sk_job *job, sk_progress_fn progress, sk_log_fn log, void *context) {
    if (job == nullptr) return fail(SK_ERR_INVALID_ARGUMENT, "job_run: job is NULL");
    job->has_result = false;
    job->warnings.clear();
    if (job->cancelled) return SK_ERR_CANCELLED;
    std::unique_lock<std::timed_mutex> turn(g_slicing, std::defer_lock);
    while (!turn.try_lock_for(std::chrono::milliseconds(50)))
        if (job->cancelled) return SK_ERR_CANCELLED;
    auto say = [&](sk_log_level level, const std::string &message) {
        if (log) log(context, level, message.c_str());
    };
    double reported = 0;
    auto report = [&](double fraction, const char *stage) {
        fraction = std::clamp(fraction, reported, 1.0);  // never goes backwards
        reported = fraction;
        if (progress) progress(context, fraction, stage);
    };

    bool wrote_file = false;
    try {
        report(0, "prepare");
        DynamicPrintConfig config = job->config;
        // No post-processing scripts on a phone; thumbnails only as the job asks for them,
        // drawn by render_thumbnails instead of the desktop's OpenGL view.
        set_if_defined(config, "post_process", new ConfigOptionStrings());
        set_if_defined(config, "thumbnails", new ConfigOptionString(job->thumbnails));
        set_if_defined(config, "gcode_label_objects", new ConfigOptionBool(job->label_objects));
        set_if_defined(config, "exclude_object", new ConfigOptionBool(job->label_objects));

        // The plate. A caller's transform places a model relative to the bed's center
        // (sk_engine.h), so apps needn't know where a printer's origin is.
        const BoundingBoxf bed = bed_box(config);
        Model model;
        std::vector<bool> placed_by_caller;
        for (const ObjectSpec &spec : job->objects) {
            std::vector<const ModelObject *> sources;
            std::unique_ptr<Model> from_mesh;
            if (spec.model) {
                for (const ModelObject *object : spec.model->objects) sources.push_back(object);
            } else {
                auto mesh = job->meshes.find(spec.mesh);
                if (mesh == job->meshes.end())
                    return fail(SK_ERR_INVALID_ARGUMENT, "job_run: no mesh named \"" + spec.mesh + "\" (job_add_mesh)");
                from_mesh = std::make_unique<Model>();
                from_mesh->add_object(spec.name.c_str(), "", TriangleMesh(mesh->second));
                sources.push_back(from_mesh->objects.front());
            }
            for (size_t part = 0; part < sources.size(); ++part) {
                ModelObject *object = model.add_object(*sources[part]);
                object->name = sources.size() == 1 ? spec.name : spec.name + " " + std::to_string(part + 1);
                object->clear_instances();
                if (!spec.has_transform) object->center_around_origin();
                for (int copy = 0; copy < spec.copies; ++copy) {
                    ModelInstance *instance = object->add_instance();
                    if (spec.has_transform) {
                        Geometry::Transformation transformation(spec.transform);
                        transformation.set_offset(transformation.get_offset() +
                                                  Vec3d(bed.center().x(), bed.center().y(), 0));
                        instance->set_transformation(transformation);
                    }
                }
                placed_by_caller.push_back(spec.has_transform);
            }
        }
        place_on_bed(model, placed_by_caller, bed);
        for (ModelObject *object : model.objects) object->ensure_on_bed();
        std::string outside = first_outside(model, bed, printable_height(config));
        if (!outside.empty())
            return fail(SK_ERR_OUTSIDE_BUILD_VOLUME, outside);

        // Once per process, Orca names its worker threads: it starts a task per core and waits
        // until all of them run at once. Under a cap below the number of cores that never
        // happens, and cancel can't end the wait, so it has to come before the cap. Every call
        // after the first returns at once; g_slicing keeps two from meeting.
        name_tbb_thread_pool_threads_set_locale();

        // Slice.
        std::unique_ptr<tbb::global_control> threads = std::make_unique<tbb::global_control>(
            tbb::global_control::max_allowed_parallelism, size_t(job->max_threads));
        Print print;
        print.set_plate_origin(Vec3d::Zero());
        const std::string printer_model = config.opt_string("printer_model");
        print.is_BBL_printer() = printer_model.rfind("Bambu Lab", 0) == 0;
        print.restart();
        ActivePrint active(job, &print);
        if (job->cancelled) return SK_ERR_CANCELLED;

        // Steps report their warnings through the status callback, some from worker threads.
        std::mutex step_warnings_mutex;
        std::vector<Warning> step_warnings;
        print.set_status_callback([&](const PrintBase::SlicingStatus &status) {
            constexpr unsigned warning_flags = PrintBase::SlicingStatus::UPDATE_PRINT_STEP_WARNINGS |
                                               PrintBase::SlicingStatus::UPDATE_PRINT_OBJECT_STEP_WARNINGS;
            if ((status.flags & warning_flags) != 0 && !status.text.empty()) {
                Warning warning{status.message_type == PrintStateBase::SlicingEmptyGcodeLayers ? "empty_layers" : "slice",
                                status.text, {}};
                if (status.flags & PrintBase::SlicingStatus::UPDATE_PRINT_OBJECT_STEP_WARNINGS)
                    if (const PrintObject *object = print_object_with_id(print, status.warning_object_id.id))
                        warning.objects.push_back(object->model_object()->name);
                std::lock_guard<std::mutex> lock(step_warnings_mutex);
                for (const Warning &seen : step_warnings)
                    if (seen.message == warning.message) return;
                step_warnings.push_back(std::move(warning));
                return;
            }
            if (status.percent >= 0) report(status.percent / 100.0, stage_for(status.percent));
        });
        print.apply(model, config);
        std::vector<StringObjectException> warnings;
        StringObjectException error = print.validate(&warnings);
        if (!error.string.empty()) {
            ErrorDetail detail{"validate", error.string};
            std::string name = object_name(error.object);
            if (!name.empty()) detail.objects.push_back(name);
            detail.setting = error.opt_key;
            return fail(SK_ERR_INVALID_CONFIG, detail);
        }
        for (const StringObjectException &warning : warnings) {
            if (warning.string.empty()) continue;
            say(SK_LOG_WARNING, warning.string);
            std::string name = object_name(warning.object);
            job->warnings.push_back({"validate", warning.string, name.empty() ? std::vector<std::string>() : std::vector<std::string>{name}});
        }
        if (print.empty())
            return fail(SK_ERR_OUTSIDE_BUILD_VOLUME, model.objects.empty() ? "" : model.objects.front()->name);

        // Brim and skirt sizing read these process-wide tables (as the desktop CLI sets them).
        Model::setExtruderParams(config, 1);
        Model::setPrintSpeedTable(config, print.config());

        report(0.01, "slice");
        // The steps' warnings go with the result, or explain a failure in the log.
        auto take_step_warnings = [&] {
            std::lock_guard<std::mutex> lock(step_warnings_mutex);
            for (Warning &warning : step_warnings) {
                say(SK_LOG_WARNING, warning.message);
                job->warnings.push_back(std::move(warning));
            }
            step_warnings.clear();
        };
        try {
            print.process();
        } catch (const SlicingErrors &errors) {
            take_step_warnings();
            return fail(SK_ERR_INVALID_CONFIG, empty_first_layer(print, errors));
        } catch (const SlicingError &error) {
            take_step_warnings();
            return fail(SK_ERR_INVALID_CONFIG, slicing_error(print, error));
        }

        GCodeProcessorResult result;
        wrote_file = true;
        const ConfigOptionStrings *colors = config.option<ConfigOptionStrings>("filament_colour");
        const std::string filament_color = colors && !colors->values.empty() ? colors->values.front() : std::string();
        ThumbnailsGeneratorCallback thumbnails = nullptr;
        if (!job->thumbnails.empty())
            thumbnails = [&model, &filament_color](const ThumbnailsParams &params) {
                return render_thumbnails(model, filament_color, params);
            };
        try {
            print.export_gcode(job->gcode_path, &result, thumbnails);
        } catch (const SlicingErrors &errors) {
            std::remove(job->gcode_path.c_str());
            take_step_warnings();
            return fail(SK_ERR_INVALID_CONFIG, empty_first_layer(print, errors));
        } catch (const SlicingError &error) {
            std::remove(job->gcode_path.c_str());
            take_step_warnings();
            return fail(SK_ERR_INVALID_CONFIG, slicing_error(print, error));
        }
        take_step_warnings();

        // Statistics.
        const auto normal = size_t(PrintEstimatedStatistics::ETimeMode::Normal);
        job->duration_s = result.print_statistics.modes[normal].time;
        job->filament_mm = print.print_statistics().total_used_filament;
        job->filament_g = print.print_statistics().total_weight;
        size_t layers = 0;
        for (const PrintObject *object : print.objects())
            layers = std::max(layers, object->layer_count());
        job->layers = int(layers);
        if (result.conflict_result) {
            const auto &conflict = *result.conflict_result;
            char height[32];
            std::snprintf(height, sizeof height, "%.2f", conflict._height);
            job->warnings.push_back({"path_conflict",
                                     "Toolpaths of " + conflict._objName1 + " and " + conflict._objName2 +
                                         " collide at " + height + " mm",
                                     {conflict._objName1, conflict._objName2}});
        }
        for (const auto &slice_warning : result.warnings)
            job->warnings.push_back({slice_warning.error_code.empty() ? "slice" : slice_warning.error_code,
                                     slice_warning.msg, {}});
        job->has_result = true;
        report(1, "gcode");
        clear_error();
        return SK_OK;
    } catch (const CanceledException &) {
        if (wrote_file) std::remove(job->gcode_path.c_str());
        return SK_ERR_CANCELLED;
    } catch (const std::bad_alloc &) {
        if (wrote_file) std::remove(job->gcode_path.c_str());
        return fail(SK_ERR_OUT_OF_MEMORY, "job_run: out of memory");
    } catch (const SlicingError &error) {
        if (wrote_file) std::remove(job->gcode_path.c_str());
        return fail(SK_ERR_INVALID_CONFIG, ErrorDetail{"slicing", error.what()});
    } catch (const std::exception &error) {
        if (wrote_file) std::remove(job->gcode_path.c_str());
        if (job->cancelled) return SK_ERR_CANCELLED;
        return fail(SK_ERR_INTERNAL, std::string("job_run: ") + error.what());
    } catch (...) {
        if (wrote_file) std::remove(job->gcode_path.c_str());
        return fail(SK_ERR_INTERNAL, "job_run: unknown error");
    }
}

sk_status job_result_json(sk_job *job, const char **out_json) {
    if (job == nullptr || out_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_result_json: job or out_json is NULL");
    *out_json = nullptr;
    if (!job->has_result)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_result_json: the job hasn't finished");
    try {
        json warnings = json::array();
        for (const Warning &warning : job->warnings) {
            json item = {{"code", warning.code}, {"message", warning.message}};
            if (!warning.objects.empty()) item["objects"] = warning.objects;
            warnings.push_back(std::move(item));
        }
        json result = {
            {"gcode_path", job->gcode_path},
            {"statistics", {{"duration_s", job->duration_s}, {"filament_mm", job->filament_mm},
                            {"filament_g", job->filament_g}, {"layers", job->layers}}},
            {"warnings", std::move(warnings)},
            {"resolved_settings_sha256", nullptr},
            {"preview_data_path", nullptr},
        };
        job->out_json = result.dump();
        *out_json = job->out_json.c_str();
        clear_error();
        return SK_OK;
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("job_result_json: ") + error.what());
    }
}

void job_destroy(sk_job *job) {
    delete job;
}

} // namespace sk_orca

// SPDX-License-Identifier: AGPL-3.0-only
/*
 * job.cpp: one slice, from its plate to the G-code file.
 *
 * job_create reads the job document, turns its settings back into PrusaSlicer's types, and reads
 * every model file, so a setting or a model that doesn't work fails early. job_run puts the models
 * on the plate, checks that they're all on it (PrusaSlicer would leave out what isn't and only
 * warn), and slices with PrusaSlicer's worker threads capped.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "picture.hpp"
#include "selection.hpp"
#include "shim.hpp"

#include <Slic3r/App/DisplayStrings.hpp>
#include <Slic3r/Biz/Algorithms/Bed.hpp>
#include <Slic3r/Biz/Algorithms/ClipperUtils.hpp>
#include <Slic3r/Biz/Algorithms/ExPolygon.hpp>
#include <Slic3r/Biz/Algorithms/Geometry/ConvexHull.hpp>
#include <Slic3r/Biz/Algorithms/Model.hpp>
#include <Slic3r/Biz/Algorithms/ModelObject.hpp>
#include <Slic3r/Biz/Algorithms/Polygon.hpp>
#include <Slic3r/Biz/Algorithms/Scaling.hpp>
#include <Slic3r/Biz/Algorithms/TriangleMesh.hpp>
#include <Slic3r/Biz/Config/ConfigLegacy.hpp>
#include <Slic3r/Biz/Config/ConfigSerialize.hpp>
#include <Slic3r/Biz/Config/GCodeMetadataJson.hpp>
#include <Slic3r/Biz/Format/STL.hpp>
#include <Slic3r/Domain/Bed.hpp>
#include <Slic3r/Domain/BedInstance.hpp>
#include <Slic3r/Domain/GCodeMetadata.hpp>
#include <Slic3r/Domain/Model.hpp>
#include <Slic3r/Domain/ModelInstance.hpp>
#include <Slic3r/Domain/ModelObject.hpp>
#include <Slic3r/Domain/Project.hpp>
#include <jthread/JThread.hpp>
#include <libslic3r/CanceledException.hpp>
#include <libslic3r/InitPrint.hpp>
#include <libslic3r/TriangleMeshSlicer.hpp>

#include <tbb/global_control.h>
#include <tbb/parallel_for.h>
#include <tbb/task_arena.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <filesystem>
#include <fstream>
#include <functional>
#include <future>
#include <limits>
#include <memory>
#include <mutex>
#include <numeric>
#include <optional>
#include <set>
#include <thread>
#include <tuple>
#include <unordered_map>

namespace sk_prusa {
namespace {

using namespace Slic3r::Domain;
namespace Algorithms = Slic3r::Biz::Algorithms;
namespace Slicing = Slic3r::Biz::Slicing;

struct Part {
    std::string name;
    std::string mesh_name;                  // in the job's meshes
    std::optional<Transform3d> transform;   // from the middle of the bed; none lets the engine place it
    int copies = 1;
};

struct Warning {
    std::string code;
    std::string message;
    std::vector<std::string> objects;
};

struct Result {
    double duration_s = 0, filament_mm = 0, filament_g = 0;
    uint32_t layers = 0;
    std::vector<Warning> warnings;
};

} // namespace
} // namespace sk_prusa

struct sk_job {
    std::optional<Slic3r::Domain::Preset::SelectedPreset> selection;
    std::vector<sk_prusa::Part> parts;
    std::map<std::string, Slic3r::Domain::TriangleMesh> meshes;
    std::string gcode_path;
    int max_threads = 1;
    // job_cancel sets it from any thread, and PrusaSlicer looks at it through a token.
    Slic3r::Biz::JThread::StopSource stop = std::make_unique<std::atomic<bool>>(false);
    std::optional<sk_prusa::Result> result;
    std::string out_json;
};

namespace sk_prusa {
namespace {

// ---------------------------------------------------------------- reading the job

[[noreturn]] void bad_job(const std::string &what) {
    throw Failure(SK_ERR_INVALID_ARGUMENT, "" + what);
}

// A model's name on one line. It's written into the G-code, where a line break in it would start a
// command.
std::string one_line(std::string name) {
    std::replace_if(name.begin(), name.end(), [](unsigned char each) { return each < 0x20 || each == 0x7f; }, ' ');
    return name;
}

// 4x4, column after column, in millimeters (abi/sk_engine.h).
Transform3d transform_from(const json &value, const std::string &name) {
    Transform3d transform = Transform3d::Identity();
    const auto is_number = [](const json &each) { return each.is_number(); };
    if (!value.is_array() || value.size() != 16 || !std::all_of(value.begin(), value.end(), is_number))
        bad_job("the transform of \"" + name + "\" isn't 16 numbers");
    for (int column = 0; column < 4; ++column)
        for (int row = 0; row < 4; ++row) transform.matrix()(row, column) = value[size_t(column * 4 + row)].get<double>();
    return transform;
}

std::string pictures_setting(const json &wanted) {
    static const std::map<std::string, std::string> formats = {{"png", "PNG"}, {"jpg", "JPG"}, {"qoi", "QOI"}};
    std::string text;
    for (const json &picture : wanted) {
        const int width = picture.value("width", 0), height = picture.value("height", 0);
        const auto format = formats.find(picture.value("format", std::string("png")));
        // PrusaSlicer's own limit.
        if (width < 1 || width > 999 || height < 1 || height > 999 || format == formats.end())
            bad_job("a picture is 1 to 999 pixels a side, in png, jpg or qoi");
        text += (text.empty() ? "" : ", ") + std::to_string(width) + "x" + std::to_string(height) + "/" + format->second;
    }
    return text;
}

// How the file labels its objects. A job that wants labels gets them, whatever the settings say: the
// firmware's own commands, or OctoPrint's comments where PrusaSlicer knows none for the firmware.
std::string labels_setting(bool is_wanted, const FlatSettings &settings) {
    if (!is_wanted) return "disabled";
    const auto value = [&](const char *key) {
        const auto found = settings.find(key);
        return found == settings.end() ? std::string() : found->second;
    };
    static const std::set<std::string> with_commands = {"marlin", "marlin2", "prusabuddy", "reprapfirmware", "klipper"};
    const bool has_commands = with_commands.contains(value("gcode_flavor"));
    const std::string style = value("gcode_label_objects");
    if (style.empty() || style == "disabled") return has_commands ? "firmware" : "octoprint";
    return style == "firmware" && !has_commands ? "octoprint" : style;
}

TriangleMesh mesh_from(const std::string &path) {
    auto mesh = Slic3r::Biz::load_stl(path);
    if (!mesh) throw Failure(SK_ERR_UNREADABLE_MODEL, "can't read the model at " + path + ": " + mesh.error());
    if (mesh->empty()) throw Failure(SK_ERR_UNREADABLE_MODEL, "there are no triangles in " + path);
    return std::move(*mesh);
}

struct PointHash {
    size_t operator()(const std::array<uint32_t, 3> &bits) const {
        size_t hash = bits[0];
        for (const uint32_t each : {bits[1], bits[2]}) hash = (hash * 0x9e3779b97f4a7c15ull) ^ each;
        return hash;
    }
};

// Equal vertices become one, as when PrusaSlicer reads an STL file: a layer's outline follows the
// edges that triangles share, and a triangle soup shares none (abi/sk_engine.h, job_add_mesh).
// Triangles that have no area left are dropped.
TriangleMesh mesh_from(const float *vertices, size_t vertex_count, const uint32_t *indices, size_t index_count) {
    const auto bad = [](const char *what) { return Failure(SK_ERR_INVALID_ARGUMENT, what); };
    indexed_triangle_set triangles;
    std::vector<int> joined(vertex_count);
    std::unordered_map<std::array<uint32_t, 3>, int, PointHash> seen;
    seen.reserve(vertex_count);
    for (size_t index = 0; index < vertex_count; ++index) {
        std::array<float, 3> point;
        for (size_t axis = 0; axis < 3; ++axis) {
            point[axis] = vertices[3 * index + axis];
            if (!std::isfinite(point[axis])) throw bad("a vertex isn't a finite number");
            if (point[axis] == 0) point[axis] = 0;      // -0 is the same place as 0
        }
        const auto [entry, is_new] = seen.try_emplace(std::bit_cast<std::array<uint32_t, 3>>(point), int(triangles.vertices.size()));
        if (is_new) triangles.vertices.emplace_back(point[0], point[1], point[2]);
        joined[index] = entry->second;
    }
    triangles.indices.reserve(index_count / 3);
    for (size_t index = 0; index < index_count; index += 3) {
        std::array<int, 3> corners;
        for (size_t corner = 0; corner < 3; ++corner) {
            if (indices[index + corner] >= vertex_count) throw bad("an index is out of range");
            corners[corner] = joined[indices[index + corner]];
        }
        if (corners[0] != corners[1] && corners[1] != corners[2] && corners[0] != corners[2])
            triangles.indices.push_back(corners);
    }
    if (triangles.indices.empty()) throw bad("every triangle has zero area");
    return Algorithms::TriangleMesh::construct(std::move(triangles));
}

// ---------------------------------------------------------------- the plate

struct Copy {
    ModelObject *object;
    ModelInstance *instance;
};

BoundingBox3d box_of(const Copy &copy) {
    return Algorithms::ModelObject::instance_bounding_box(*copy.object, *copy.instance);
}

// What parts need around them, in millimeters.
struct Room {
    double around = 0;      // for what's printed around a part in the first layer
    double between = 6;     // from one part to the next, as in PrusaSlicer's own command line

    // What stays free between two parts with that around them: at least 1 mm, so that it doesn't touch.
    double gap() const { return around > 0 ? std::max(1.0, between - 2 * around) : between; }
};

// Settings are the plate's, not a part's: with supports on, a part that needs none gets the room too.
Room room_for(const ConfigPackFDM &config, double nozzle, const Bed &bed) {
    const auto value = [&](const char *key) { return value_in_slice(config, key); };
    const auto number = [&](const char *key) { return value(key).get<double>(); };
    const std::string style = text_of(value("support_material_style")), brim = text_of(value("brim_type"));
    double expansion = number("support_material_first_layer_expansion");
    double raft_expansion = std::max(0.5, number("raft_first_layer_expansion"));
    double stretch = 0;
    if (style == "grid") {
        // Grid supports, and a raft with them, fill whole cells of their pattern (SupportGridPattern in
        // SupportMaterial.cpp): up to a cell and half a line more. Where the pattern is turned, so are
        // their corners, and those reach further. A width of 0 stands for the general one, and that at
        // 0 for one from the nozzle.
        double line = 0;
        for (const char *key : {"support_material_extrusion_width", "extrusion_width"})
            if (line <= 0) line = value(key).get<FloatOrPercentage>().get_abs_value(nozzle);
        if (line <= 0) line = 1.125 * nozzle;
        const double angle = number("support_material_angle") * M_PI / 180;
        const double corner = std::abs(std::sin(angle)) + std::abs(std::cos(angle));
        stretch = (number("support_material_spacing") + line) * corner + line / 2;
        expansion *= corner;
        raft_expansion *= corner;
    } else if (style == "organic") {
        // A branch stands on a foot of up to 7.5 mm (support_tree_bp_diameter). How far it leans out of
        // the part's outline isn't known before the slice, so it may still meet a neighbor.
        expansion += 7.5 / 2;
    }
    // What counts is the widest of these, not their sum: a raft and the supports beside it are widened
    // each for itself, there's no brim with a raft, and a part's supports are cut back to its own brim
    // (generate_raft_base in SupportCommon.cpp). A raft of one layer isn't widened for the first layer.
    Room room;
    if (text_of(value("support_material")) == "everywhere" || value("support_material_enforce_layers").get<int>() > 0)
        room.around = stretch + expansion;
    if (const int layers = value("raft_layers").get<int>(); layers > 0)
        room.around = std::max(room.around, stretch + number("raft_expansion") + (layers > 1 ? raft_expansion : 0));
    else if ((brim == "outer_only" || brim == "outer_and_inner") && number("brim_width") > 0)
        room.around = std::max(room.around, number("brim_width") + number("brim_separation"));
    // No part has that much around it on this bed, and PrusaSlicer's own coordinates end at about 2 m.
    if (room.around > bed.contour_aabb_extent().minCoeff() / 2) return {};
    if (value("complete_objects").get<bool>())
        room.between = std::max(room.between, config.printer.items.opt("extruder_clearance_radius").get<double>());
    return room;
}

// A part from above, with this much around it: its convex hull, with corners that stay corners, as in
// PrusaSlicer's rafts and supports. PrusaSlicer widens the part's real outline, so the tips of a part that
// isn't convex, such as a star, reach further than this. They can meet a neighbor, and on an almost full bed
// they and the skirt around them can pass its edge. So can organic supports: PrusaSlicer doesn't tell them where
// the bed ends. The part stands on the bed: what's below it is left out.
Polygons outline_of(const Copy &copy, double around) {
    const Polygon hull = Algorithms::ModelObject::convex_hull_2d(*copy.object, copy.instance->get_matrix());
    if (around == 0) return {hull};
    return Algorithms::ClipperUtils::offset(hull, float(around / SCALING_FACTOR));
}

// How much of the bed a part takes, with its middle in the middle.
Vec2d size_of(const Copy &copy, const Bed &bed, double around) {
    const BoundingBox3d box = box_of(copy);
    const Vec2d size(box.max.x() - box.min.x(), box.max.y() - box.min.y());
    const Vec2d middle((box.min.x() + box.max.x()) / 2, (box.min.y() + box.max.y()) / 2);
    // A part bigger than the bed is refused (fits), and may be too big for PrusaSlicer's coordinates.
    const Vec2d most = bed.contour_aabb_extent();
    if (around == 0 || size.x() > most.x() || size.y() > most.y()) return size;
    Vec2d half = size / 2;
    for (const Polygon &outline : outline_of(copy, around))
        for (const Point &point : outline.points)
            half = half.cwiseMax((Vec2d(double(point.x()), double(point.y())) * SCALING_FACTOR - middle).cwiseAbs());
    return 2 * half;
}

// Puts these in rows in the middle of the bed. Where they were before makes no difference, not even to the last
// digit of a size, which can decide whether a row is full.
void place(const std::vector<Copy> &copies, const Bed &bed, const Room &room) {
    for (const Copy &copy : copies) copy.instance->set_offset(Vec3d(0, 0, copy.instance->get_offset().z()));
    const double gap = room.gap();
    struct Row {
        std::vector<size_t> copies;
        double width = 0, depth = 0;
    };
    std::vector<Vec2d> sizes;
    std::vector<Row> rows;
    double depth = 0;
    for (size_t index = 0; index < copies.size(); ++index) {
        sizes.push_back(size_of(copies[index], bed, room.around));
        if (rows.empty() || rows.back().width + gap + sizes[index].x() > bed.contour_aabb_extent().x()) rows.emplace_back();
        Row &row = rows.back();
        row.width += (row.copies.empty() ? 0 : gap) + sizes[index].x();
        row.depth = std::max(row.depth, sizes[index].y());
        row.copies.push_back(index);
    }
    for (const Row &row : rows) depth += (depth > 0 ? gap : 0) + row.depth;
    double back = bed.center().y() + depth / 2;
    for (const Row &row : rows) {
        double left = bed.center().x() - row.width / 2;
        for (const size_t index : row.copies) {
            // Its middle is at its origin (job_run).
            ModelInstance &instance = *copies[index].instance;
            instance.set_offset(Vec3d(left + sizes[index].x() / 2, back - row.depth / 2, instance.get_offset().z()));
            left += sizes[index].x() + gap;
        }
        back -= row.depth + gap;
    }
}

// Whether a point is inside an outline or on its edge.
bool contains(const Vec2ds &outline, const Vec2d &point) {
    constexpr double tolerance = 0.01;
    bool is_inside = false;
    for (size_t index = 0; index < outline.size(); ++index) {
        const Vec2d &a = outline[index], &b = outline[(index + 1) % outline.size()];
        const Vec2d edge = b - a;
        const double along = edge.squaredNorm() > 0 ? std::clamp((point - a).dot(edge) / edge.squaredNorm(), 0.0, 1.0) : 0;
        if ((point - (a + along * edge)).norm() <= tolerance) return true;
        if ((a.y() > point.y()) != (b.y() > point.y()) && point.x() < a.x() + edge.x() * (point.y() - a.y()) / edge.y())
            is_inside = !is_inside;
    }
    return is_inside;
}

bool fits(const Copy &copy, const Bed &bed) {
    constexpr double tolerance = 0.01;
    // First with plain numbers: PrusaSlicer's own coordinates end about 2 m from the corner.
    const BoundingBox3d box = box_of(copy);
    const Vec2d middle = bed.center(), half = bed.contour_aabb_extent() / 2 + Vec2d(tolerance, tolerance);
    for (const Vec3d &corner : {box.min, box.max})
        if (std::abs(corner.x() - middle.x()) > half.x() || std::abs(corner.y() - middle.y()) > half.y()) return false;
    if (box.max.z() > bed.max_print_height() + tolerance) return false;
    const Polygon hull = Algorithms::ModelObject::convex_hull_2d(*copy.object, copy.instance->get_matrix());
    return std::all_of(hull.points.begin(), hull.points.end(), [&](const Point &point) {
        return contains(bed.contour(), Vec2d(double(point.x()) * SCALING_FACTOR, double(point.y()) * SCALING_FACTOR));
    });
}

// How far the skirt reaches from what it goes around, whose outline is this long: 0 without a skirt, and
// nothing when it's more than `most`. As in Print::_make_skirt, with the lines that a shortest length adds. That
// length counts 5% longer, for the round corners of a brim. Around parts that lean, the first layers' outline can
// be much shorter than this one, and a high shortest length then takes several lines more.
std::optional<double> skirt_reach(const ConfigPackFDM &config, double nozzle, double length, double most) {
    const auto value = [&](const char *key) { return value_in_slice(config, key); };
    const auto number = [&](const char *key) { return value(key).get<double>(); };
    const int lines = value("skirts").get<int>();
    if (lines <= 0 || (value("skirt_height").get<int>() <= 0 && text_of(value("draft_shield")) != "enabled")) return 0;
    double width = 0;
    for (const char *key : {"first_layer_extrusion_width", "perimeter_extrusion_width", "extrusion_width"})
        if (width <= 0) width = value(key).get<FloatOrPercentage>().get_abs_value(nozzle);
    if (width <= 0) width = 1.125 * nozzle;
    const double height = value("first_layer_height").get<FloatOrPercentage>().get_abs_value(number("layer_height"));
    const double spacing = width - height * (1 - M_PI / 4);
    if (spacing <= 0) return std::nullopt;      // PrusaSlicer refuses such a line
    const auto &filament = config.filament.front().items;
    double fed = height * spacing * filament.opt("extrusion_multiplier").get<double>();    // for each millimeter
    if (!config.printer.items.opt("use_volumetric_e").get<bool>())
        fed /= std::pow(filament.opt("filament_diameter").get<double>(), 2) * M_PI / 4;
    double middle = number("skirt_distance") - spacing / 2, used = 0;
    for (int line = 0; line < lines || used < 1.05 * number("min_skirt_length"); ++line) {
        middle += spacing;
        if (middle > most) return std::nullopt;
        used += (length + 2 * M_PI * middle) * fed;
    }
    return middle + width / 2;
}

// Whether the plate has this room: what's printed around these parts is on the bed, and so is the skirt around
// everything, and none of it comes close to what's printed around the other parts, which have a position.
bool has_room(const std::vector<Copy> &placed, const std::vector<Copy> &others, const ConfigPackFDM &config, double nozzle,
              const Bed &bed, const Room &room) {
    // First with plain numbers, as fits() does: a gap wider than the bed may be too big for the coordinates.
    if (room.gap() > bed.contour_aabb_extent().maxCoeff()) return false;
    for (const std::vector<Copy> *copies : {&placed, &others})
        if (!std::all_of(copies->begin(), copies->end(), [&](const Copy &copy) { return fits(copy, bed); })) return false;
    Polygons surroundings, everything, taken;
    for (const Copy &copy : placed) Slic3r::append(surroundings, outline_of(copy, room.around));
    everything = surroundings;
    for (const Copy &copy : others) {
        Slic3r::append(everything, outline_of(copy, room.around));
        Slic3r::append(taken, outline_of(copy, room.around + room.gap()));
    }
    if (!Algorithms::ClipperUtils::intersection(surroundings, taken).empty()) return false;

    const Polygon around_all = Algorithms::Geometry::convex_hull(everything);
    const double most = bed.contour_aabb_extent().minCoeff() / 2;
    const auto reach = skirt_reach(config, nozzle, around_all.length() * SCALING_FACTOR, most);
    if (!reach) return false;
    if (*reach > 0)
        Slic3r::append(surroundings, Algorithms::ClipperUtils::offset(around_all, float(*reach / SCALING_FACTOR), ClipperLib::jtRound, 0.1 / SCALING_FACTOR));
    Polygon area = Algorithms::Polygon::scaled(bed.contour());
    Algorithms::Polygon::make_counter_clockwise(area);
    constexpr double tolerance = 0.01;
    return Algorithms::ClipperUtils::diff(surroundings, Algorithms::ClipperUtils::offset(area, float(tolerance / SCALING_FACTOR))).empty();
}

// ---------------------------------------------------------------- what PrusaSlicer reports

// Its stages are finer than the ABI's.
const char *stage_of(Slicing::ProgressInfo info) {
    using Slicing::ProgressInfo;
    switch (info) {
    case ProgressInfo::GeneratingPerimeters: return "perimeters";
    case ProgressInfo::PreparingInfill:
    case ProgressInfo::MakingInfill: return "infill";
    case ProgressInfo::SearchingSupportSpots:
    case ProgressInfo::CheckingStability:
    case ProgressInfo::GeneratingSupportMaterial:
    case ProgressInfo::EstimatingCurledExtrusions:
    case ProgressInfo::CalculatingOverhangingPerimeters: return "supports";
    case ProgressInfo::GeneratingWipeTower:
    case ProgressInfo::GeneratingSkirtAndBrim:
    case ProgressInfo::GeneratingGCode: return "gcode";
    default: return "slice";
    }
}

std::vector<std::string> names_of(const Model &model, const std::optional<ObjectID> &id) {
    for (const ModelObject *object : model.objects)
        if (id && object->id() == *id) return {object->name};
    return {};
}

Failure failure_from(const Slicing::Error &error, const char *code, const Model &model, const ConfigPackFDM &config) {
    ErrorDetail detail{.code = code, .message = Slic3r::App::to_display_string(error, Project{}), .objects = names_of(model, error.model_object_id)};
    if (error.code == Slicing::ErrorCode::NoExtrusionInFirstLayer) {
        detail.code = "empty_first_layer";
        const auto height = config.print.items.opt("first_layer_height").get<FloatOrPercentage>();
        const double layer = config.print.items.opt("layer_height").get<double>();
        detail.height_mm = height.get_abs_value(layer);
    }
    if (error.item_keys.size() == 1) detail.setting = error.item_keys.front();
    return Failure(SK_ERR_INVALID_CONFIG, std::move(detail));
}

Warning warning_from(const Slicing::Warning &warning, const char *code, const Model &model) {
    using Slicing::WarningCode;
    Warning ours{code, Slic3r::App::to_display_string(warning, Project{}), names_of(model, warning.model_object_id)};
    if (warning.code == WarningCode::EmptyLayers) ours.code = "empty_layers";
    if (warning.code == WarningCode::ToolpathOutsideBuildVolume) ours.code = "toolpath_outside";
    if (warning.code == WarningCode::GCodeConflict) {
        ours.code = "path_conflict";
        const auto &names = std::get<Slicing::GCodeConflictWarningPayload>(warning.payload).object_names;
        ours.objects.assign(names.begin(), names.end());
    }
    return ours;
}

class Callbacks : public Slicing::IProcessCallbacks {
public:
    explicit Callbacks(std::function<void(const std::string &)> log) : log(std::move(log)) {}
    std::optional<Slicing::FDMResult> result;

    // Also called without moves or G-code when the plate is loaded.
    void on_fdm_result(Slicing::FDMResult &&value, SlicingId) override {
        const size_t moves = value.const_moves()->size(), bytes = value.const_gcode()->str().size();
        if (moves > 0) log("result: " + std::to_string(moves) + " moves, " + std::to_string(bytes) + " bytes of G-code");
        if (bytes > 0) result = std::move(value);
    }
    void on_sla_result(const SlicingId &, Slicing::SLAResult &&) override {}
    void on_sla_object(const SlicingId &, Slicing::Sla::Object &&) override {}
    void on_status(const Slicing::StatusUpdate, SlicingId) override {}
    void on_wipe_tower_geometry(Slicing::OptWipeTowerGeometry &&, SlicingId) override {}
    void on_generated_support_points(Slicing::GeneratedSupportPointsSnapshot &&, SlicingId) override {}
    Slicing::StatusCode get_status(const SlicingId) const override { return Slicing::StatusCode::Running; }

private:
    const std::function<void(const std::string &)> log;
};

// The G-code's pictures: the desktop app draws them on the graphics chip.
class Pictures : public Slicing::IThumbnailImageGenerator {
public:
    Pictures(const Model &model, Color color) : model(model), color(color) {}

    std::future<Slicing::ThumbnailImageResults> enqueue_thumbnail_requests(const Slicing::ThumbnailImageRequests &requests) override {
        Slicing::ThumbnailImageResults results;
        for (const auto &request : requests) {
            Images images;
            for (const Size &size : request.params.sizes)
                images.emplace_back(PixelFormat::RGBA8, size.width, size.height,
                                    draw_picture([this](const auto &visit) { triangles(visit); }, size.width, size.height, color));
            results.push_back({request.type, request.params.project_id, request.params.bed_instance_id, std::move(images)});
        }
        std::promise<Slicing::ThumbnailImageResults> done;
        done.set_value(std::move(results));
        return done.get_future();
    }
    void handle_enqueued_requests() override {}

private:
    const Model &model;
    const Color color;

    void triangles(const std::function<void(const Triangle &)> &visit) const {
        for (const ModelObject *object : model.objects)
            for (const ModelInstance *instance : object->instances)
                for (const ModelVolume *volume : object->volumes) {
                    const Transform3d matrix = instance->get_matrix() * volume->get_matrix();
                    const indexed_triangle_set &mesh = volume->mesh().its;
                    for (const auto &face : mesh.indices) {
                        Triangle triangle;
                        for (int corner = 0; corner < 3; ++corner) {
                            const Vec3d at = matrix * mesh.vertices[size_t(face[corner])].cast<double>();
                            triangle[size_t(corner)] = {at.x(), at.y(), at.z()};
                        }
                        visit(triangle);
                    }
                }
    }
};

// The two settings blocks at the G-code's end. PrusaSlicer's app also writes the time; here the
// same job gives the same file.
Slicing::SerializedConfig settings_blocks(const ConfigPack &config, const Preset::SelectedPresetMetadata &profiles) {
    const std::string tag = SK_PRUSA_TAG, prefix = "version_";
    const GCodeMetadata metadata{
        .general = {.producer = "PrusaSlicer", .producer_version = tag.starts_with(prefix) ? tag.substr(prefix.size()) : tag, .time = ""},
        .config = {.printer = profiles.hw_config,
                   .presets = {.vendor = profiles.hw_config.vendor_id, .repo_id = profiles.hw_config.repo_id,
                               .version = profiles.hw_config.repo_version, .printer = profiles.printer, .print = profiles.print,
                               .tools = profiles.tools, .materials = profiles.materials}},
        .presets = config,
        .project = {.id = "slicerkit"},
        .stats = {},
    };
    nlohmann::ordered_json document;
    to_json(document, metadata);
    return {.json = Slic3r::Biz::beautify_json(document, 2, 14), .ini = Slic3r::Biz::serialize_as_legacy_config(config, profiles.hw_config)};
}

std::string sentence_list(const std::vector<std::string> &names) {
    std::string text;
    for (size_t index = 0; index < names.size(); ++index)
        text += (index == 0 ? "" : index + 1 == names.size() ? " and " : ", ") + names[index];
    return text;
}

// ---------------------------------------------------------------- slicing

// Does something again and again, on a thread of its own, until it's destroyed.
class Repeater {
public:
    Repeater(std::chrono::milliseconds pause, std::function<void()> work)
        : m_thread([this, pause, work = std::move(work)] {
              std::unique_lock lock(m_mutex);
              while (!m_ended.wait_for(lock, pause, [this] { return m_is_done; })) work();
          }) {}
    ~Repeater() {
        {
            const std::lock_guard lock(m_mutex);
            m_is_done = true;
        }
        m_ended.notify_one();
        m_thread.join();
    }
    Repeater(const Repeater &) = delete;
    Repeater &operator=(const Repeater &) = delete;

private:
    std::mutex m_mutex;
    std::condition_variable m_ended;
    bool m_is_done = false;
    std::thread m_thread;   // last, since it uses the others
};

Result slice(sk_job &job, sk_progress_fn progress, sk_log_fn log, void *context) {
    // Progress and warnings come from PrusaSlicer's worker threads.
    std::mutex mutex;
    double reported = 0;
    // PrusaSlicer goes back from 89 to 88 percent, and each object starts again.
    const auto report = [&](double fraction, const char *stage) {
        const std::lock_guard lock(mutex);
        reported = std::clamp(fraction, reported, 1.0);
        if (progress) progress(context, reported, stage);
    };
    Result result;
    const auto warn = [&](Warning warning) {
        const std::lock_guard lock(mutex);
        for (const Warning &before : result.warnings)
            if (before.message == warning.message && before.objects == warning.objects) return;
        if (log) log(context, SK_LOG_WARNING, warning.message.c_str());
        result.warnings.push_back(std::move(warning));
    };
    const auto stop_if_cancelled = [&] {
        if (job.stop->load()) throw Slicing::CanceledException();
    };
    stop_if_cancelled();
    report(0, "prepare");

    const ConfigPack pack = job.selection->config();
    const auto &config = std::get<ConfigPackFDM>(pack);
    const Preset::SelectedPresetMetadata profiles = job.selection->metadata();
    const auto outline = config.printer.items.opt("bed_shape").get<Vec2ds>();
    const Bed bed = Bed::create({
        .type = Algorithms::Bed::detect_bed_type_from_contour(outline),
        .contour = outline,
        .contour_mesh = Algorithms::Bed::bed_contour_as_its(outline),
        .max_print_height = float(config.printer.items.opt("max_print_height").get<double>()),
    });

    Model model;
    std::vector<Copy> copies, to_place, others;
    for (const Part &part : job.parts) {
        const auto mesh = job.meshes.find(part.mesh_name);
        if (mesh == job.meshes.end())
            throw Failure(SK_ERR_INVALID_ARGUMENT, "no mesh named \"" + part.mesh_name + "\" (job_add_mesh)");
        ModelObject *object = Algorithms::Model::add_object(&model, part.name.c_str(), "", TriangleMesh(mesh->second));
        if (!part.transform) Algorithms::ModelObject::center_around_origin(*object);
        for (int copy = 0; copy < part.copies; ++copy) {
            copies.push_back({object, object->add_instance()});
            if (part.transform) {
                Transformation transformation(*part.transform);
                transformation.set_offset(transformation.get_offset() + Vec3d(bed.center().x(), bed.center().y(), 0));
                copies.back().instance->set_transformation(transformation);
                others.push_back(copies.back());
            } else {
                to_place.push_back(copies.back());
            }
        }
    }
    // Before anything is measured: what's below the bed doesn't count.
    for (ModelObject *object : model.objects) Algorithms::ModelObject::ensure_on_bed(*object);
    const double nozzle = nozzle_diameter(profiles.hw_config);
    const Room room = room_for(config, nozzle, bed);
    place(to_place, bed, room);
    // Without that room, they're placed closer together. PrusaSlicer then warns if paths cross.
    const bool is_wider = room.around > 0 || room.between > Room{}.between;
    if (is_wider && !has_room(to_place, others, config, nozzle, bed, room)) place(to_place, bed, Room{});
    BedInstance plate(bed);
    for (const Copy &copy : copies) {
        if (!fits(copy, bed)) throw Failure(SK_ERR_OUTSIDE_BUILD_VOLUME, ErrorDetail{.code = "outside_build_volume", .message = copy.object->name, .objects = {copy.object->name}});
        plate.model_instances.push_back(copy.instance);
    }
    if (config.print.items.opt("complete_objects").get<bool>() && copies.size() > 1) {
        std::vector<std::string> names;
        for (const ModelObject *object : model.objects) names.push_back(object->name);
        warn({"print_head_clearance",
              "PrusaSlicer doesn't check whether the print head hits a finished object when it prints one at a time. "
              "Make sure there's room for it around " + sentence_list(names) + (names.size() == 1 ? " and its copies." : "."), names});
    }

    const SlicingId id{1, 1};
    Callbacks callbacks([&](const std::string &message) {
        const std::lock_guard lock(mutex);
        if (log) log(context, SK_LOG_DEBUG, message.c_str());
    });
    const auto print = Slicing::init_print(profiles.hw_config.technology, callbacks, id);
    print->stop_token = Slic3r::Biz::JThread::StopToken(job.stop);
    // The preview of all toolpaths is for a window, and takes gigabytes on a large plate.
    print->preview_before_gcode = false;
    // PrusaSlicer reports 90% when it begins to write the G-code, and nothing more until it's done.
    // SlicerKit looks ahead for memory at each report, so the last one is repeated until then.
    std::optional<Repeater> writing;
    print->progress_callback = [&](Slicing::Progress now) {
        report(now.progress.value / 100, stage_of(now.progress_info));
        if (progress && now.progress_info == Slicing::ProgressInfo::GeneratingGCode && !writing)
            writing.emplace(std::chrono::milliseconds(20), [&] { report(0, "gcode"); });
    };
    print->append_warning_callback = [&](const Slicing::Warning &warning) { warn(warning_from(warning, "slice", model)); };
    try {
        // update() returns its errors, and slice() doesn't look at them.
        const auto updated = print->update(model, pack, plate, profiles, [&](const auto &) { return settings_blocks(pack, profiles); });
        if (const auto *invalid = std::get_if<Slicing::ApplyStatus::InvalidData>(&updated.status)) {
            if (invalid->errors.empty()) throw Failure(SK_ERR_INTERNAL, "PrusaSlicer refused the plate and didn't say why");
            throw failure_from(invalid->errors.front(), "validate", model, config);
        }
        if (std::holds_alternative<Slicing::ApplyStatus::Empty>(updated.status))
            throw Failure(SK_ERR_EMPTY_PLATE, "nothing on the plate can be printed");
        if (const auto *changed = std::get_if<Slicing::ApplyStatus::Changed>(&updated.status))
            for (const Slicing::Warning &warning : changed->warrnings) warn(warning_from(warning, "validate", model));
        stop_if_cancelled();
        report(0.01, "slice");
        Pictures pictures(model, color_from(config.filament.front().items.opt("filament_colour").get<std::string>()));
        print->slice(id, pictures, std::nullopt);
        writing.reset();
    } catch (const Slicing::Exception &error) {
        throw failure_from(error.error(), "slicing", model, config);
    }
    stop_if_cancelled();
    if (!callbacks.result) throw Failure(SK_ERR_INTERNAL, "PrusaSlicer gave no G-code and didn't say why");

    const auto &statistics = std::get<FullPrintStatistics>(callbacks.result->print_statistics);
    result.duration_s = statistics.normal_mode_time.time;
    result.filament_mm = statistics.total_used_filament_mm;
    result.filament_g = statistics.total_used_filament_g;
    for (const auto &move : *callbacks.result->const_moves())
        if (move.is_extrusion()) result.layers = std::max(result.layers, move.layer_id + 1);

    const std::string &gcode = callbacks.result->const_gcode()->str();
    std::ofstream file(job.gcode_path, std::ios::binary);
    file.write(gcode.data(), std::streamsize(gcode.size()));
    file.close();
    if (!file) {
        std::error_code ignored;
        std::filesystem::remove(job.gcode_path, ignored);
        throw Failure(SK_ERR_IO, "can't write " + job.gcode_path);
    }
    report(1, "gcode");
    return result;
}

} // namespace

// The threading library can lose a cap of one that follows a higher one: the other threads then
// spin with nothing to do. In an arena with one place no other thread can join.
void with_threads(int max_threads, const std::function<void()> &work) {
    catch_failed_checks();
    const tbb::global_control cap(tbb::global_control::max_allowed_parallelism, size_t(std::max(1, max_threads)));
    tbb::task_arena arena(std::max(1, max_threads));
    arena.execute(work);
}

// ---------------------------------------------------------------- the ABI's calls

sk_status job_create(sk_engine *engine, const char *job_json, sk_job **out_job) {
    if (engine == nullptr || out_job == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_create: engine or out_job is NULL");
    *out_job = nullptr;
    return guarded("job_create", [&] {
        const json document = json::parse(job_json ? job_json : "");
        if (!document.is_object() || !document.contains("config") || !document["config"].is_object())
            bad_job("the job needs a \"config\" object");
        if (!document.contains("objects") || !document["objects"].is_array())
            bad_job("the job needs an \"objects\" array");
        auto job = std::make_unique<sk_job>();
        job->gcode_path = document.value("outputs", json::object()).value("gcode_path", std::string());
        if (job->gcode_path.empty()) bad_job("\"outputs\" needs a \"gcode_path\"");
        if (document["objects"].empty()) throw Failure(SK_ERR_EMPTY_PLATE, "the plate has no objects");

        const json options = document.value("options", json::object());
        job->max_threads = std::max(1, options.value("max_threads", engine->max_threads));
        FlatSettings settings = flat_settings(document["config"]);
        // The engine decides these: the pictures and the labels are the job's, a phone runs no
        // scripts, and an app asks for G-code that can be read.
        settings["thumbnails"] = pictures_setting(options.value("thumbnails", json::array()));
        settings["gcode_label_objects"] = labels_setting(options.value("label_objects", true), settings);
        settings["post_process"] = "";
        settings["binary_gcode"] = "0";
        job->selection = selection_from(settings);

        for (const json &item : document["objects"]) {
            Part part;
            part.name = one_line(item.value("name", "Object " + std::to_string(job->parts.size() + 1)));
            part.copies = item.value("copies", 1);
            if (part.copies < 1) bad_job("\"" + part.name + "\" needs at least one copy");
            if (item.contains("overrides") && !item["overrides"].empty())
                throw Failure(SK_ERR_UNSUPPORTED, "settings for one object aren't supported yet");
            if (item.contains("transform")) part.transform = transform_from(item["transform"], part.name);
            const std::string path = item.value("path", std::string()), mesh = item.value("mesh", std::string());
            if (path.empty() == mesh.empty()) bad_job("\"" + part.name + "\" needs a \"path\" or a \"mesh\"");
            part.mesh_name = path.empty() ? "mesh " + mesh : "file " + path;
            if (!path.empty() && !job->meshes.contains(part.mesh_name)) job->meshes[part.mesh_name] = mesh_from(path);
            job->parts.push_back(std::move(part));
        }
        *out_job = job.release();
    });
}

sk_status job_add_mesh(sk_job *job, const char *mesh_name, const float *vertices, size_t vertex_count,
                       const uint32_t *indices, size_t index_count) {
    if (job == nullptr || mesh_name == nullptr || vertices == nullptr || indices == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: a required argument is NULL");
    if (vertex_count == 0 || index_count == 0 || index_count % 3 != 0)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: the mesh needs vertices and whole triangles");
    return guarded("job_add_mesh", [&] {
        job->meshes[std::string("mesh ") + mesh_name] = mesh_from(vertices, vertex_count, indices, index_count);
    });
}

/// The mesh's points where the part stands.
static std::vector<Vec3d> placed(const TriangleMesh &mesh, const std::optional<Transform3d> &transform) {
    std::vector<Vec3d> points;
    points.reserve(mesh.its.vertices.size());
    for (const auto &vertex : mesh.its.vertices) {
        points.push_back(vertex.cast<double>());
        if (transform) points.back() = *transform * points.back();
    }
    return points;
}

/// Where a part stands, how large it is, and how much of its surface is level.
struct Levels {
    double top = 0;                         // what faces up, which is as much as what faces down
    Vec3d foot = Vec3d::Zero();             // below its middle, at its lowest point
    double width = 0, height = 0;           // the longer side, and up

    Levels(const TriangleMesh &mesh, const std::vector<Vec3d> &points) {
        for (const auto &face : mesh.its.indices)
            top += std::abs((points[face[1]] - points[face[0]]).cross(points[face[2]] - points[face[0]]).z()) / 4;
        if (points.empty()) return;
        Vec3d low = points.front(), high = low;
        for (const Vec3d &point : points) {
            low = low.cwiseMin(point);
            high = high.cwiseMax(point);
        }
        foot = Vec3d((low.x() + high.x()) / 2, (low.y() + high.y()) / 2, low.z());
        width = std::max(high.x() - low.x(), high.y() - low.y());
        height = high.z() - low.z();
    }
};

/// How far the loop turns at the point after this one, in radians, counterclockwise.
static double turn_after(const Polygon &loop, size_t index) {
    const auto at = [&](size_t next) -> Vec2d { return loop.points[(index + next) % loop.points.size()].cast<double>(); };
    const Vec2d in = at(1) - at(0), out = at(2) - at(1);
    return std::atan2(in.x() * out.y() - in.y() * out.x(), in.dot(out));
}

/// The points where a loop turns. Many meshes have others too, along straight sides.
static size_t bends(const Polygon &loop) {
    size_t count = 0;
    for (size_t index = 0; index < loop.points.size(); ++index) count += std::abs(turn_after(loop, index)) > 0.001;
    return count;
}

/// How many corners PrusaSlicer leaves in an outline. It smooths outlines, so a smooth part has about
/// one corner per millimeter, however fine its triangles are, and a small hole has as many as keep it
/// within the tolerance.
struct Smoothing {
    double per_millimeter = 1;
    double tolerance = 0;                   // millimeters

    /// On a rough surface the corners stay: up to about twice as many, by the angle that its
    /// triangles make with each other. Level faces have no part in an outline, so they don't count.
    Smoothing(const TriangleMesh &mesh, const std::vector<Vec3d> &points, double tolerance) : tolerance(tolerance) {
        const auto &faces = mesh.its.indices;
        double area = 0;
        std::vector<Vec3d> normals;
        std::vector<std::tuple<int, int, int>> sides;       // the two points of a triangle's side, and the triangle
        normals.reserve(faces.size());
        sides.reserve(3 * faces.size());
        for (const auto &face : faces) {
            const Vec3d &a = points[face[0]], &b = points[face[1]], &c = points[face[2]];
            normals.push_back((b - a).cross(c - a));
            const double length = normals.back().norm();
            if (length > 0) normals.back() /= length;
            if (std::abs(normals.back().z()) > 0.9999) continue;
            area += length / 2;
            for (int i = 0; i < 3; ++i)
                sides.emplace_back(std::min(face[i], face[(i + 1) % 3]), std::max(face[i], face[(i + 1) % 3]), int(normals.size()) - 1);
        }
        std::sort(sides.begin(), sides.end());
        double turned = 0;                  // radians, times the length of the side
        for (size_t i = 1; i < sides.size(); ++i) {
            const auto &[from, to, face] = sides[i];
            const auto &[other_from, other_to, other_face] = sides[i - 1];
            if (from != other_from || to != other_to) continue;
            turned += std::acos(std::clamp(normals[face].dot(normals[other_face]), -1.0, 1.0)) * (points[from] - points[to]).norm();
        }
        if (area > 0) per_millimeter = std::min(2.2, 1 + 0.4 * turned / area);
        if (!is_on(tolerance)) per_millimeter *= 1.3;
    }

    static bool is_on(double tolerance) { return tolerance >= 0.004; }

    /// The corners that stay of a loop that's `length` millimeters around.
    double corners(const Polygon &loop, double length, bool is_hole) const {
        // A chord of a circle that's `tolerance` from it is sqrt(8 * radius * tolerance) long. The walls
        // around a small hole are longer than its outline. Those in a small pin are shorter, and take less.
        const double as_circle = is_hole ? std::sqrt(2 * M_PI * length / (8 * std::max(tolerance, 0.004))) : 0;
        // Points along a hole's straight side aren't corners. In a part's own outline they count, since
        // the fit was made with them.
        const size_t turns = is_hole ? bends(loop) : loop.points.size();
        return std::min(double(turns), std::max(length * per_millimeter, as_circle));
    }
};

/// The arcs that the walls around a hole make at its sharp corners. An arc has as many corners as keep it
/// within the tolerance. So the walls around a square hole have about as many as those around a round one.
class Arcs {
public:
    /// For up to so many walls, `spacing` apart.
    Arcs(int walls, double spacing, double tolerance) : m_sums(1, 0) {
        for (int wall = 0; wall < walls; ++wall) {
            const double radius = (wall + 0.5) * spacing;
            m_steps.push_back(2 * std::acos(std::clamp(1 - std::max(tolerance, 0.004) / radius, 0.0, 1.0)));
            m_sums.push_back(m_sums.back() + 1 / m_steps.back());
        }
    }

    /// The corners that this many walls around a hole have together, beyond the hole's own.
    double corners(const Polygon &hole, int walls) const {
        double sum = 0;
        for (size_t index = 0; index < hole.points.size(); ++index) {
            // Holes go around clockwise. At a turn the other way, the walls meet in a corner. Turns of up
            // to 30 degrees are a round hole's own.
            const double turn = -turn_after(hole, index);
            if (turn < M_PI / 6) continue;
            // The first walls are too close to the corner to have more than one there.
            const auto first = std::partition_point(m_steps.begin(), m_steps.begin() + walls, [&](double step) { return step >= turn; });
            sum += turn * (m_sums[size_t(walls)] - m_sums[size_t(first - m_steps.begin())]);
        }
        return sum;
    }

private:
    std::vector<double> m_steps;            // radians from one corner of an arc to the next, for each wall
    std::vector<double> m_sums;             // of 1 / step, for the walls before each one
};

/// What straight infill lines take, in bytes, in layers with outlines of this length together. A
/// line is about two moves however long it is, and it ends at the outline. So thin walls and small
/// parts take as much as thick ones with the same outline. `spacing` is from the middle of one line
/// to the next at 100%.
static double line_bytes(double outline, double density, double spacing) { return outline * density / spacing * 475; }

/// The part of the lines that PrusaSlicer hooks onto the outline clockwise, where they end too far from
/// the next one to be connected. Fewer do where lines are close together.
static double hooked_part(const std::string &pattern, double density) {
    if (density <= 0) return 0;
    const double part = pattern == "triangles" || pattern == "cubic" ? 0.06
                        : pattern == "hilbertcurve" ? 0.05
                        : pattern == "stars" || pattern == "honeycomb" ? 0.036
                        : pattern == "octagramspiral" || pattern == "archimedeanchords" ? 0.02
                        : pattern == "adaptivecubic" ? 0.011
                        : pattern == "gyroid" || pattern == "3dhoneycomb" ? 0.01 : 0;
    return part / std::pow(density, 0.3);
}

/// What infill takes, in bytes, for a part whose layers have outlines of this length and this area
/// together, `sparse` of it with infill at this density.
static double infill_bytes(const std::string &pattern, double area, double sparse, double outline, double density, double layer,
                           double spacing, double corners_per_millimeter) {
    const double lines = area * density / spacing;      // their length
    // Cells and curves get closer as they get denser, so they grow with the square.
    const double cells = sparse * std::pow(density / spacing, 2);
    const double straight = line_bytes(outline, density, spacing);
    if (pattern == "adaptivecubic") return straight + cells * 4.5;
    // Where the outline cuts cells and corners, there are more moves than at a straight line's end.
    const double cut_cells = outline * density / spacing * 880;
    if (pattern == "honeycomb") return cut_cells + cells * 530;
    if (pattern == "3dhoneycomb") return straight + cells * 840;
    if (pattern == "hilbertcurve") return cut_cells + cells * 450;
    // A wave is as many points as keep it within a tolerance.
    if (pattern == "gyroid") return straight + sparse * std::pow(density / spacing, 4.0 / 3) / std::pow(std::min(spacing / 2, 0.2), 2.0 / 3) * 310;
    // Only where something above needs holding up.
    if (pattern == "supportcubic") return outline * density / spacing * 220;
    if (pattern == "lightning") return outline * density / spacing * 110 + sparse * density / spacing * 14;
    // A long spiral that the outline cuts into pieces. How many there are hardly depends on the density.
    if (pattern == "archimedeanchords") return lines * 130 + outline / spacing * 200;
    // Eight corners a turn, whatever the turn's size.
    if (pattern == "octagramspiral") return outline * density / spacing * 650 + std::pow(area * layer, 2.0 / 3) * density / spacing / layer * 1800;
    // Its lines follow the outline.
    if (pattern == "concentric") return lines * 260 * std::min(1.0, corners_per_millimeter);
    return straight;
}

/// The closed surfaces of a mesh. A solid part is one, and a hollow one has another inside.
struct Surfaces {
    std::vector<int> of_face;               // the surface that each triangle is of
    std::map<int, double> volumes;          // cubic millimeters, below zero when a surface faces inward

    explicit Surfaces(const TriangleMesh &mesh) {
        const auto &faces = mesh.its.indices;
        std::vector<int> parent(mesh.its.vertices.size());
        std::iota(parent.begin(), parent.end(), 0);
        const auto root = [&](int vertex) {
            while (parent[vertex] != vertex) vertex = parent[vertex] = parent[parent[vertex]];
            return vertex;
        };
        for (const auto &face : faces)
            for (const int i : {1, 2}) parent[root(face[i])] = root(face[0]);
        of_face.reserve(faces.size());
        for (const auto &face : faces) {
            const auto corner = [&](int i) -> Vec3d { return (mesh.its.vertices[face[i]] - mesh.its.vertices[0]).cast<double>(); };
            of_face.push_back(root(face[0]));
            volumes[of_face.back()] += corner(0).dot(corner(1).cross(corner(2))) / 6;
        }
    }

    double whole() const {
        double sum = 0;
        for (const auto &[surface, volume] : volumes) sum += volume;
        return sum;
    }
};

/// What a layer is made of, which decides what's inside its walls.
struct Shell {
    double walls = 0;                       // millimeters that the walls take from each side
    int wall_count = 1;
    double top = 0, bottom = 0;             // millimeters below and above a surface that are solid
    double next = 0;                        // millimeters to the layer above, when its tops are ironed
    double small_area = 0;                  // square millimeters: a place this small is solid too
    double narrow = 0;                      // millimeters: a place no wider than this gets no infill lines
    bool has_tables_on_tops = false, has_tables_on_bed = false;     // by the patterns there
    double top_line = 0;                    // millimeters from one line on a top to the next
    double angle = 0;                       // radians: the infill's direction
    double ironing_line = 0;                // millimeters from one of ironing's lines to the next, 0 without ironing
    double ironing_inset = 0;               // millimeters that ironing stays away from the outline
    bool irons_solid = false;               // all solid places, not only the tops
    bool is_solid = false;                  // no layer has sparse infill
    double lines = 0;                       // sparse infill lines that end at each millimeter of an outline, 0 if none is hooked
    bool has_bridges = false;               // the first solid layer over sparse infill is a bridge
    int solid_every = 0;                    // so many layers from one solid one inside a part to the next, or 0
};

/// The pieces that PrusaSlicer's monotonic patterns cut a place into, where lines lie `spacing` apart in
/// this direction. A piece is as many lines side by side as have nothing between them, so a hole
/// ends one piece and starts others: up to three for each hole.
static size_t pieces(const ExPolygon &place, double angle, double spacing) {
    std::vector<Vec2d> points;
    std::vector<std::pair<size_t, size_t>> loops;           // the first point, and the one after the last
    const double cosine = std::cos(angle), sine = std::sin(angle);
    const auto add = [&](const Polygon &loop) {
        const size_t first = points.size();
        for (const auto &point : loop.points) {
            const Vec2d at = point.cast<double>() * Slic3r::Biz::Algorithms::Scaling::SCALING_FACTOR;
            points.emplace_back(at.x() * cosine + at.y() * sine, at.y() * cosine - at.x() * sine);
        }
        loops.emplace_back(first, points.size());
    };
    add(place.contour);
    for (const Polygon &hole : place.holes) add(hole);
    double low = std::numeric_limits<double>::infinity(), high = -low;
    for (const Vec2d &point : points) {
        low = std::min(low, point.y());
        high = std::max(high, point.y());
    }
    if (!(high > low)) return 0;
    spacing = std::max({spacing, 0.05, (high - low) / 100'000});        // whatever the settings and the scale say
    std::vector<std::vector<double>> lines(size_t((high - low) / spacing) + 1);     // where each one crosses the outline
    for (const auto &[first, end] : loops)
        for (size_t index = first; index < end; ++index) {
            Vec2d a = points[index], b = points[index + 1 < end ? index + 1 : first];
            if (a.y() > b.y()) std::swap(a, b);
            const auto line_at = [&](double y) { return size_t(std::max(0.0, std::ceil((y - low) / spacing - 0.5))); };
            for (size_t line = line_at(a.y()), last = std::min(line_at(b.y()), lines.size()); line < last; ++line)
                lines[line].push_back(a.x() + (b.x() - a.x()) * (low + (double(line) + 0.5) * spacing - a.y()) / (b.y() - a.y()));
        }
    size_t count = 0;
    std::vector<int> before, after;         // how many stretches of the other line each one touches
    for (size_t line = 0; line < lines.size(); ++line) {
        std::vector<double> &now = lines[line];
        std::sort(now.begin(), now.end());
        const std::vector<double> none, &last = line > 0 ? lines[line - 1] : none;
        before.assign(now.size() / 2, 0);
        after.assign(last.size() / 2, 0);
        std::vector<size_t> touches(now.size() / 2);
        for (size_t i = 0, j = 0; i < before.size() && j < after.size();) {
            if (now[2 * i] < last[2 * j + 1] && last[2 * j] < now[2 * i + 1]) {
                ++before[i];
                ++after[j];
                touches[i] = j;
            }
            now[2 * i + 1] < last[2 * j + 1] ? ++i : ++j;
        }
        for (size_t i = 0; i < before.size(); ++i) count += before[i] != 1 || after[touches[i]] != 1;
    }
    return count;
}

/// What PrusaSlicer's table for the largest of these places takes, in bytes: the way from each piece to
/// each other one, both ways round (`AntPathMatrix` in FillRectilinear.cpp, 4 times 12 bytes).
static double table_bytes(const ExPolygons &places, double angle, double spacing) {
    size_t most = 0;
    for (const ExPolygon &place : places) {
        size_t corners = place.contour.points.size();
        for (const Polygon &hole : place.holes) corners += hole.points.size();
        if (corners < 100) continue;        // under 1 MB, whatever its shape
        // The direction changes with each layer.
        for (const double turn : {0.0, M_PI / 2}) most = std::max(most, pieces(place, angle + turn, spacing));
    }
    return 48.0 * double(most) * double(most);
}

/// What the largest tables take that count at the same time: each thread works on one layer, and the memory
/// of a table that's gone can count for a while longer. With one thread, a panel with two large tables
/// takes about a third of a table more than one of them explains.
static double tables_at_once(std::vector<double> tables, int threads) {
    const size_t count = std::min(tables.size(), size_t(std::max(1, threads)) + 1);
    std::partial_sort(tables.begin(), tables.begin() + std::ptrdiff_t(count), tables.end(), std::greater<>());
    return std::accumulate(tables.begin(), tables.begin() + std::ptrdiff_t(count), 0.0);
}

/// What the layers of a part have together, by cuts spread evenly over its height.
struct Layers {
    double area = 0;                        // square millimeters
    double outline = 0;                     // millimeters, with the holes'
    double corners = 0;                     // that stay in the outlines
    double wall_corners = 0;                // the same in all the walls that fit along the outside
    double hole_corners = 0;                // and in those around holes
    double walls = 0;                       // millimeters of all the walls that fit
    double filled = 0;                      // of the outline, where the walls leave room for infill
    double sparse = 0;                      // square millimeters of sparse infill
    double solid = 0;                       // millimeters around the solid places in layers that have sparse infill too
    double strips = 0;                      // the same with those too narrow for an infill line, which ironing's lines fit
    double whole = 0;                       // millimeters of outline of the layers that have none
    double tops = 0;                        // millimeters around the places with nothing above them, if they're ironed
    std::vector<double> tables;             // bytes, for the lines on each layer's tops and bottoms
    std::vector<double> ironing_tables;     // bytes, for the lines that iron each layer
    std::vector<double> top_tables;         // bytes, those of `tables` that are for tops
    double bridge_table = 0;                // bytes: the largest for a solid layer in the middle of sparse infill
    double sparse_layers = 0;
    double hook_room = 0;                   // bytes, if every line of sparse infill were hooked onto the outline

    Layers() = default;
    Layers(const TriangleMesh &mesh, const std::vector<Vec3d> &points, const std::optional<Transform3d> &transform, const std::string &slicing_mode,
           const Levels &levels, const Smoothing &smoothing, const Arcs &arcs, double layer, const Shell &shell) {
        using Slic3r::MeshSlicingParams;
        if (levels.height <= 0) return;
        const size_t count = size_t(std::clamp(levels.height / layer, 1.0, 200.0));
        const double step = levels.height / double(count);
        // PrusaSlicer's own way from a mesh to a layer, so a cavity is empty here when it is in the slice.
        Slic3r::MeshSlicingParamsEx cutting;
        if (slicing_mode == "even_odd") cutting.mode = MeshSlicingParams::SlicingMode::EvenOdd;
        if (slicing_mode == "close_holes") cutting.mode = MeshSlicingParams::SlicingMode::Positive;
        // Its coordinates have 32 bits, which reach 2 m from the middle, so the part goes there.
        if (transform) cutting.trafo = *transform;
        cutting.trafo.pretranslate(-levels.foot);
        // A part with many holes has cuts with tens of thousands of corners, about 100 bytes each. So
        // only as many layers are cut at once as have a million.
        const size_t at_once = std::clamp<size_t>(1'000'000 / (4 * std::max<size_t>(1, most_corners(mesh, points, levels, count))), 1, count);
        for (size_t first = 0; first < count; first += at_once) {
            const size_t end = std::min(count, first + at_once);
            // Each layer, those that the solid ones above and below it end at, the next one up, and
            // the next cuts, which show what's open above and below up to there.
            // The same height twice is cut once.
            std::vector<float> heights;
            for (size_t index = first; index < end; ++index)
                for (const double shift : {0.0, shell.top, -shell.bottom, shell.next, step, -step}) heights.push_back(float((double(index) + 0.5) * step + shift));
            std::vector<float> sorted = heights;
            std::sort(sorted.begin(), sorted.end());
            sorted.erase(std::unique(sorted.begin(), sorted.end()), sorted.end());
            const std::vector<ExPolygons> cuts = Slic3r::slice_mesh_ex(mesh.its, sorted, cutting);
            const auto at = [&](size_t index) -> const ExPolygons & {
                return cuts[size_t(std::lower_bound(sorted.begin(), sorted.end(), heights[index]) - sorted.begin())];
            };
            std::vector<Layers> each(end - first);
            tbb::parallel_for(size_t(0), each.size(), [&](size_t index) {
                const auto [inside, deep] = each[index].add(at(6 * index), at(6 * index + 1), at(6 * index + 2), at(6 * index + 3), smoothing, arcs, shell);
                each[index].add_tables(at(6 * index), inside, deep, at(6 * index + 4), at(6 * index + 5), first + index == 0, shell);
            });
            for (Layers &one : each) {
                for (double Layers::*sum : sums) this->*sum += one.*sum;
                tables.insert(tables.end(), one.tables.begin(), one.tables.end());
                ironing_tables.insert(ironing_tables.end(), one.ironing_tables.begin(), one.ironing_tables.end());
                top_tables.insert(top_tables.end(), one.top_tables.begin(), one.top_tables.end());
                bridge_table = std::max(bridge_table, one.bridge_table);
            }
        }
        const double layers = levels.height / layer / double(count);        // for each cut
        for (double Layers::*sum : sums) this->*sum *= layers;
        // The lowest of the solid layers under a top is a bridge over the infill, with a table like the top's.
        // So is each solid layer in the middle of the infill.
        if (sparse_layers > 0 && shell.has_bridges) {
            tables.insert(tables.end(), top_tables.begin(), top_tables.end());
            if (shell.solid_every > 0 && bridge_table > 0)
                tables.insert(tables.end(), size_t(std::min(1000.0, std::ceil(sparse_layers / shell.solid_every))), bridge_table);
        }
    }

private:
    static constexpr double Layers::*sums[] = {&Layers::area, &Layers::outline, &Layers::corners, &Layers::wall_corners, &Layers::hole_corners, &Layers::walls,
                                               &Layers::filled, &Layers::sparse, &Layers::solid, &Layers::strips, &Layers::whole, &Layers::tops, &Layers::sparse_layers,
                                               &Layers::hook_room};
    static constexpr double SCALING_FACTOR = Slic3r::Biz::Algorithms::Scaling::SCALING_FACTOR;
    static float scaled(double millimeters) { return float(millimeters / SCALING_FACTOR); }

    /// The most corners that one of `count` cuts has: a triangle gives one to each cut through it.
    static size_t most_corners(const TriangleMesh &mesh, const std::vector<Vec3d> &points, const Levels &levels, size_t count) {
        std::vector<int64_t> change(count + 1);
        // The first cut at this height or above it. They're in the middle of `count` equal slabs.
        const auto cut = [&](double z) { return size_t(std::clamp(std::ceil((z - levels.foot.z()) / levels.height * double(count) - 0.5), 0.0, double(count))); };
        for (const auto &face : mesh.its.indices) {
            const auto [low, high] = std::minmax({points[face[0]].z(), points[face[1]].z(), points[face[2]].z()});
            ++change[cut(low)];
            --change[cut(high)];
        }
        int64_t now = 0, most = 0;
        for (const int64_t each : change) most = std::max(most, now += each);
        return size_t(most);
    }

    /// One layer, with the cuts where the solid layers above and below it end, and the next one up.
    /// Returns what's inside its walls, and what of that has sparse infill.
    std::pair<ExPolygons, ExPolygons> add(const ExPolygons &cut, const ExPolygons &above, const ExPolygons &below, const ExPolygons &next, const Smoothing &smoothing, const Arcs &arcs, const Shell &shell) {
        using namespace Slic3r::Biz::Algorithms::ClipperUtils;
        const double around = length(cut);
        area += square(cut);
        outline += around;
        for (const ExPolygon &place : cut) {
            // Walls fill the place at most. That's an average, and where it says one, a wider spot has two.
            const double space = square({place}), spacing = shell.walls / shell.wall_count;
            const auto fitting = [&](double most) { return int(std::clamp(std::ceil(most), std::min(2.0, double(shell.wall_count)), double(shell.wall_count))); };
            const int fit = fitting(space / (length({place}) * spacing));
            // Those around a hole end where they meet the next hole's: on average as if each were a circle
            // in the middle of its share of the part.
            double open = 0;
            for (const Polygon &hole : place.holes) open += square(hole);
            const double share = M_PI * double(std::max<size_t>(1, place.holes.size()));
            const int around_hole = std::min(fit, fitting((std::sqrt((space + open) / share) - std::sqrt(open / share)) / spacing));
            const double own = smoothing.corners(place.contour, length(place.contour), false);
            corners += own;
            // The walls get shorter toward the middle, so in a compact place twice as many fit as on
            // average. Each one keeps the corners of a round part with few sides. It has no more than a
            // smooth outline has on the walls' whole length.
            const int to_middle = fitting(2 * space / (length({place}) * spacing));
            const double most = smoothing.per_millimeter * length(place.contour) * fit;
            wall_corners += std::max(own * fit, std::min(double(bends(place.contour)) * to_middle, most));
            walls += length({place}) * fit;
            for (const Polygon &hole : place.holes) {
                const double of_hole = smoothing.corners(hole, length(hole), true), in_arcs = arcs.corners(hole, around_hole);
                corners += of_hole + in_arcs / around_hole;
                hole_corners += of_hole * around_hole + in_arcs;
            }
        }
        const ExPolygons inside = offset_ex(cut, -scaled(shell.walls));
        ExPolygons deep = intersection_ex(intersection_ex(inside, above), below);
        std::erase_if(deep, [&](const ExPolygon &place) { return square({place}) <= std::max(shell.small_area, 0.01); });
        if (!offset_ex(inside, -scaled(shell.narrow / 2)).empty()) filled += around;
        if (deep.empty()) whole += around;
        else {
            const ExPolygons places = diff_ex(inside, deep);
            solid += length(offset_ex(places, -scaled(shell.narrow / 2)));
            strips += length(places);
        }
        sparse += square(deep);
        // A line that's hooked clockwise keeps room for all the points on the outline that it ends at: where
        // each line ends (`take_limited` in FillBase.cpp). Lines meet the outline at all angles, so 2/π of
        // them do. A point takes 8 bytes; the 16 here is part of the fit, together with `hooked_part`.
        // Little of the room is used, and only the memory page that's used counts.
        if (shell.lines > 0) {
            for (const ExPolygon &place : offset_ex(deep, -scaled(shell.narrow / 2))) {
                const auto room = [&](const Polygon &loop) {
                    const double lines = length(loop) * shell.lines;
                    return lines * std::min(lines * M_2_PI * 16, 16384.0);
                };
                hook_room += room(place.contour);
                for (const Polygon &hole : place.holes) hook_room += room(hole);
            }
        }
        tops += length(diff_ex(inside, next));
        return {inside, deep};
    }

    /// The tables of one layer, with what's inside its walls, what of that has sparse infill, and the
    /// next cuts up and down. Solid layers inside a part have a pattern without a table, apart from bridges.
    void add_tables(const ExPolygons &cut, const ExPolygons &inside, const ExPolygons &deep, const ExPolygons &up, const ExPolygons &down,
                    bool is_on_bed, const Shell &shell) {
        using namespace Slic3r::Biz::Algorithms::ClipperUtils;
        sparse_layers += !deep.empty();
        // Lines end about half their width inside the place that they fill, or less with an overlap.
        const auto table = [&](const ExPolygons &places) {
            double most = 0;
            for (const double inset : {0.0, shell.top_line / 2})
                most = std::max(most, table_bytes(offset_ex(places, -scaled(inset + 0.001)), shell.angle, shell.top_line));
            return most;
        };
        // PrusaSlicer widens tops and bottoms into the solid places beside them, by this much
        // (LayerRegion::process_external_surfaces). That covers what's under small raised details.
        const double wider = std::sqrt(2) * (shell.walls + shell.walls / shell.wall_count / 2);
        const double sliver = shell.walls / shell.wall_count / 10;          // half of what's too narrow to count
        const auto open = [&](const ExPolygons &covered) {
            return intersection_ex(inside, offset_ex(offset_ex(diff_ex(cut, covered), -scaled(sliver)), scaled(sliver + wider)));
        };
        const double on_top = shell.has_tables_on_tops && shell.top > 0 ? table(open(up)) : 0;
        const double below = (is_on_bed ? shell.has_tables_on_bed : shell.has_tables_on_tops) && shell.bottom > 0 ? table(open(down)) : 0;
        // A thread fills one place after the other.
        if (on_top > 0 || below > 0) tables.push_back(std::max(on_top, below));
        if (on_top > 0) top_tables.push_back(on_top);
        if (shell.has_tables_on_tops && shell.has_bridges && shell.solid_every > 0) bridge_table = table(deep);
        if (shell.ironing_line <= 0) return;
        const ExPolygons ironed = !shell.irons_solid ? diff_ex(cut, up) : shell.is_solid || deep.empty() ? cut : diff_ex(cut, deep);
        const double ironing = table_bytes(offset_ex(ironed, -scaled(shell.ironing_inset)), shell.angle + M_PI / 4, shell.ironing_line);
        if (ironing > 0) ironing_tables.push_back(ironing);
    }

    static double square(const Polygon &loop) { return std::abs(loop.area()) * SCALING_FACTOR * SCALING_FACTOR; }
    static double square(const ExPolygons &places) {
        double sum = 0;
        for (const ExPolygon &place : places) sum += place.area() * SCALING_FACTOR * SCALING_FACTOR;
        return sum;
    }
    static double length(const Polygon &loop) {
        double sum = 0;
        for (size_t index = 0; index < loop.points.size(); ++index)
            sum += (loop.points[index] - loop.points[(index + 1) % loop.points.size()]).cast<double>().norm();
        return sum * SCALING_FACTOR;
    }
    static double length(const ExPolygons &places) {
        double sum = 0;
        for (const ExPolygon &place : places) {
            sum += length(place.contour);
            for (const Polygon &hole : place.holes) sum += length(hole);
        }
        return sum;
    }
};

/// What supports hold up: the faces that slope less than `degrees` from flat and look down, without
/// those that lie on the bed.
struct Held {
    double area = 0;                        // square millimeters, seen from above
    double below = 0;                       // cubic millimeters from there down to the bed
    Held &operator+=(const Held &other) {
        area += other.area;
        below += other.below;
        return *this;
    }
};
static Held hanging(const TriangleMesh &mesh, const Surfaces &surfaces, const std::vector<Vec3d> &points, bool is_mirrored, double degrees) {
    double bottom = std::numeric_limits<double>::infinity();
    for (const Vec3d &point : points) bottom = std::min(bottom, point.z());
    // A mirror turns every face around, and so does a file with its triangles the wrong way.
    const double whole = surfaces.whole();
    const bool is_turned = (whole < 0) != is_mirrored;
    const double flat = std::cos(degrees * M_PI / 180);
    std::map<int, std::pair<Held, Held>> areas;             // that look down, and up, by surface
    for (size_t index = 0; index < mesh.its.indices.size(); ++index) {
        const auto &face = mesh.its.indices[index];
        const Vec3d &a = points[face[0]], &b = points[face[1]], &c = points[face[2]];
        const Vec3d normal = (b - a).cross(c - a);          // as long as twice the face's area
        const bool is_on_bed = std::max({a.z(), b.z(), c.z()}) < bottom + 0.01;
        if (is_on_bed || std::abs(normal.z()) < flat * normal.norm()) continue;
        auto &[down, up] = areas[surfaces.of_face[index]];
        const double area = std::abs(normal.z()) / 2;
        ((normal.z() < 0) != is_turned ? down : up) += {area, area * ((a.z() + b.z() + c.z()) / 3 - bottom)};
    }
    Held sum;
    for (const auto &[surface, area] : areas) {
        // One that faces against the rest is a hollow, or a shell that's inside out by mistake.
        const bool is_against = (surfaces.volumes.at(surface) < 0) != (whole < 0);
        sum += is_against && area.second.area > area.first.area ? area.second : area.first;
    }
    return sum;
}

sk_status job_estimate(sk_job *job, const char **out_estimate_json) {
    if (job == nullptr || out_estimate_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_estimate: job or out_estimate_json is NULL");
    *out_estimate_json = nullptr;
    return guarded("job_estimate", [&] { with_threads(job->max_threads, [&] {
        const auto config = std::get<ConfigPackFDM>(job->selection->config());
        size_t triangles = 0;
        int64_t copies = 0;
        double infill = 0;                  // bytes
        double corners = 0;                 // where the outlines of all the layers turn
        double wall_corners = 0;            // where all their walls along the outside do
        double hole_corners = 0;            // and those around holes
        double added = 0;                   // bytes that settings add beside the walls and the infill
        std::vector<double> tables, ironing_tables;         // bytes, for each layer that has one
        Held held;
        const auto value = [&](const char *key) { return value_in_slice(config, key); };
        const auto number = [&](const char *key) { return value(key).get<double>(); };
        const auto count = [&](const char *key) { return value(key).get<int>(); };
        const auto choice = [&](const char *key) { return text_of(value(key)); };
        const auto is_on = [&](const char *key) { return value(key).get<bool>(); };
        const double layer = std::max(0.01, number("layer_height"));
        // The other choice, "enforcers_only", prints supports where someone painted them, and a job
        // has no painting. A threshold of 0 leaves it to PrusaSlicer.
        const bool has_supports = choice("support_material") == "everywhere";
        const int threshold = count("support_material_threshold");
        const double nozzle = nozzle_diameter(job->selection->hw_config);
        const double density = value("fill_density").get<Percentage>().value / 100;
        const std::string pattern_name = choice("fill_pattern");
        // From the middle of one line to the next, side by side: PrusaSlicer's lines have round
        // edges that overlap. A width of 0 stands for the general one, and that at 0 for the nozzle's.
        const auto spacing = [&](const char *key, double automatic) {
            const auto width = [&](const char *name) { return value(name).get<FloatOrPercentage>().get_abs_value(nozzle); };
            double line = width(key);
            if (line <= 0) line = width("extrusion_width");
            if (line <= 0) line = automatic * nozzle;
            return std::max(0.05, line - layer * (1 - M_PI / 4));
        };
        const double sparse_line = spacing("infill_extrusion_width", 1.125), solid_line = spacing("solid_infill_extrusion_width", 1.125);
        const int solid_every = count("solid_infill_every_layers");
        // PrusaSlicer irons the whole of a layer that has no sparse infill, walls too.
        const bool has_ironing = is_on("ironing") && number("ironing_spacing") > 0;
        const bool is_solid = density > 0.95 || solid_every == 1;
        const auto has_tables = [&](const char *key) { return choice(key).starts_with("monotonic"); };
        // No printer's bed has room for walls half a meter thick, and PrusaSlicer's coordinates have none
        // for much thicker ones.
        const double wall_line = spacing("perimeter_extrusion_width", 1.125);
        const int walls = std::clamp(count("perimeters"), 1, std::max(1, int(500 / wall_line)));
        const Arcs arcs(walls, wall_line, number("gcode_resolution"));
        const Shell shell = {
            .walls = walls * wall_line,
            .wall_count = walls,
            .top = std::max(layer * count("top_solid_layers"), number("top_solid_min_thickness")),
            .bottom = std::max(layer * count("bottom_solid_layers"), number("bottom_solid_min_thickness")),
            .next = has_ironing && choice("ironing_type") != "solid" ? layer : 0,
            .small_area = density > 0 ? number("solid_infill_below_area") : 0,
            .narrow = solid_line,
            .has_tables_on_tops = has_tables("top_fill_pattern"),
            .has_tables_on_bed = has_tables("bottom_fill_pattern"),
            .top_line = spacing("top_infill_extrusion_width", 1),
            .angle = number("fill_angle") * M_PI / 180,
            .ironing_line = has_ironing ? number("ironing_spacing") : 0,
            .ironing_inset = nozzle / 2,
            .irons_solid = choice("ironing_type") == "solid",
            .is_solid = is_solid,
            .lines = hooked_part(pattern_name, density) > 0 ? density / sparse_line : 0,
            .has_bridges = density < 1 && solid_every != 1,
            .solid_every = solid_every,
        };
        json notes = json::array();
        for (const Part &part : job->parts) {
            copies += part.copies;
            const auto found = job->meshes.find(part.mesh_name);
            if (found == job->meshes.end()) {
                notes.push_back("The mesh of \"" + part.name + "\" hasn't been added yet.");
                continue;
            }
            const TriangleMesh &mesh = found->second;
            triangles += mesh.facets_count();
            const double scale = part.transform ? part.transform->linear().determinant() : 1;
            const std::vector<Vec3d> points = placed(mesh, part.transform);
            const Levels levels(mesh, points);
            // Larger than anything that a printer prints, and than PrusaSlicer's coordinates. An
            // extreme scale gives sizes that aren't numbers, and those aren't below anything.
            if (!(levels.width < 2000 && levels.height < 2000 && levels.top < 2000.0 * 2000 * double(mesh.facets_count()))) {
                added = std::numeric_limits<double>::infinity();
                notes.push_back("\"" + part.name + "\" is larger than PrusaSlicer can slice, which is 2 m.");
                continue;
            }
            const Smoothing smoothing(mesh, points, number("gcode_resolution"));
            const Layers layers(mesh, points, part.transform, choice("slicing_mode"), levels, smoothing, arcs, layer, shell);
            tables.insert(tables.end(), layers.tables.begin(), layers.tables.end());
            ironing_tables.insert(ironing_tables.end(), layers.ironing_tables.begin(), layers.ironing_tables.end());
            const double outline = layers.outline;
            // Solid layers: near the top and the bottom, small places, and every so many layers.
            const double sparse_part = outline > 0 ? 1 - layers.whole / outline : 0;
            const double solid = std::min(layers.whole, layers.filled) + layers.solid * 2.7
                                 + (solid_every > 0 ? layers.filled * sparse_part / solid_every : 0);
            infill += part.copies * (infill_bytes(pattern_name, layers.area, layers.sparse, layers.filled, density, layer, sparse_line,
                                                  outline > 0 ? layers.corners / outline : 0)
                                     + line_bytes(solid, std::max(0.0, 1 - density), solid_line));
            infill += layers.hook_room * hooked_part(pattern_name, density);
            // PrusaSlicer keeps the walls of a part once, however many copies there are, and the G-code of each.
            corners += (0.4 + 0.6 * double(part.copies)) * layers.corners;
            wall_corners += (0.4 + 0.6 * double(part.copies)) * layers.wall_corners;
            hole_corners += (0.4 + 0.6 * double(part.copies)) * layers.hole_corners;
            // Fuzzy skin puts a point at each step along the outside wall. On all walls it takes no more.
            if (choice("fuzzy_skin") != "none") added += part.copies * outline / number("fuzzy_skin_point_dist") * 850;
            // A scarf seam cuts a wall into short pieces, over its length or all around.
            if (choice("scarf_seam_placement") != "nowhere") {
                double seams = outline;
                if (!is_on("scarf_seam_entire_loop")) seams = std::min(seams, number("scarf_seam_length") * levels.height / layer);
                if (is_on("scarf_seam_on_inner_perimeters") && outline > 0) seams *= layers.walls / outline;
                added += part.copies * seams / number("scarf_seam_max_segment_length") * 740;
            }
            // Thinner layers take more for each line, though not twice as much at half the height.
            const double ironing_lines = has_ironing ? part.copies / number("ironing_spacing") / std::sqrt(layer) : 0;
            if (has_ironing && choice("ironing_type") == "solid") {
                // Whole layers, or else the solid places, with a short line across them at each step.
                const double whole = is_solid ? outline : layers.whole + (solid_every > 0 ? outline * sparse_part / solid_every : 0);
                added += ironing_lines * (whole * 205 + (is_solid ? 0 : layers.strips) * 445);
            } else if (has_ironing) {
                added += ironing_lines * layers.tops * 445;
            }
            // The only pattern for tops and bottoms with many corners.
            for (const auto &[side, line] : {std::pair{"top_fill_pattern", spacing("top_infill_extrusion_width", 1)}, std::pair{"bottom_fill_pattern", solid_line}})
                if (choice(side) == "hilbertcurve") added += part.copies * levels.top / (line * line) * 950;
            if (has_supports) {
                const Held needs = hanging(mesh, Surfaces(mesh), points, scale < 0, threshold > 0 ? threshold + 1 : 45);
                held += {part.copies * needs.area, part.copies * needs.below};
            }
        }
        if (has_supports && choice("support_material_style") == "organic") {
            // Branches in every layer, as many as the area above them needs. Close to the bed they're short.
            added += std::min(held.area, held.below / 12) / layer * 17600;
            notes.push_back("Organic supports are in the estimate by the area that they hold up.");
        } else if (has_supports) {
            // Lines, or cells between them. They have layers of their own, as high as the printer's highest,
            // whatever the print's are (`SlicingParameters`).
            const double highest = number("max_layer_height"), area = held.below / std::max(layer, highest > 0 ? highest : 0.75 * nozzle);
            const double step = spacing("support_material_extrusion_width", 1) + number("support_material_spacing");
            added += area / step * 9;
            if (choice("support_material_pattern") == "honeycomb") added += area / (step * step) * 650;
            notes.push_back("Supports are in the estimate by the space that they fill.");
        }
        // PrusaSlicer 3.0 keeps the whole G-code in memory, with a record of every move beside it, so
        // what counts is how many moves the settings make. The numbers are a fit to slices of balls,
        // scans, cubes, domes, thin boxes, heat sinks, hollow parts, tables, and panels with small holes,
        // slots, pins and letters, with 15% on top: at least as much as the highest of the runs measured here, and at
        // most 2.25 times as much where that's over 300 MB. The exceptions, with up to 4 times, are some
        // panels with many holes, more walls than fit around square holes, some signs with many small
        // letters, many thin fins, cylinders with many walls, and dense honeycomb or adaptive cubic infill
        // in thin walls. It isn't a promise for every part.
        // docs/engines/prusa-build-notes.md has the slices, how far their runs were apart, and what isn't
        // counted.
        const double in_corners = (corners * 1950 + wall_corners * 520 + hole_corners * 800) * (Smoothing::is_on(number("gcode_resolution")) ? 1 : 1.5);
        const double fixed = 180.0 * 1024 * 1024 + double(triangles) * 800, moves = in_corners + infill + added;
        // The tables are there while PrusaSlicer fills the layers, or later while it irons them. By then
        // it has the walls and no G-code yet, which is about half of what it has in the end, or less.
        // While it irons one part it may still fill another.
        if (job->parts.size() > 1) ironing_tables.insert(ironing_tables.end(), tables.begin(), tables.end());
        const double table = std::max(tables_at_once(tables, job->max_threads), tables_at_once(ironing_tables, job->max_threads));
        const double peak = 1.15 * (fixed + std::max(moves, moves / 2 + table));
        // An extreme scale gives more than an integer holds, or no number at all.
        const int64_t most = int64_t(1) << 62;
        const int64_t bytes = peak < double(most) ? int64_t(peak) : most;
        job->out_json = json({{"triangles", triangles}, {"objects", copies}, {"peak_bytes_estimate", bytes}, {"notes", notes}}).dump();
        *out_estimate_json = job->out_json.c_str();
    }); });
}

sk_status job_run(sk_job *job, sk_progress_fn progress, sk_log_fn log, void *context) {
    if (job == nullptr) return fail(SK_ERR_INVALID_ARGUMENT, "job_run: job is NULL");
    job->result.reset();
    // PrusaSlicer keeps some of its state per process, so jobs take turns.
    static std::timed_mutex turns;
    std::unique_lock turn(turns, std::defer_lock);
    while (!turn.try_lock_for(std::chrono::milliseconds(50)))
        if (job->stop->load()) {
            clear_error();
            return SK_ERR_CANCELLED;
        }
    const sk_status status = guarded("job_run", [&] {
        with_threads(job->max_threads, [&] { job->result = slice(*job, progress, log, context); });
    });
    if (status == SK_OK || !job->stop->load()) return status;
    clear_error();
    return SK_ERR_CANCELLED;
}

void job_cancel(sk_job *job) {
    if (job != nullptr) job->stop->store(true);
}

sk_status job_result_json(sk_job *job, const char **out_json) {
    if (job == nullptr || out_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "job_result_json: job or out_json is NULL");
    *out_json = nullptr;
    return guarded("job_result_json", [&] {
        if (!job->result) throw Failure(SK_ERR_INVALID_ARGUMENT, "the job hasn't finished");
        json warnings = json::array();
        for (const Warning &warning : job->result->warnings) {
            json item = {{"code", warning.code}, {"message", warning.message}};
            if (!warning.objects.empty()) item["objects"] = warning.objects;
            warnings.push_back(std::move(item));
        }
        job->out_json = json({
            {"gcode_path", job->gcode_path},
            {"statistics", {{"duration_s", job->result->duration_s}, {"filament_mm", job->result->filament_mm},
                            {"filament_g", job->result->filament_g}, {"layers", job->result->layers}}},
            {"warnings", std::move(warnings)},
            {"resolved_settings_sha256", nullptr},
            {"preview_data_path", nullptr},
        }).dump();
        *out_json = job->out_json.c_str();
    });
}

void job_destroy(sk_job *job) {
    delete job;
}

} // namespace sk_prusa

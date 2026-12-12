// SPDX-License-Identifier: AGPL-3.0-only
/*
 * engine.cpp: the entry point, identity, engine lifetime, and last_error for the
 * OrcaSlicer ABI shim. See shim.hpp.
 *
 * Written for SlicerKit. Part of SlicerKitOrca (AGPL-3.0-only).
 */
#include "shim.hpp"
#include "sk_orca_engine.h"

#include <libslic3r/Utils.hpp>

#include <new>

namespace sk_orca {

// ---------------------------------------------------------------- errors

namespace {
thread_local std::string t_error;
thread_local std::string t_error_json;
thread_local bool t_has_error = false;
} // namespace

sk_status fail(sk_status status, const std::string &message) {
    t_error = message;
    t_error_json.clear();
    t_has_error = true;
    return status;
}

sk_status fail(sk_status status, const ErrorDetail &detail) {
    fail(status, detail.message);
    json document = {{"code", detail.code}, {"message", detail.message}, {"objects", detail.objects},
                     {"height_mm", nullptr}, {"setting", nullptr}};
    if (detail.height_mm >= 0) document["height_mm"] = detail.height_mm;
    if (!detail.setting.empty()) document["setting"] = detail.setting;
    try {
        t_error_json = document.dump();
    } catch (const json::exception &) {
        // Not valid UTF-8 (an object's name): last_error still has the message.
        t_error_json.clear();
    }
    return status;
}

void clear_error() {
    t_has_error = false;
    t_error.clear();
    t_error_json.clear();
}

const char *last_error() {
    return t_has_error ? t_error.c_str() : nullptr;
}

const char *last_error_json() {
    return t_has_error && !t_error_json.empty() ? t_error_json.c_str() : nullptr;
}

namespace {

// ---------------------------------------------------------------- identity

const char *info_json() {
    // Built once; valid for the life of the process.
    static const std::string info = [] {
        json upstream = {{"repo", "OrcaSlicer/OrcaSlicer"}, {"tag", SK_ORCA_TAG}};
        upstream["commit"] = std::string(SK_ORCA_COMMIT).empty() ? json(nullptr) : json(SK_ORCA_COMMIT);
        std::string version = SK_ORCA_TAG;
        if (!version.empty() && version[0] == 'v')
            version.erase(0, 1);
        json document = {
            {"id", "orcaslicer"},
            {"name", "OrcaSlicer"},
            {"version", version},
            {"revision", SK_ORCA_REVISION},
            {"license", "AGPL-3.0-only"},
            {"upstream", upstream},
            {"profile_format", "orca-json"},
            // Only what the shim implements and has been tried.
            {"capabilities", {"cancel", "progress", "estimate", "mesh_input", "input:stl", "input:3mf", "input:obj",
                              "object_labels", "thumbnails", "tree_supports", "organic_supports", "arachne_walls"}},
        };
        return document.dump();
    }();
    return info.c_str();
}

// ---------------------------------------------------------------- engine

// Orca's logging levels: 0 fatal, 1 error, 2 warning, 3 info, 4 debug, 5 trace.
unsigned int orca_log_level(const std::string &level) {
    if (level == "debug") return 4;
    if (level == "info") return 3;
    if (level == "warning") return 2;
    return 1;
}

sk_status create(const char *options_json, sk_engine **out_engine) {
    if (out_engine == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "create: out_engine is NULL");
    *out_engine = nullptr;
    try {
        json options = json::parse(options_json ? options_json : "");
        if (!options.is_object() || !options.contains("temp_dir") || !options["temp_dir"].is_string())
            return fail(SK_ERR_INVALID_ARGUMENT, "create: options need a \"temp_dir\" string");
        auto engine = std::make_unique<sk_engine>();
        engine->temp_dir = options["temp_dir"].get<std::string>();
        engine->resources_dir = options.value("resources_dir", std::string());
        engine->max_threads = std::max(1, options.value("max_threads", 1));
        if (engine->temp_dir.empty())
            return fail(SK_ERR_INVALID_ARGUMENT, "create: \"temp_dir\" is empty");

        // libslic3r keeps these process-wide. Its 3MF writer stages files in the temporary
        // directory; while slicing it reads info/ and flush/ from the resources directory.
        // The data directory is never written: the shim keeps no user presets.
        Slic3r::set_temporary_dir(engine->temp_dir);
        if (!engine->resources_dir.empty()) {
            Slic3r::set_resources_dir(engine->resources_dir);
            Slic3r::set_data_dir(engine->resources_dir);
        }
        Slic3r::set_logging_level(orca_log_level(options.value("log_level", std::string("warning"))));

        *out_engine = engine.release();
        clear_error();
        return SK_OK;
    } catch (const json::exception &error) {
        return fail(SK_ERR_INVALID_ARGUMENT, std::string("create: ") + error.what());
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "create: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("create: ") + error.what());
    } catch (...) {
        return fail(SK_ERR_INTERNAL, "create: unknown error");
    }
}

void destroy(sk_engine *engine) {
    delete engine;
}

const sk_engine_vtable vtable = {
    SK_ABI_VERSION_MAJOR,
    SK_ABI_VERSION_MINOR,
    sizeof(sk_engine_vtable),
    info_json,
    create,
    destroy,
    sk_orca::settings_schema_json,
    sk_orca::load_profiles,
    sk_orca::resolve_profiles,
    sk_orca::validate_config,
    sk_orca::job_create,
    sk_orca::job_add_mesh,
    sk_orca::job_estimate,
    sk_orca::job_run,
    sk_orca::job_cancel,
    sk_orca::job_result_json,
    sk_orca::job_destroy,
    sk_orca::last_error,
    sk_orca::last_error_json,
};

} // namespace
} // namespace sk_orca

extern "C" const struct sk_engine_vtable *sk_orca_engine(uint32_t abi_major) {
    return abi_major == SK_ABI_VERSION_MAJOR ? &sk_orca::vtable : nullptr;
}

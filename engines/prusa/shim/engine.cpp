// SPDX-License-Identifier: AGPL-3.0-only
/*
 * engine.cpp: the entry point, identity, engine lifetime, failed internal checks, and last_error
 * for the PrusaSlicer ABI shim. See shim.hpp.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "shim.hpp"
#include "sk_prusa_engine.h"

#include <Slic3r/Assert.hpp>
#include <Slic3r/Log.hpp>

#include <ryml.hpp>

#include <algorithm>
#include <memory>
#include <mutex>
#include <new>

namespace Slic3r {
// In libslic3r's Thread.hpp, which the package doesn't install.
void name_tbb_thread_pool_threads_set_locale();
}

namespace sk_prusa {

// ---------------------------------------------------------------- errors

namespace {
thread_local std::string t_error;
thread_local std::string t_error_json;
thread_local const char *t_message = nullptr;  // what last_error() gives: t_error's text, or a fixed one
} // namespace

sk_status fail(sk_status status, std::string_view message) noexcept {
    t_error_json.clear();
    try {
        t_error = message;
        t_message = t_error.c_str();
    } catch (...) {
        t_message = "the memory ran out, also for saying what went wrong";
    }
    return status;
}

sk_status fail(sk_status status, const ErrorDetail &detail) noexcept {
    fail(status, detail.message);
    try {
        json document = {{"code", detail.code}, {"message", detail.message}, {"objects", detail.objects},
                         {"height_mm", nullptr}, {"setting", nullptr}};
        if (detail.height_mm >= 0) document["height_mm"] = detail.height_mm;
        if (!detail.setting.empty()) document["setting"] = detail.setting;
        t_error_json = document.dump();
    } catch (...) {
        // Not valid UTF-8 (an object's name), or no memory: last_error still has the message.
        t_error_json.clear();
    }
    return status;
}

void clear_error() noexcept {
    t_message = nullptr;
    t_error.clear();
    t_error_json.clear();
}

const char *last_error() {
    return t_message;
}

const char *last_error_json() {
    return t_message != nullptr && !t_error_json.empty() ? t_error_json.c_str() : nullptr;
}

sk_status fail_with_current_exception(const char *call) noexcept {
    // The message with the call's name before it, or alone when there's no memory for both.
    const auto fail_in_call = [call](sk_status status, const char *message) noexcept {
        try {
            return fail(status, std::string(call) + ": " + message);
        } catch (...) {
            return fail(status, message);
        }
    };
    try {
        throw;
    } catch (const Failure &failure) {
        return failure.detail.code.empty() ? fail_in_call(failure.status, failure.what())
                                           : fail(failure.status, failure.detail);
    } catch (const FailedCheck &check) {
        try {
            return fail(SK_ERR_INTERNAL, ErrorDetail{.code = "internal_check", .message = check.what()});
        } catch (...) {
            return fail(SK_ERR_INTERNAL, check.what());
        }
    } catch (const json::exception &error) {
        return fail_in_call(SK_ERR_INVALID_ARGUMENT, error.what());
    } catch (const std::bad_alloc &) {
        return fail_in_call(SK_ERR_OUT_OF_MEMORY, "out of memory");
    } catch (const std::exception &error) {
        return fail_in_call(SK_ERR_INTERNAL, error.what());
    } catch (...) {
        return fail_in_call(SK_ERR_INTERNAL, "unknown error");
    }
}

// ---------------------------------------------------------------- failed internal checks

namespace {

[[noreturn]] void throw_failed_check(const libassert::assertion_info &info) {
    std::string message = "PrusaSlicer stopped at one of its own checks: ";
    message += info.expression_string;
    if (info.message && !info.message->empty()) message += " (" + *info.message + ")";
    const std::string_view file = info.file_name;
    message += ", at " + std::string(file.substr(file.find_last_of('/') + 1)) + ":" + std::to_string(info.line);
    throw FailedCheck(message);
}

} // namespace

void catch_failed_checks() {
    libassert::set_failure_handler(throw_failed_check);
}

namespace {

// ---------------------------------------------------------------- identity

const char *info_json() {
    // Built once; valid for the life of the process.
    static const std::string info = [] {
        const std::string tag = SK_PRUSA_TAG;
        const std::string prefix = "version_";
        json upstream = {{"repo", "prusa3d/PrusaSlicer"}, {"tag", tag}};
        upstream["commit"] = std::string(SK_PRUSA_COMMIT).empty() ? json(nullptr) : json(SK_PRUSA_COMMIT);
        json document = {
            {"id", "prusaslicer"},
            {"name", "PrusaSlicer"},
            {"version", tag.rfind(prefix, 0) == 0 ? tag.substr(prefix.size()) : tag},
            {"revision", SK_PRUSA_REVISION},
            {"license", "AGPL-3.0-only"},
            {"upstream", upstream},
            {"profile_format", "prusa-yaml"},
            // Only what the shim implements and has been tried.
            {"capabilities", {"cancel", "progress", "estimate", "mesh_input", "input:stl", "object_labels", "thumbnails",
                              "tree_supports", "organic_supports", "arachne_walls"}},
        };
        return document.dump();
    }();
    return info.c_str();
}

// ---------------------------------------------------------------- engine

Slic3r::LogLevel prusa_log_level(const std::string &level) {
    if (level == "debug") return Slic3r::LogLevel::Debug;
    if (level == "info") return Slic3r::LogLevel::Info;
    if (level == "warning") return Slic3r::LogLevel::Warning;
    return Slic3r::LogLevel::Error;
}

// PrusaSlicer's YAML reader ends the program at a file that isn't YAML, unless it's told what to do
// instead. PrusaSlicer catches this and leaves the file's maker out.
void catch_bad_yaml() {
    c4::yml::set_callbacks(c4::yml::Callbacks(nullptr, nullptr, nullptr, [](const char *message, size_t length, c4::yml::Location place, void *) {
        throw std::runtime_error("line " + std::to_string(place.line + 1) + ": " + std::string(message, length));
    }));
}

// What has to happen once per launch, before anything else. PrusaSlicer names its worker threads
// with one task for each of the device's cores, each waiting until all of them run. Under a cap
// below that number the last ones never start, and the slice that does it never ends. So it
// happens here, before any job sets a cap.
void prepare_process() {
    static std::once_flag once;
    std::call_once(once, [] {
        catch_bad_yaml();
        Slic3r::name_tbb_thread_pool_threads_set_locale();
    });
}

sk_status create(const char *options_json, sk_engine **out_engine) {
    if (out_engine == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "create: out_engine is NULL");
    *out_engine = nullptr;
    return guarded("create", [&] {
        const json options = json::parse(options_json ? options_json : "");
        if (!options.is_object() || !options.contains("temp_dir") || !options["temp_dir"].is_string())
            throw Failure(SK_ERR_INVALID_ARGUMENT, "options need a \"temp_dir\" string");
        auto engine = std::make_unique<sk_engine>();
        engine->temp_dir = options["temp_dir"].get<std::string>();
        engine->resources_dir = options.value("resources_dir", std::string());
        engine->max_threads = std::max(1, options.value("max_threads", 1));
        if (engine->temp_dir.empty())
            throw Failure(SK_ERR_INVALID_ARGUMENT, "\"temp_dir\" is empty");
        Slic3r::set_log_level(prusa_log_level(options.value("log_level", std::string("warning"))));
        prepare_process();
        *out_engine = engine.release();
    });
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
    settings_schema_json,
    load_profiles,
    resolve_profiles,
    validate_config,
    job_create,
    job_add_mesh,
    job_estimate,
    job_run,
    job_cancel,
    job_result_json,
    job_destroy,
    last_error,
    last_error_json,
};

} // namespace
} // namespace sk_prusa

extern "C" const struct sk_engine_vtable *sk_prusa_engine(uint32_t abi_major) {
    if (abi_major != SK_ABI_VERSION_MAJOR) return nullptr;
    sk_prusa::catch_failed_checks();
    return &sk_prusa::vtable;
}

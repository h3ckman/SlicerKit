// SPDX-License-Identifier: AGPL-3.0-only
/*
 * shim.hpp: internals shared by the PrusaSlicer ABI shim's source files.
 *
 * The shim implements SlicerKit's engine ABI (abi/sk_engine.h) on top of PrusaSlicer's slicing
 * core, as the PrusaCore package installs it. Nothing here is visible outside the engine binary:
 * the build compiles with -fvisibility=hidden and exports only sk_prusa_engine
 * (shim/include/sk_prusa_engine.h).
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#ifndef SK_PRUSA_SHIM_HPP
#define SK_PRUSA_SHIM_HPP

#include <sk_engine.h>

#include <nlohmann/json.hpp>

#include <functional>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

// The build passes these from engines/prusa/engine.lock.json (shim/CMakeLists.txt).
#ifndef SK_PRUSA_TAG
#define SK_PRUSA_TAG "unknown"
#endif
#ifndef SK_PRUSA_COMMIT
#define SK_PRUSA_COMMIT ""
#endif
#ifndef SK_PRUSA_REVISION
#define SK_PRUSA_REVISION 0
#endif

namespace sk_prusa {

using json = nlohmann::json;

// ---------------------------------------------------------------- errors

// What went wrong, for last_error_json (abi/schemas/error.schema.json).
struct ErrorDetail {
    std::string code;                 // a stable identifier, such as "empty_first_layer"
    std::string message;
    std::vector<std::string> objects; // the plate's objects concerned, by name
    double height_mm = -1;            // where in the print, or negative for unknown
    std::string setting;              // the key at fault, or empty
};

// A failure on its way to the ABI: thrown inside the shim, turned into a status by guarded().
struct Failure : std::runtime_error {
    Failure(sk_status status, const std::string &message) : std::runtime_error(message), status(status) {}
    Failure(sk_status status, ErrorDetail detail)
        : std::runtime_error(detail.message), status(status), detail(std::move(detail)) {}
    sk_status status;
    ErrorDetail detail;     // its code is empty when there's only a message
};

// One of PrusaSlicer's own internal checks failed. Its default is to end the program.
struct FailedCheck : std::runtime_error {
    using std::runtime_error::runtime_error;
};

// Records the message for last_error() on this thread and returns the status. Nothing that reports an
// error throws: without the memory for a message, last_error() gives a fixed text.
sk_status fail(sk_status status, std::string_view message) noexcept;
// Records the message and its detail for last_error() and last_error_json().
sk_status fail(sk_status status, const ErrorDetail &detail) noexcept;
// Clears last_error() and last_error_json() at the start of a successful call.
void clear_error() noexcept;
const char *last_error();
const char *last_error_json();
// Turns the exception being handled into a status. Call it only inside a catch block.
sk_status fail_with_current_exception(const char *call) noexcept;

// Runs one ABI call's work: nothing it throws gets out (abi/sk_engine.h, the first rule).
template <typename Work>
sk_status guarded(const char *call, Work &&work) {
    try {
        work();
        clear_error();
        return SK_OK;
    } catch (...) {
        return fail_with_current_exception(call);
    }
}

// Makes a failed internal check throw FailedCheck instead of ending the app. There's one handler
// per process, and a PresetEvaluator swaps in its own while it lives, so the shim sets this when
// the engine loads and again around each job.
void catch_failed_checks();

// Runs one job's work on at most this many threads. A failed internal check throws FailedCheck out
// of it, from whichever thread it failed on.
void with_threads(int max_threads, const std::function<void()> &work);

// A folder of profiles that has been read (profiles.cpp).
struct Profiles;

} // namespace sk_prusa

// ---------------------------------------------------------------- handles

struct sk_engine {
    std::string resources_dir;
    std::string temp_dir;
    int max_threads = 1;
    std::shared_ptr<const sk_prusa::Profiles> profiles; // what load_profiles read last
    std::string out_json;   // the last string returned through an out_* parameter
};

namespace sk_prusa {

// settings.cpp
sk_status settings_schema_json(sk_engine *engine, const char **out_json);
sk_status validate_config(sk_engine *engine, const char *config_json, const char **out_issues_json);

// profiles.cpp
sk_status load_profiles(sk_engine *engine, const char *folder_path, const char **out_catalog_json);
sk_status resolve_profiles(sk_engine *engine, const char *selection_json, const char **out_config_json);

// job.cpp
sk_status job_create(sk_engine *engine, const char *job_json, sk_job **out_job);
sk_status job_add_mesh(sk_job *job, const char *mesh_name, const float *vertices, size_t vertex_count,
                       const uint32_t *indices, size_t index_count);
sk_status job_estimate(sk_job *job, const char **out_estimate_json);
sk_status job_run(sk_job *job, sk_progress_fn progress, sk_log_fn log, void *context);
void job_cancel(sk_job *job);
sk_status job_result_json(sk_job *job, const char **out_json);
void job_destroy(sk_job *job);

} // namespace sk_prusa

#endif // SK_PRUSA_SHIM_HPP

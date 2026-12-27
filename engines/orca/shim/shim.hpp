// SPDX-License-Identifier: AGPL-3.0-only
/*
 * shim.hpp: internals shared by the OrcaSlicer ABI shim's source files.
 *
 * The shim implements SlicerKit's engine ABI (abi/sk_engine.h) on top of OrcaSlicer's
 * libslic3r. Nothing here is visible outside the engine binary: the build compiles with
 * -fvisibility=hidden and only sk_orca_engine (shim/include/sk_orca_engine.h) is exported.
 *
 * Written for SlicerKit. Part of SlicerKitOrca (AGPL-3.0-only).
 */
#ifndef SK_ORCA_SHIM_HPP
#define SK_ORCA_SHIM_HPP

#include <sk_engine.h>

#include <nlohmann/json.hpp>

#include <map>
#include <optional>
#include <string>
#include <vector>

// The build passes these from engines/orca/engine.lock.json (shim/CMakeLists.txt).
#ifndef SK_ORCA_TAG
#define SK_ORCA_TAG "unknown"
#endif
#ifndef SK_ORCA_COMMIT
#define SK_ORCA_COMMIT ""
#endif
#ifndef SK_ORCA_REVISION
#define SK_ORCA_REVISION 0
#endif

namespace Slic3r { class DynamicPrintConfig; class Model; struct ThumbnailData; struct ThumbnailsParams; }

namespace sk_orca {

using json = nlohmann::json;

// Replaces `config` with libslic3r's full defaults, ready for set_deserialize (profiles.cpp).
void reset_to_defaults(Slic3r::DynamicPrintConfig &config);

// ---------------------------------------------------------------- errors

// What went wrong, for last_error_json (abi/schemas/error.schema.json).
struct ErrorDetail {
    std::string code;                 // a stable identifier, such as "empty_first_layer"
    std::string message;
    std::vector<std::string> objects; // the plate's objects concerned, by name
    double height_mm = -1;            // where in the print, or negative for unknown
    std::string setting;              // the key at fault, or empty
};

// Records the message for last_error() on this thread and returns the status.
sk_status fail(sk_status status, const std::string &message);
// Records the message and its detail for last_error() and last_error_json().
sk_status fail(sk_status status, const ErrorDetail &detail);
// Clears last_error() and last_error_json() at the start of a successful call.
void clear_error();
const char *last_error();
const char *last_error_json();

// ---------------------------------------------------------------- profiles

// One profile file from a vendor bundle (machine, process, or filament): what the file itself
// says. An optional without a value is a key the file doesn't have, which the profile takes
// from its parents (inherited, in profiles.cpp); an empty value is the file's own word.
struct ProfileEntry {
    std::string vendor;
    std::string type;       // "machine", "process", "filament"
    std::string name;
    std::string path;       // absolute path of the JSON file
    std::string inherits;   // parent's name, or empty
    bool instantiated = false;
    std::optional<std::string> printer_model;
    std::optional<double> nozzle_diameter;
    std::optional<std::vector<std::string>> compatible_printers;    // by name; empty for every printer
    std::optional<std::string> default_process;     // a printer's default_print_profile, by name
    std::optional<std::string> default_filament;    // the first of a printer's default_filament_profile
    std::optional<std::string> printable_area;      // a printer's bed, as in "0x0,220x0,220x220,0x220"
    std::optional<double> printable_height;
    std::optional<std::string> thumbnails;          // the pictures a printer wants, as in "96x96/PNG,300x300"
    std::optional<std::string> thumbnails_format;   // the format of those that name none
    std::optional<std::string> filament_type;       // a filament's material
};

// Every profile found by load_profiles, keyed by vendor, type, and name.
struct ProfileIndex {
    std::string root;
    std::map<std::string, std::map<std::string, ProfileEntry>> by_vendor_type;  // "vendor|type" → name → entry

    const ProfileEntry *find(const std::string &vendor, const std::string &type, const std::string &name) const;
};

} // namespace sk_orca

// ---------------------------------------------------------------- handles

struct sk_engine {
    std::string resources_dir;
    std::string temp_dir;
    int max_threads = 1;
    sk_orca::ProfileIndex profiles;
    bool profiles_loaded = false;
    std::string out_json;   // the last string returned through an out_* parameter
};

namespace sk_orca {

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

// thumbnails.cpp: the G-code's preview images, drawn on the CPU in the filament's color.
std::vector<Slic3r::ThumbnailData> render_thumbnails(const Slic3r::Model &model, const std::string &filament_color,
                                                     const Slic3r::ThumbnailsParams &params);

} // namespace sk_orca

#endif // SK_ORCA_SHIM_HPP

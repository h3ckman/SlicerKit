/*
 * sk_engine.h: the SlicerKit engine ABI, version 1 (DRAFT until SlicerKit 0.1.0)
 *
 * The contract between SlicerKit and a slicing engine. An engine is a native library
 * (a framework inside an XCFramework on Apple platforms, a .so on Android, a
 * WebAssembly module on the web) that exports exactly ONE function with a name unique
 * to the engine, for example
 *
 *     const struct sk_engine_vtable *sk_orca_engine(uint32_t abi_major);
 *     const struct sk_engine_vtable *sk_prusa_engine(uint32_t abi_major);
 *
 * and hides every other symbol, so several engines can live in one app (two forks of
 * libslic3r define the same C++ symbols). The function returns NULL when it doesn't
 * implement the requested major version.
 *
 * Everything crosses as plain C: integers, UTF-8 strings, JSON documents, float and
 * index buffers, and opaque handles. No C++ types, no exceptions, no platform types.
 * The JSON shapes are described in SlicerKit's docs/engines.md.
 *
 * Rules every engine follows (docs/engines.md, "The contract"):
 *   - Never throw across this boundary; catch everything and return a status.
 *   - Never touch the network. Write only inside the directories it was given.
 *   - The same inputs produce the same G-code (golden tests rely on it).
 *   - job_cancel() may be called from any thread and returns at once.
 *
 * Versioning: a new major version may change anything. A minor version only appends
 * fields to the end of sk_engine_vtable; callers check struct_size (and abi_minor)
 * before using a field added after 1.0.
 *
 * SPDX-License-Identifier: MPL-2.0
 */
#ifndef SK_ENGINE_H
#define SK_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SK_ABI_VERSION_MAJOR 1u
#define SK_ABI_VERSION_MINOR 1u

/* One loaded engine: resources, profiles, caches. Use from one thread at a time. */
typedef struct sk_engine sk_engine;
/* One slicing job: a plate, a resolved configuration, and requested outputs. */
typedef struct sk_job sk_job;

typedef enum sk_status {
    SK_OK = 0,
    SK_ERR_INVALID_ARGUMENT = 1,
    SK_ERR_UNSUPPORTED = 2,           /* a capability this engine doesn't offer */
    SK_ERR_UNREADABLE_MODEL = 3,
    SK_ERR_INVALID_CONFIG = 4,        /* details: validate_config's issues, last_error */
    SK_ERR_EMPTY_PLATE = 5,
    SK_ERR_OUTSIDE_BUILD_VOLUME = 6,
    SK_ERR_OUT_OF_MEMORY = 7,
    SK_ERR_CANCELLED = 8,             /* a requested cancel; not a failure */
    SK_ERR_IO = 9,
    SK_ERR_INTERNAL = 10              /* an engine bug; message in last_error */
} sk_status;

typedef enum sk_log_level {
    SK_LOG_DEBUG = 0,
    SK_LOG_INFO = 1,
    SK_LOG_WARNING = 2,
    SK_LOG_ERROR = 3
} sk_log_level;

/* Callbacks run on an engine thread: keep them short and thread-safe.
 * `stage` is a stable identifier ("prepare", "slice", "perimeters", "infill",
 * "supports", "gcode"), never display text; apps localize it. */
typedef void (*sk_progress_fn)(void *context, double fraction, const char *stage);
typedef void (*sk_log_fn)(void *context, sk_log_level level, const char *message);

typedef struct sk_engine_vtable {
    uint32_t abi_major;               /* the SK_ABI_VERSION_MAJOR this table implements */
    uint32_t abi_minor;               /* compatible additions it implements */
    size_t   struct_size;             /* sizeof(sk_engine_vtable) when the engine was built */

    /* Identity: {"id", "name", "version", "revision", "license",
     * "upstream": {"repo", "tag", "commit"}, "profile_format", "capabilities": [...]}.
     * Static: valid for the life of the process. */
    const char *(*info_json)(void);

    /* options_json: {"resources_dir", "temp_dir", "max_threads", "log_level"}.
     * resources_dir is read-only (the engine's bundled data); temp_dir is the only
     * place the engine may write besides a job's output paths. */
    sk_status (*create)(const char *options_json, sk_engine **out_engine);
    void      (*destroy)(sk_engine *engine);

    /* The engine's settings, generated from its own option registry: key, type,
     * unit, default, min/max, enum values, label, tooltip, category, mode
     * (simple/advanced/expert), and which SlicerKit common setting it maps to. */
    sk_status (*settings_schema_json)(sk_engine *engine, const char **out_json);

    /* Profiles stay in the engine's own format (Orca JSON, PrusaSlicer YAML).
     * load_profiles indexes a folder and returns a catalog of printers (with the process
     * and filament each starts with, when the profiles name them), processes, and
     * filaments; resolve_profiles flattens a selection plus overrides into one
     * config (inheritance applied); validate_config reports issues without failing. */
    sk_status (*load_profiles)(sk_engine *engine, const char *folder_path,
                               const char **out_catalog_json);
    sk_status (*resolve_profiles)(sk_engine *engine, const char *selection_json,
                                  const char **out_config_json);
    sk_status (*validate_config)(sk_engine *engine, const char *config_json,
                                 const char **out_issues_json);

    /* Jobs. job_json: {"config", "objects": [{"name", "path" | "mesh", "transform" (4x4,
     * column-major, mm; moves the model as authored relative to the bed's center; an object
     * without one is placed by the engine),
     * "overrides", "copies"}], "outputs": {"gcode_path", "resolved_settings",
     * "preview_data"}, "options": {"label_objects", "thumbnails", "max_threads"}}. */
    sk_status (*job_create)(sk_engine *engine, const char *job_json, sk_job **out_job);
    /* An in-memory mesh for an object whose "mesh" field names it (no file needed):
     * vertices are xyz float triples in millimeters, Z up; indices are triangles. Vertices
     * may repeat (a triangle soup, as many STL importers give it): the engine treats
     * identical vertices as one, as it would reading the same mesh from a file. */
    sk_status (*job_add_mesh)(sk_job *job, const char *mesh_name,
                              const float *vertices, size_t vertex_count,
                              const uint32_t *indices, size_t index_count);
    /* Before running: {"triangles", "objects", "peak_bytes_estimate", "notes": [...]}. */
    sk_status (*job_estimate)(sk_job *job, const char **out_estimate_json);
    /* Blocks until done, failed, or cancelled. Call it on a thread you own. */
    sk_status (*job_run)(sk_job *job, sk_progress_fn progress, sk_log_fn log, void *context);
    /* Any thread, returns at once; job_run then returns SK_ERR_CANCELLED. */
    void      (*job_cancel)(sk_job *job);
    /* After job_run: {"gcode_path", "statistics": {"duration_s", "filament_mm",
     * "filament_g", "layers"}, "warnings": [{"code", "message", "objects"}],
     * "resolved_settings_sha256", "preview_data_path"}. */
    sk_status (*job_result_json)(sk_job *job, const char **out_json);
    void      (*job_destroy)(sk_job *job);

    /* The message for the last failure on the calling thread, or NULL. */
    const char *(*last_error)(void);

    /* ---- 1.1 ---- */

    /* The last failure on the calling thread as a document, or NULL when there is none or
     * the engine knows no more than last_error says: {"code", "message", "objects": [...],
     * "height_mm", "setting"}. code is a stable identifier from the engine (such as
     * "empty_first_layer"); objects names the plate's objects concerned; height_mm is where
     * in the print the problem is, or null; setting is the key at fault, or null. Valid
     * until the next call on that thread. May be NULL in the table. */
    const char *(*last_error_json)(void);
} sk_engine_vtable;

/*
 * Memory: a string returned through an out_* parameter belongs to the engine (or the
 * job) and stays valid until the next call on that same object, or until it is
 * destroyed. Copy what you keep. Inputs are only read during the call.
 */

#ifdef __cplusplus
}
#endif

#endif /* SK_ENGINE_H */

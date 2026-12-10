// SPDX-License-Identifier: MPL-2.0
/*
 * sk_test_engine.c: SKTestEngine, a tiny engine that implements the SlicerKit ABI
 * (abi/sk_engine.h) with fake, deterministic G-code. See include/sk_test_engine.h.
 *
 * Implemented: info_json, create/destroy, job_create, job_run (progress, cancel),
 * job_result_json, job_destroy, last_error. Everything else returns
 * SK_ERR_UNSUPPORTED with a message.
 * TODO(M1): settings_schema_json, load_profiles, resolve_profiles, validate_config,
 * job_estimate, and job_add_mesh, so the conformance kit can cover the whole table.
 */
#define _POSIX_C_SOURCE 200809L

#include "sk_test_engine.h"
#include "tiny_json.h"

#include <sk_engine.h>

#include <math.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define SKTEST_VERSION "1.0.0"
#define SKTEST_REVISION 1

/* ---------------------------------------------------------------- last_error */

static _Thread_local char sktest_error[512];
static _Thread_local int sktest_has_error;

static sk_status sktest_fail(sk_status status, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(sktest_error, sizeof sktest_error, format, arguments);
    va_end(arguments);
    sktest_has_error = 1;
    return status;
}

static const char *sktest_last_error(void) {
    return sktest_has_error ? sktest_error : NULL;
}

/* ---------------------------------------------------------------- identity */

static const char *sktest_info_json(void) {
    return "{\"id\":\"sktest\","
           "\"name\":\"SlicerKit Test Engine\","
           "\"version\":\"" SKTEST_VERSION "\","
           "\"revision\":1,"
           "\"license\":\"MPL-2.0\","
           "\"upstream\":{\"repo\":\"h3ckman/SlicerKit\",\"tag\":null,\"commit\":null},"
           "\"profile_format\":\"none\","
           "\"capabilities\":[\"cancel\",\"progress\",\"input:stl\"]}";
}

/* ---------------------------------------------------------------- engine */

struct sk_engine {
    int max_threads;
};

static sk_status sktest_create(const char *options_json, sk_engine **out_engine) {
    char reason[128];
    tj_value options;
    double max_threads = 1;
    if (out_engine == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "create: out_engine is NULL");
    }
    *out_engine = NULL;
    if (tj_parse(options_json, &options, reason, sizeof reason) != 0) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "create: %s", reason);
    }
    if (options.type != TJ_OBJECT || tj_string(tj_get(&options, "temp_dir")) == NULL) {
        tj_free(&options);
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "create: options need a \"temp_dir\" string");
    }
    tj_number(tj_get(&options, "max_threads"), &max_threads);
    tj_free(&options);

    sk_engine *engine = calloc(1, sizeof *engine);
    if (engine == NULL) {
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "create: out of memory");
    }
    engine->max_threads = max_threads < 1 ? 1 : (int)max_threads;
    *out_engine = engine;
    return SK_OK;
}

static void sktest_destroy(sk_engine *engine) {
    free(engine);
}

/* ---------------------------------------------------------------- unsupported */

static sk_status sktest_settings_schema_json(sk_engine *engine, const char **out_json) {
    (void)engine;
    if (out_json != NULL) {
        *out_json = NULL;
    }
    return sktest_fail(SK_ERR_UNSUPPORTED, "settings_schema_json: not implemented by the test engine");
}

static sk_status sktest_load_profiles(sk_engine *engine, const char *folder_path,
                                      const char **out_catalog_json) {
    (void)engine;
    (void)folder_path;
    if (out_catalog_json != NULL) {
        *out_catalog_json = NULL;
    }
    return sktest_fail(SK_ERR_UNSUPPORTED, "load_profiles: not implemented by the test engine");
}

static sk_status sktest_resolve_profiles(sk_engine *engine, const char *selection_json,
                                         const char **out_config_json) {
    (void)engine;
    (void)selection_json;
    if (out_config_json != NULL) {
        *out_config_json = NULL;
    }
    return sktest_fail(SK_ERR_UNSUPPORTED, "resolve_profiles: not implemented by the test engine");
}

static sk_status sktest_validate_config(sk_engine *engine, const char *config_json,
                                        const char **out_issues_json) {
    (void)engine;
    (void)config_json;
    if (out_issues_json != NULL) {
        *out_issues_json = NULL;
    }
    return sktest_fail(SK_ERR_UNSUPPORTED, "validate_config: not implemented by the test engine");
}

/* ---------------------------------------------------------------- jobs */

struct sk_job {
    sk_engine *engine;
    char *gcode_path;
    size_t object_count;
    double layer_height;
    double cube_size;
    double layer_delay_ms;
    atomic_int cancelled;
    int has_result;
    double duration_s;
    double filament_mm;
    int layers;
    char *result_json;
};

static void sktest_job_destroy(sk_job *job) {
    if (job == NULL) {
        return;
    }
    free(job->gcode_path);
    free(job->result_json);
    free(job);
}

static sk_status sktest_read_setting(const tj_value *config, const char *key, double minimum,
                                     double *value) {
    const tj_value *setting = tj_get(config, key);
    double number;
    if (setting == NULL) {
        return SK_OK; /* keep the default */
    }
    if (tj_number(setting, &number) != 0 || !(number >= minimum)) {
        return sktest_fail(SK_ERR_INVALID_CONFIG, "job_create: \"%s\" must be a number >= %g", key,
                           minimum);
    }
    *value = number;
    return SK_OK;
}

static sk_status sktest_job_create(sk_engine *engine, const char *job_json, sk_job **out_job) {
    char reason[128];
    tj_value document;
    sk_status status = SK_OK;
    if (engine == NULL || out_job == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: engine or out_job is NULL");
    }
    *out_job = NULL;
    if (tj_parse(job_json, &document, reason, sizeof reason) != 0) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: %s", reason);
    }

    sk_job *job = calloc(1, sizeof *job);
    if (job == NULL) {
        tj_free(&document);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_create: out of memory");
    }
    job->engine = engine;
    job->layer_height = 0.2;
    job->cube_size = 20.0;
    atomic_init(&job->cancelled, 0);

    const tj_value *config = tj_get(&document, "config");
    const tj_value *objects = tj_get(&document, "objects");
    const char *gcode_path = tj_string(tj_get(tj_get(&document, "outputs"), "gcode_path"));

    if (document.type != TJ_OBJECT || config == NULL || config->type != TJ_OBJECT) {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: the job needs a \"config\" object");
    } else if (objects == NULL || objects->type != TJ_ARRAY) {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: the job needs an \"objects\" array");
    } else if (gcode_path == NULL || gcode_path[0] == '\0') {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"outputs\" needs a \"gcode_path\"");
    } else if (objects->count == 0) {
        status = sktest_fail(SK_ERR_EMPTY_PLATE, "job_create: the plate has no objects");
    }
    if (status == SK_OK) status = sktest_read_setting(config, "layer_height", 0.01, &job->layer_height);
    if (status == SK_OK) status = sktest_read_setting(config, "sktest_cube_size", 1.0, &job->cube_size);
    if (status == SK_OK) status = sktest_read_setting(config, "sktest_layer_delay_ms", 0.0, &job->layer_delay_ms);

    for (size_t i = 0; status == SK_OK && i < objects->count; i++) {
        const tj_value *object = &objects->items[i];
        const char *path = tj_string(tj_get(object, "path"));
        if (tj_get(object, "mesh") != NULL) {
            status = sktest_fail(SK_ERR_UNSUPPORTED, "job_create: in-memory meshes are not supported");
        } else if (path == NULL) {
            status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: object %zu has no \"path\"", i);
        } else {
            FILE *model = fopen(path, "rb");
            if (model == NULL) {
                status = sktest_fail(SK_ERR_UNREADABLE_MODEL, "job_create: can't read model at %s", path);
            } else {
                fclose(model);
            }
        }
    }
    if (status == SK_OK) {
        job->object_count = objects->count;
        job->gcode_path = strdup(gcode_path);
        if (job->gcode_path == NULL) {
            status = sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_create: out of memory");
        }
    }
    tj_free(&document);
    if (status != SK_OK) {
        sktest_job_destroy(job);
        return status;
    }
    *out_job = job;
    return SK_OK;
}

static sk_status sktest_job_add_mesh(sk_job *job, const char *mesh_name, const float *vertices,
                                     size_t vertex_count, const uint32_t *indices,
                                     size_t index_count) {
    (void)job;
    (void)mesh_name;
    (void)vertices;
    (void)vertex_count;
    (void)indices;
    (void)index_count;
    return sktest_fail(SK_ERR_UNSUPPORTED, "job_add_mesh: in-memory meshes are not supported");
}

static sk_status sktest_job_estimate(sk_job *job, const char **out_estimate_json) {
    (void)job;
    if (out_estimate_json != NULL) {
        *out_estimate_json = NULL;
    }
    return sktest_fail(SK_ERR_UNSUPPORTED, "job_estimate: not implemented by the test engine");
}

static void sktest_job_cancel(sk_job *job) {
    if (job != NULL) {
        atomic_store(&job->cancelled, 1);
    }
}

/* ---------------------------------------------------------------- fake G-code */

/* Filament: 1.75 mm diameter, PLA density 1.24 g/cm3. Lines: 0.4 mm wide. */
static const double sktest_filament_area = 3.14159265358979323846 * 0.875 * 0.875;
static const double sktest_line_width = 0.4;
static const double sktest_density_g_per_mm3 = 1.24 / 1000.0;
static const double sktest_print_feed = 1800.0;  /* mm/min */
static const double sktest_travel_feed = 9000.0; /* mm/min */
static const double sktest_center = 100.0;

typedef struct sktest_writer {
    FILE *file; /* NULL: only measure */
    double x, y;
    double duration_s;
    double filament_mm;
} sktest_writer;

static void sktest_move(sktest_writer *writer, double x, double y, double layer_height, int extrude) {
    double length = hypot(x - writer->x, y - writer->y);
    double feed = extrude ? sktest_print_feed : sktest_travel_feed;
    writer->duration_s += length / feed * 60.0;
    if (extrude) {
        double e = length * sktest_line_width * layer_height / sktest_filament_area;
        writer->filament_mm += e;
        if (writer->file != NULL) {
            fprintf(writer->file, "G1 X%.3f Y%.3f E%.5f\n", x, y, e);
        }
    } else if (writer->file != NULL) {
        fprintf(writer->file, "G0 X%.3f Y%.3f F%.0f\n", x, y, sktest_travel_feed);
    }
    writer->x = x;
    writer->y = y;
}

/* Two square perimeters per layer, outer then inner. */
static void sktest_layer(sktest_writer *writer, int index, double layer_height, double size) {
    double z = (index + 1) * layer_height;
    if (writer->file != NULL) {
        fprintf(writer->file, ";LAYER_CHANGE\n;Z:%.3f\nG1 Z%.3f F600\n", z, z);
    }
    for (int loop = 0; loop < 2; loop++) {
        double half = size / 2.0 - sktest_line_width / 2.0 - loop * sktest_line_width;
        double x0 = sktest_center - half, x1 = sktest_center + half;
        double y0 = sktest_center - half, y1 = sktest_center + half;
        sktest_move(writer, x0, y0, layer_height, 0);
        if (writer->file != NULL) {
            fprintf(writer->file, ";TYPE:%s\nG1 F%.0f\n", loop == 0 ? "External perimeter" : "Perimeter",
                    sktest_print_feed);
        }
        sktest_move(writer, x1, y0, layer_height, 1);
        sktest_move(writer, x1, y1, layer_height, 1);
        sktest_move(writer, x0, y1, layer_height, 1);
        sktest_move(writer, x0, y0, layer_height, 1);
    }
}

static void sktest_format_duration(double seconds, char *out, size_t size) {
    long total = lround(seconds);
    long hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60;
    if (hours > 0) {
        snprintf(out, size, "%ldh %ldm %lds", hours, minutes, rest);
    } else if (minutes > 0) {
        snprintf(out, size, "%ldm %lds", minutes, rest);
    } else {
        snprintf(out, size, "%lds", rest);
    }
}

static void sktest_sleep_ms(double milliseconds) {
    if (milliseconds <= 0) {
        return;
    }
    struct timespec delay;
    delay.tv_sec = (time_t)(milliseconds / 1000.0);
    delay.tv_nsec = (long)(fmod(milliseconds, 1000.0) * 1000000.0);
    nanosleep(&delay, NULL);
}

/* Writes s with JSON string escaping into out. Returns -1 if it doesn't fit. */
static int sktest_json_escape(const char *s, char *out, size_t size) {
    size_t length = 0;
    for (; *s != '\0'; s++) {
        unsigned char c = (unsigned char)*s;
        char escaped[8];
        size_t n;
        if (c == '"' || c == '\\') {
            escaped[0] = '\\';
            escaped[1] = (char)c;
            n = 2;
        } else if (c < 0x20) {
            n = (size_t)snprintf(escaped, sizeof escaped, "\\u%04x", c);
        } else {
            escaped[0] = (char)c;
            n = 1;
        }
        if (length + n + 1 > size) {
            return -1;
        }
        memcpy(out + length, escaped, n);
        length += n;
    }
    out[length] = '\0';
    return 0;
}

static sk_status sktest_job_run(sk_job *job, sk_progress_fn progress, sk_log_fn log, void *context) {
    if (job == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_run: job is NULL");
    }
    job->has_result = 0;
    if (atomic_load(&job->cancelled)) {
        return SK_ERR_CANCELLED;
    }
    int layers = (int)lround(job->cube_size / job->layer_height);
    if (layers < 1) {
        layers = 1;
    }
    if (log != NULL) {
        log(context, SK_LOG_INFO, "sktest: writing fake G-code for a cube");
    }
    if (progress != NULL) {
        progress(context, 0.0, "prepare");
    }

    /* Measure first, so the header can carry the totals. */
    sktest_writer measure = { NULL, sktest_center, sktest_center, 0, 0 };
    for (int i = 0; i < layers; i++) {
        sktest_layer(&measure, i, job->layer_height, job->cube_size);
    }

    FILE *file = fopen(job->gcode_path, "w");
    if (file == NULL) {
        return sktest_fail(SK_ERR_IO, "job_run: can't write %s", job->gcode_path);
    }
    char duration[64];
    sktest_format_duration(measure.duration_s, duration, sizeof duration);
    fprintf(file,
            "; generated by SKTestEngine " SKTEST_VERSION " (fake G-code for tests; do not print)\n"
            "; estimated printing time (normal mode) = %s\n"
            "; total layer number: %d\n"
            "; layer_height = %.2f\n"
            "; objects = %zu\n"
            "G90\nM83\nG92 E0\n",
            duration, layers, job->layer_height, job->object_count);

    sktest_writer writer = { file, sktest_center, sktest_center, 0, 0 };
    for (int i = 0; i < layers; i++) {
        if (atomic_load(&job->cancelled)) {
            fclose(file);
            remove(job->gcode_path);
            return SK_ERR_CANCELLED;
        }
        sktest_layer(&writer, i, job->layer_height, job->cube_size);
        sktest_sleep_ms(job->layer_delay_ms);
        if (progress != NULL) {
            progress(context, 0.98 * (double)(i + 1) / (double)layers, "gcode");
        }
    }
    double grams = writer.filament_mm * sktest_filament_area * sktest_density_g_per_mm3;
    fprintf(file,
            "; filament used [mm] = %.2f\n"
            "; filament used [g] = %.2f\n",
            writer.filament_mm, grams);
    if (fclose(file) != 0) {
        return sktest_fail(SK_ERR_IO, "job_run: can't finish writing %s", job->gcode_path);
    }

    job->duration_s = writer.duration_s;
    job->filament_mm = writer.filament_mm;
    job->layers = layers;
    job->has_result = 1;
    free(job->result_json);
    job->result_json = NULL;
    if (progress != NULL) {
        progress(context, 1.0, "gcode");
    }
    return SK_OK;
}

static sk_status sktest_job_result_json(sk_job *job, const char **out_json) {
    if (job == NULL || out_json == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_result_json: job or out_json is NULL");
    }
    *out_json = NULL;
    if (!job->has_result) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_result_json: the job hasn't finished");
    }
    if (job->result_json == NULL) {
        size_t path_size = strlen(job->gcode_path) * 6 + 1;
        char *path = malloc(path_size);
        size_t size = path_size + 512;
        char *json = malloc(size);
        if (path == NULL || json == NULL || sktest_json_escape(job->gcode_path, path, path_size) != 0) {
            free(path);
            free(json);
            return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_result_json: out of memory");
        }
        double grams = job->filament_mm * sktest_filament_area * sktest_density_g_per_mm3;
        snprintf(json, size,
                 "{\"gcode_path\":\"%s\","
                 "\"statistics\":{\"duration_s\":%.3f,\"filament_mm\":%.3f,\"filament_g\":%.3f,\"layers\":%d},"
                 "\"warnings\":[],"
                 "\"resolved_settings_sha256\":null,"
                 "\"preview_data_path\":null}",
                 path, job->duration_s, job->filament_mm, grams, job->layers);
        free(path);
        job->result_json = json;
    }
    *out_json = job->result_json;
    return SK_OK;
}

/* ---------------------------------------------------------------- entry */

static const sk_engine_vtable sktest_vtable = {
    SK_ABI_VERSION_MAJOR,
    SK_ABI_VERSION_MINOR,
    sizeof(sk_engine_vtable),
    sktest_info_json,
    sktest_create,
    sktest_destroy,
    sktest_settings_schema_json,
    sktest_load_profiles,
    sktest_resolve_profiles,
    sktest_validate_config,
    sktest_job_create,
    sktest_job_add_mesh,
    sktest_job_estimate,
    sktest_job_run,
    sktest_job_cancel,
    sktest_job_result_json,
    sktest_job_destroy,
    sktest_last_error,
};

const struct sk_engine_vtable *sk_test_engine(uint32_t abi_major) {
    return abi_major == SK_ABI_VERSION_MAJOR ? &sktest_vtable : NULL;
}

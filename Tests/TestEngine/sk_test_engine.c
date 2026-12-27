// SPDX-License-Identifier: MPL-2.0
/*
 * sk_test_engine.c: SKTestEngine, a tiny engine that implements the whole SlicerKit ABI
 * (abi/sk_engine.h) with fake, deterministic G-code. See include/sk_test_engine.h.
 *
 * Every slot of the table works: a settings schema from the table below, built-in
 * profiles (or a profiles file in a folder), resolution and validation, jobs from model
 * files or in-memory meshes with transforms and copies, estimates, progress, cancel, and
 * results. The "slicing" prints two square perimeters per layer for every instance, and a
 * brim of square lines around the first when the settings ask for one.
 */
#define _POSIX_C_SOURCE 200809L

#include "sk_test_engine.h"
#include "tiny_json.h"

#include <sk_engine.h>

#include <math.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#define SKTEST_VERSION "1.0.0"
#define SKTEST_REVISION 1

/* ---------------------------------------------------------------- last_error */

static _Thread_local char sktest_error[512];
static _Thread_local char sktest_error_json[1024];
static _Thread_local int sktest_has_error;

static sk_status sktest_fail(sk_status status, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(sktest_error, sizeof sktest_error, format, arguments);
    va_end(arguments);
    sktest_error_json[0] = '\0';
    sktest_has_error = 1;
    return status;
}

static const char *sktest_last_error(void) {
    return sktest_has_error ? sktest_error : NULL;
}

static const char *sktest_last_error_json(void) {
    return sktest_has_error && sktest_error_json[0] != '\0' ? sktest_error_json : NULL;
}

/* ---------------------------------------------------------------- string builder */

typedef struct sktest_buffer {
    char *data;
    size_t length;
    size_t capacity;
    int failed;
} sktest_buffer;

static void sktest_append(sktest_buffer *buffer, const char *text, size_t length) {
    if (buffer->failed) {
        return;
    }
    if (buffer->length + length + 1 > buffer->capacity) {
        size_t capacity = buffer->capacity ? buffer->capacity : 256;
        while (buffer->length + length + 1 > capacity) {
            capacity *= 2;
        }
        char *data = realloc(buffer->data, capacity);
        if (data == NULL) {
            buffer->failed = 1;
            return;
        }
        buffer->data = data;
        buffer->capacity = capacity;
    }
    memcpy(buffer->data + buffer->length, text, length);
    buffer->length += length;
    buffer->data[buffer->length] = '\0';
}

static void sktest_appendf(sktest_buffer *buffer, const char *format, ...) {
    char small[256];
    va_list arguments;
    va_start(arguments, format);
    int length = vsnprintf(small, sizeof small, format, arguments);
    va_end(arguments);
    if (length < 0) {
        buffer->failed = 1;
    } else if ((size_t)length < sizeof small) {
        sktest_append(buffer, small, (size_t)length);
    } else {
        char *large = malloc((size_t)length + 1);
        if (large == NULL) {
            buffer->failed = 1;
            return;
        }
        va_start(arguments, format);
        vsnprintf(large, (size_t)length + 1, format, arguments);
        va_end(arguments);
        sktest_append(buffer, large, (size_t)length);
        free(large);
    }
}

/* Appends text as a JSON string, quotes included; NULL becomes null. */
static void sktest_append_string(sktest_buffer *buffer, const char *text) {
    if (text == NULL) {
        sktest_append(buffer, "null", 4);
        return;
    }
    sktest_append(buffer, "\"", 1);
    for (; *text != '\0'; text++) {
        unsigned char c = (unsigned char)*text;
        if (c == '"' || c == '\\') {
            char escaped[2] = { '\\', (char)c };
            sktest_append(buffer, escaped, 2);
        } else if (c < 0x20) {
            sktest_appendf(buffer, "\\u%04x", c);
        } else {
            sktest_append(buffer, (const char *)&c, 1);
        }
    }
    sktest_append(buffer, "\"", 1);
}

/* Hands the buffer's text to *slot (freeing what was there) and returns it. */
static const char *sktest_keep(sktest_buffer *buffer, char **slot) {
    free(*slot);
    *slot = buffer->data;
    buffer->data = NULL;
    return *slot;
}

/* ---------------------------------------------------------------- identity */

static const char *sktest_info_json(void) {
    return "{\"id\":\"sktest\","
           "\"name\":\"SlicerKit Test Engine\","
           "\"version\":\"" SKTEST_VERSION "\","
           "\"revision\":1,"
           "\"license\":\"MPL-2.0\","
           "\"upstream\":{\"repo\":\"h3ckman/SlicerKit\",\"tag\":null,\"commit\":null},"
           "\"profile_format\":\"sktest-json\","
           "\"capabilities\":[\"cancel\",\"progress\",\"estimate\",\"mesh_input\",\"input:stl\",\"input:obj\",\"input:3mf\","
           "\"thumbnails\"]}";
}

/* ---------------------------------------------------------------- settings */

typedef enum sktest_type { SKTEST_FLOAT, SKTEST_INT, SKTEST_PERCENT, SKTEST_ENUM } sktest_type;

typedef struct sktest_option {
    const char *value;
    const char *label;
    const char *common; /* the SlicerKit common value it means, or NULL */
} sktest_option;

typedef struct sktest_setting {
    const char *key;
    sktest_type type;
    const char *unit;
    const char *default_value;
    double min, max;
    const char *label;
    const char *tooltip;
    const char *group;
    const char *mode;
    const char *common;
    const sktest_option *options; /* SKTEST_ENUM: terminated by a NULL value */
} sktest_setting;

static const sktest_option sktest_patterns[] = {
    { "grid", "Grid", "grid" }, { "gyroid", "Gyroid", "gyroid" }, { "line", "Lines", "lines" }, { NULL, NULL, NULL }
};
static const sktest_option sktest_supports[] = {
    { "none", "None", "off" }, { "normal", "Normal", "normal" }, { "tree", "Tree", "tree" }, { NULL, NULL, NULL }
};
static const sktest_option sktest_seams[] = {
    { "aligned", "Aligned", "aligned" }, { "nearest", "Nearest", "nearest" },
    { "random", "Random", "random" }, { "back", "Back", "back" }, { NULL, NULL, NULL }
};

/* Auto has no word in SlicerKit, as in OrcaSlicer. Here it prints no brim. */
static const sktest_option sktest_brims[] = {
    { "auto", "Auto", NULL }, { "none", "None", "off" }, { "outer", "Outer", "outer" }, { NULL, NULL, NULL }
};

/* What the engine reads wrong, as a broken one would. */
static const sktest_option sktest_misreads[] = {
    { "nothing", "Nothing", NULL }, { "supports", "Supports are off", NULL },
    { "layer_height", "The layer height is 0.5 mm", NULL }, { "no_brim", "The brim's width is 0", NULL },
    { "brim", "The brim is an outer one of 5 mm", NULL }, { NULL, NULL, NULL }
};

static const char *const sktest_group_ids[] = { "quality", "walls", "infill", "support", "temperature", "machine", "test" };
static const char *const sktest_group_labels[] = { "Quality", "Walls", "Infill", "Support", "Temperature", "Machine", "Test engine" };
#define SKTEST_GROUP_COUNT (sizeof sktest_group_ids / sizeof sktest_group_ids[0])

static const sktest_setting sktest_settings[] = {
    { "layer_height", SKTEST_FLOAT, "mm", "0.2", 0.01, 1.0, "Layer height", "Height of each layer.", "quality", "simple", "layer_height", NULL },
    { "first_layer_height", SKTEST_FLOAT, "mm", "0.2", 0.01, 1.0, "First layer height", NULL, "quality", "advanced", "first_layer_height", NULL },
    { "wall_loops", SKTEST_INT, NULL, "2", 0, 50, "Walls", "Number of perimeters.", "walls", "simple", "wall_count", NULL },
    { "top_layers", SKTEST_INT, NULL, "4", 0, 100, "Top layers", NULL, "walls", "advanced", "top_layers", NULL },
    { "bottom_layers", SKTEST_INT, NULL, "3", 0, 100, "Bottom layers", NULL, "walls", "advanced", "bottom_layers", NULL },
    { "seam", SKTEST_ENUM, NULL, "aligned", 0, 0, "Seam position", NULL, "walls", "advanced", "seam_position", sktest_seams },
    { "infill_density", SKTEST_PERCENT, "%", "15%", 0, 100, "Infill density", NULL, "infill", "simple", "infill_density", NULL },
    { "infill_pattern", SKTEST_ENUM, NULL, "grid", 0, 0, "Infill pattern", NULL, "infill", "advanced", "infill_pattern", sktest_patterns },
    { "support", SKTEST_ENUM, NULL, "none", 0, 0, "Supports", NULL, "support", "simple", "supports", sktest_supports },
    { "brim_type", SKTEST_ENUM, NULL, "auto", 0, 0, "Brim", "Only an outer brim is printed.", "support", "simple", "brim_width", sktest_brims },
    { "brim_width", SKTEST_FLOAT, "mm", "0", 0, 100, "Brim width", "How wide an outer brim is.", "support", "simple", "brim_width", NULL },
    { "skirt_loops", SKTEST_INT, NULL, "1", 0, 20, "Skirt loops", NULL, "support", "advanced", "skirt_loops", NULL },
    { "nozzle_temperature", SKTEST_INT, "°C", "210", 0, 350, "Nozzle temperature", NULL, "temperature", "simple", "nozzle_temperature", NULL },
    { "bed_temperature", SKTEST_INT, "°C", "60", 0, 150, "Bed temperature", NULL, "temperature", "simple", "bed_temperature", NULL },
    { "bed_size", SKTEST_FLOAT, "mm", "220", 10, 2000, "Bed size", "Width and depth of the square bed.", "machine", "expert", NULL, NULL },
    { "max_height", SKTEST_FLOAT, "mm", "250", 1, 2000, "Maximum height", NULL, "machine", "expert", NULL, NULL },
    { "sktest_cube_size", SKTEST_FLOAT, "mm", "20", 1, 1000, "Cube size", "Edge of the fake cube every object prints as.", "test", "expert", NULL, NULL },
    { "sktest_layer_delay_ms", SKTEST_FLOAT, "ms", "0", 0, 10000, "Delay per layer", "Sleep per layer, so tests can cancel mid-job.", "test", "expert", NULL, NULL },
    { "sktest_fail_layer", SKTEST_INT, NULL, "0", 0, 100000, "Fail at layer", "Fail the job at this layer (1 is the first), with error detail; 0 never fails.", "test", "expert", NULL, NULL },
    { "sktest_brim_width", SKTEST_FLOAT, "mm", "-1", -1, 100, "Printed brim", "Print a brim this wide whatever the brim's settings say, as a broken engine would; -1 follows them.", "test", "expert", NULL, NULL },
    { "sktest_misread", SKTEST_ENUM, NULL, "nothing", 0, 0, "Misread", "Resolve this to another value whatever is set, as a broken engine would.", "test", "expert", NULL, sktest_misreads },
};
#define SKTEST_SETTING_COUNT (sizeof sktest_settings / sizeof sktest_settings[0])

static const sktest_setting *sktest_find_setting(const char *key) {
    for (size_t i = 0; i < SKTEST_SETTING_COUNT; i++) {
        if (strcmp(sktest_settings[i].key, key) == 0) {
            return &sktest_settings[i];
        }
    }
    return NULL;
}

static const char *sktest_type_name(sktest_type type) {
    switch (type) {
    case SKTEST_FLOAT: return "float";
    case SKTEST_INT: return "int";
    case SKTEST_PERCENT: return "percent";
    case SKTEST_ENUM: return "enum";
    }
    return "string";
}

/* Parses a setting's value. Returns 0 when it's valid for the setting's type and range;
 * otherwise -1 with a reason. */
static int sktest_check_value(const sktest_setting *setting, const char *value, double *number,
                              char *reason, size_t reason_size) {
    if (setting->type == SKTEST_ENUM) {
        for (const sktest_option *option = setting->options; option->value != NULL; option++) {
            if (strcmp(option->value, value) == 0) {
                return 0;
            }
        }
        snprintf(reason, reason_size, "\"%s\" isn't one of the choices", value);
        return -1;
    }
    char *end = NULL;
    double parsed = strtod(value, &end);
    if (end == value) {
        snprintf(reason, reason_size, "\"%s\" isn't a number", value);
        return -1;
    }
    if (setting->type == SKTEST_PERCENT && *end == '%') {
        end++;
    }
    if (*end != '\0' || !isfinite(parsed)) {
        snprintf(reason, reason_size, "\"%s\" isn't a number", value);
        return -1;
    }
    if (setting->type == SKTEST_INT && parsed != floor(parsed)) {
        snprintf(reason, reason_size, "\"%s\" isn't a whole number", value);
        return -1;
    }
    if (parsed < setting->min || parsed > setting->max) {
        snprintf(reason, reason_size, "%g is outside %g to %g", parsed, setting->min, setting->max);
        return -1;
    }
    if (number != NULL) {
        *number = parsed;
    }
    return 0;
}

/* ---------------------------------------------------------------- engine */

/* The built-in profiles, in the format a profiles folder's sktest-profiles.json uses. */
static const char sktest_builtin_profiles[] =
    "{\"printers\":["
    "{\"id\":\"SKTest/Cube Printer 0.4\",\"name\":\"Cube Printer 0.4 nozzle\",\"vendor\":\"SKTest\","
    "\"model\":\"Cube Printer\",\"other_model_names\":[\"Cube Printer+\"],\"nozzle_diameter\":0.4,"
    "\"thumbnails\":[{\"width\":96,\"height\":96,\"format\":\"png\"},{\"width\":300,\"height\":300,\"format\":\"png\"}],"
    "\"default_process\":\"SKTest/0.20mm Standard\","
    "\"default_filament\":\"SKTest/Generic PLA\",\"settings\":{\"bed_size\":\"220\",\"max_height\":\"250\"}},"
    "{\"id\":\"SKTest/Big Cube Printer 0.6\",\"name\":\"Big Cube Printer 0.6 nozzle\",\"vendor\":\"SKTest\","
    "\"model\":\"Big Cube Printer\",\"nozzle_diameter\":0.6,\"settings\":{\"bed_size\":\"300\",\"max_height\":\"300\"}}],"
    "\"processes\":["
    "{\"id\":\"SKTest/0.20mm Standard\",\"name\":\"0.20mm Standard\",\"vendor\":\"SKTest\",\"compatible_printers\":null,"
    "\"settings\":{\"layer_height\":\"0.2\",\"wall_loops\":\"2\",\"infill_density\":\"15%\"}},"
    "{\"id\":\"SKTest/0.12mm Fine\",\"name\":\"0.12mm Fine\",\"vendor\":\"SKTest\",\"compatible_printers\":[\"SKTest/Cube Printer 0.4\"],"
    "\"settings\":{\"layer_height\":\"0.12\",\"first_layer_height\":\"0.2\",\"wall_loops\":\"3\"}},"
    "{\"id\":\"SKTest/0.30mm Draft\",\"name\":\"0.30mm Draft\",\"vendor\":\"SKTest\",\"compatible_printers\":[\"SKTest/Big Cube Printer 0.6\"],"
    "\"settings\":{\"layer_height\":\"0.3\",\"first_layer_height\":\"0.3\"}}],"
    "\"filaments\":["
    "{\"id\":\"SKTest/Generic PLA\",\"name\":\"Generic PLA\",\"vendor\":\"Generic\",\"material\":\"PLA\",\"compatible_printers\":null,"
    "\"settings\":{\"nozzle_temperature\":\"210\",\"bed_temperature\":\"60\"}},"
    "{\"id\":\"SKTest/Generic PETG\",\"name\":\"Generic PETG\",\"vendor\":\"Generic\",\"material\":\"PETG\",\"compatible_printers\":null,"
    "\"settings\":{\"nozzle_temperature\":\"240\",\"bed_temperature\":\"80\"}}]}";

struct sk_engine {
    int max_threads;
    tj_value profiles; /* TJ_NULL until load_profiles */
    char *output;      /* the last string handed out by an engine-level call */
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
    engine->profiles.type = TJ_NULL;
    *out_engine = engine;
    return SK_OK;
}

static void sktest_destroy(sk_engine *engine) {
    if (engine == NULL) {
        return;
    }
    tj_free(&engine->profiles);
    free(engine->output);
    free(engine);
}

static sk_status sktest_settings_schema_json(sk_engine *engine, const char **out_json) {
    if (engine == NULL || out_json == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "settings_schema_json: engine or out_json is NULL");
    }
    sktest_buffer json = { 0 };
    sktest_appendf(&json, "{\"version\":\"sktest-" SKTEST_VERSION "\",\"groups\":[");
    for (size_t g = 0; g < SKTEST_GROUP_COUNT; g++) {
        sktest_appendf(&json, "%s{\"id\":\"%s\",\"label\":\"%s\",\"settings\":[", g ? "," : "",
                       sktest_group_ids[g], sktest_group_labels[g]);
        int first = 1;
        for (size_t i = 0; i < SKTEST_SETTING_COUNT; i++) {
            const sktest_setting *s = &sktest_settings[i];
            if (strcmp(s->group, sktest_group_ids[g]) != 0) {
                continue;
            }
            sktest_appendf(&json, "%s{\"key\":\"%s\",\"type\":\"%s\",\"unit\":", first ? "" : ",", s->key,
                           sktest_type_name(s->type));
            first = 0;
            sktest_append_string(&json, s->unit);
            sktest_appendf(&json, ",\"default\":");
            sktest_append_string(&json, s->default_value);
            if (s->type == SKTEST_ENUM) {
                sktest_appendf(&json, ",\"min\":null,\"max\":null,\"enum\":[");
                for (const sktest_option *o = s->options; o->value != NULL; o++) {
                    sktest_appendf(&json, "%s{\"value\":\"%s\",\"label\":\"%s\",\"common\":", o == s->options ? "" : ",",
                                   o->value, o->label);
                    sktest_append_string(&json, o->common);
                    sktest_append(&json, "}", 1);
                }
                sktest_append(&json, "]", 1);
            } else {
                sktest_appendf(&json, ",\"min\":%g,\"max\":%g,\"enum\":null", s->min, s->max);
            }
            sktest_appendf(&json, ",\"label\":");
            sktest_append_string(&json, s->label);
            sktest_appendf(&json, ",\"tooltip\":");
            sktest_append_string(&json, s->tooltip);
            sktest_appendf(&json, ",\"category\":null,\"mode\":\"%s\",\"common\":", s->mode);
            sktest_append_string(&json, s->common);
            sktest_append(&json, "}", 1);
        }
        sktest_append(&json, "]}", 2);
    }
    sktest_append(&json, "]}", 2);
    if (json.failed) {
        free(json.data);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "settings_schema_json: out of memory");
    }
    *out_json = sktest_keep(&json, &engine->output);
    return SK_OK;
}

/* ---------------------------------------------------------------- profiles */

static char *sktest_read_file(const char *path) {
    FILE *file = fopen(path, "rb");
    if (file == NULL) {
        return NULL;
    }
    sktest_buffer text = { 0 };
    char chunk[4096];
    size_t n;
    while ((n = fread(chunk, 1, sizeof chunk, file)) > 0) {
        sktest_append(&text, chunk, n);
    }
    fclose(file);
    if (text.failed || text.data == NULL) {
        free(text.data);
        return NULL;
    }
    return text.data;
}

static const tj_value *sktest_find_profile(const tj_value *list, const char *id) {
    for (size_t i = 0; list != NULL && list->type == TJ_ARRAY && i < list->count; i++) {
        const char *candidate = tj_string(tj_get(&list->items[i], "id"));
        if (candidate != NULL && strcmp(candidate, id) == 0) {
            return &list->items[i];
        }
    }
    return NULL;
}

/* Writes a parsed value back as JSON; NULL as null. */
static void sktest_append_value(sktest_buffer *json, const tj_value *value) {
    switch (value == NULL ? TJ_NULL : value->type) {
    case TJ_NULL: sktest_appendf(json, "null"); break;
    case TJ_BOOL: sktest_appendf(json, value->boolean ? "true" : "false"); break;
    case TJ_NUMBER: sktest_appendf(json, "%.17g", value->number); break;
    case TJ_STRING: sktest_append_string(json, value->string); break;
    case TJ_ARRAY:
    case TJ_OBJECT:
        sktest_append(json, value->type == TJ_ARRAY ? "[" : "{", 1);
        for (size_t i = 0; i < value->count; i++) {
            if (i) sktest_append(json, ",", 1);
            if (value->type == TJ_OBJECT) {
                sktest_append_string(json, value->keys[i]);
                sktest_append(json, ":", 1);
            }
            sktest_append_value(json, &value->items[i]);
        }
        sktest_append(json, value->type == TJ_ARRAY ? "]" : "}", 1);
        break;
    }
}

/* A printer's bed and height, from the settings the engine places and checks parts by. */
static void sktest_append_bed(sktest_buffer *json, const tj_value *settings) {
    double size, height;
    if (tj_number(tj_get(settings, "bed_size"), &size) == 0) {
        sktest_appendf(json, ",\"bed_outline\":[[0,0],[%g,0],[%g,%g],[0,%g]]", size, size, size, size);
    }
    if (tj_number(tj_get(settings, "max_height"), &height) == 0) {
        sktest_appendf(json, ",\"printable_height\":%g", height);
    }
}

typedef enum sktest_profile_kind { SKTEST_PRINTER, SKTEST_PROCESS, SKTEST_FILAMENT } sktest_profile_kind;

static void sktest_append_catalog_entries(sktest_buffer *json, const tj_value *list, sktest_profile_kind kind) {
    for (size_t i = 0; list != NULL && list->type == TJ_ARRAY && i < list->count; i++) {
        const tj_value *entry = &list->items[i];
        sktest_append(json, i ? ",{\"id\":" : "{\"id\":", i ? 7 : 6);
        sktest_append_string(json, tj_string(tj_get(entry, "id")));
        sktest_appendf(json, ",\"name\":");
        sktest_append_string(json, tj_string(tj_get(entry, "name")));
        sktest_appendf(json, ",\"vendor\":");
        sktest_append_string(json, tj_string(tj_get(entry, "vendor")));
        if (kind == SKTEST_PRINTER) {
            double nozzle;
            sktest_appendf(json, ",\"model\":");
            sktest_append_string(json, tj_string(tj_get(entry, "model")));
            if (tj_number(tj_get(entry, "nozzle_diameter"), &nozzle) == 0) {
                sktest_appendf(json, ",\"nozzle_diameter\":%g", nozzle);
            } else {
                sktest_appendf(json, ",\"nozzle_diameter\":null");
            }
            sktest_appendf(json, ",\"default_process\":");
            sktest_append_string(json, tj_string(tj_get(entry, "default_process")));
            sktest_appendf(json, ",\"default_filament\":");
            sktest_append_string(json, tj_string(tj_get(entry, "default_filament")));
            sktest_appendf(json, ",\"other_model_names\":");
            sktest_append_value(json, tj_get(entry, "other_model_names"));
            sktest_appendf(json, ",\"thumbnails\":");
            sktest_append_value(json, tj_get(entry, "thumbnails"));
            sktest_append_bed(json, tj_get(entry, "settings"));
        } else {
            sktest_appendf(json, ",\"compatible_printers\":");
            sktest_append_value(json, tj_get(entry, "compatible_printers"));
            if (kind == SKTEST_FILAMENT) {
                sktest_appendf(json, ",\"material\":");
                sktest_append_value(json, tj_get(entry, "material"));
            }
        }
        sktest_append(json, "}", 1);
    }
}

static sk_status sktest_load_profiles(sk_engine *engine, const char *folder_path,
                                      const char **out_catalog_json) {
    char reason[128];
    if (engine == NULL || out_catalog_json == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "load_profiles: engine or out_catalog_json is NULL");
    }
    *out_catalog_json = NULL;
    char *owned = NULL;
    const char *text = sktest_builtin_profiles;
    if (folder_path != NULL) {
        size_t size = strlen(folder_path) + 32;
        char *path = malloc(size);
        if (path == NULL) {
            return sktest_fail(SK_ERR_OUT_OF_MEMORY, "load_profiles: out of memory");
        }
        snprintf(path, size, "%s/sktest-profiles.json", folder_path);
        owned = sktest_read_file(path);
        free(path);
        if (owned == NULL) {
            return sktest_fail(SK_ERR_IO, "load_profiles: no sktest-profiles.json in %s", folder_path);
        }
        text = owned;
    }
    tj_value profiles;
    int parsed = tj_parse(text, &profiles, reason, sizeof reason);
    free(owned);
    if (parsed != 0 || profiles.type != TJ_OBJECT) {
        if (parsed == 0) tj_free(&profiles);
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "load_profiles: the profiles file is invalid (%s)",
                           parsed ? reason : "not an object");
    }
    tj_free(&engine->profiles);
    engine->profiles = profiles;

    sktest_buffer json = { 0 };
    sktest_appendf(&json, "{\"printers\":[");
    sktest_append_catalog_entries(&json, tj_get(&profiles, "printers"), SKTEST_PRINTER);
    sktest_appendf(&json, "],\"processes\":[");
    sktest_append_catalog_entries(&json, tj_get(&profiles, "processes"), SKTEST_PROCESS);
    sktest_appendf(&json, "],\"filaments\":[");
    sktest_append_catalog_entries(&json, tj_get(&profiles, "filaments"), SKTEST_FILAMENT);
    sktest_appendf(&json, "]}");
    if (json.failed) {
        free(json.data);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "load_profiles: out of memory");
    }
    *out_catalog_json = sktest_keep(&json, &engine->output);
    return SK_OK;
}

/* Copies a profile's settings into values (indexed like sktest_settings). */
static sk_status sktest_apply_settings(const tj_value *settings, const char **values, const char *what) {
    for (size_t i = 0; settings != NULL && settings->type == TJ_OBJECT && i < settings->count; i++) {
        const sktest_setting *setting = sktest_find_setting(settings->keys[i]);
        const char *value = tj_string(&settings->items[i]);
        if (setting == NULL) {
            return sktest_fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: unknown setting \"%s\" in %s",
                               settings->keys[i], what);
        }
        if (value == NULL) {
            return sktest_fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: \"%s\" in %s must be a string",
                               settings->keys[i], what);
        }
        values[setting - sktest_settings] = value;
    }
    return SK_OK;
}

/* Puts a wrong value in place of what sktest_misread names. */
static void sktest_apply_misread(const char **values) {
    const char *what = values[sktest_find_setting("sktest_misread") - sktest_settings];
    if (strcmp(what, "supports") == 0) {
        values[sktest_find_setting("support") - sktest_settings] = "none";
    } else if (strcmp(what, "layer_height") == 0) {
        values[sktest_find_setting("layer_height") - sktest_settings] = "0.5";
    } else if (strcmp(what, "no_brim") == 0) {
        values[sktest_find_setting("brim_width") - sktest_settings] = "0";
    } else if (strcmp(what, "brim") == 0) {
        values[sktest_find_setting("brim_type") - sktest_settings] = "outer";
        values[sktest_find_setting("brim_width") - sktest_settings] = "5";
    }
}

static sk_status sktest_resolve_profiles(sk_engine *engine, const char *selection_json,
                                         const char **out_config_json) {
    char reason[128];
    if (engine == NULL || out_config_json == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: engine or out_config_json is NULL");
    }
    *out_config_json = NULL;
    if (engine->profiles.type != TJ_OBJECT) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: call load_profiles first");
    }
    tj_value selection;
    if (tj_parse(selection_json, &selection, reason, sizeof reason) != 0) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: %s", reason);
    }
    const char *printer_id = tj_string(tj_get(&selection, "printer"));
    const char *process_id = tj_string(tj_get(&selection, "process"));
    const tj_value *filaments = tj_get(&selection, "filaments");
    sk_status status = SK_OK;
    const tj_value *printer = NULL, *process = NULL, *filament = NULL;
    if (printer_id == NULL || process_id == NULL || filaments == NULL || filaments->type != TJ_ARRAY) {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: the selection needs a printer, a process, and filaments");
    } else if (filaments->count != 1) {
        status = sktest_fail(SK_ERR_UNSUPPORTED, "resolve_profiles: exactly one filament (multi_material isn't supported)");
    } else if ((printer = sktest_find_profile(tj_get(&engine->profiles, "printers"), printer_id)) == NULL) {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: no printer \"%s\"", printer_id);
    } else if ((process = sktest_find_profile(tj_get(&engine->profiles, "processes"), process_id)) == NULL) {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: no process \"%s\"", process_id);
    } else if ((filament = sktest_find_profile(tj_get(&engine->profiles, "filaments"),
                                               tj_string(&filaments->items[0]) ? tj_string(&filaments->items[0]) : "")) == NULL) {
        status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: no filament \"%s\"",
                             tj_string(&filaments->items[0]) ? tj_string(&filaments->items[0]) : "");
    }

    const char *values[SKTEST_SETTING_COUNT];
    for (size_t i = 0; i < SKTEST_SETTING_COUNT; i++) {
        values[i] = sktest_settings[i].default_value;
    }
    if (status == SK_OK) status = sktest_apply_settings(tj_get(printer, "settings"), values, "the printer");
    if (status == SK_OK) status = sktest_apply_settings(tj_get(process, "settings"), values, "the process");
    if (status == SK_OK) status = sktest_apply_settings(tj_get(filament, "settings"), values, "the filament");
    if (status == SK_OK) status = sktest_apply_settings(tj_get(&selection, "overrides"), values, "the overrides");
    if (status == SK_OK) sktest_apply_misread(values);

    sktest_buffer json = { 0 };
    if (status == SK_OK) {
        sktest_append(&json, "{", 1);
        for (size_t i = 0; i < SKTEST_SETTING_COUNT; i++) {
            if (i) sktest_append(&json, ",", 1);
            sktest_append_string(&json, sktest_settings[i].key);
            sktest_append(&json, ":", 1);
            sktest_append_string(&json, values[i]);
        }
        sktest_append(&json, "}", 1);
    }
    tj_free(&selection);
    if (status != SK_OK) {
        free(json.data);
        return status;
    }
    if (json.failed) {
        free(json.data);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "resolve_profiles: out of memory");
    }
    *out_config_json = sktest_keep(&json, &engine->output);
    return SK_OK;
}

static void sktest_append_issue(sktest_buffer *json, int *count, const char *key, const char *severity,
                                const char *message) {
    sktest_appendf(json, "%s{\"key\":", (*count)++ ? "," : "");
    sktest_append_string(json, key);
    sktest_appendf(json, ",\"severity\":\"%s\",\"message\":", severity);
    sktest_append_string(json, message);
    sktest_append(json, "}", 1);
}

static sk_status sktest_validate_config(sk_engine *engine, const char *config_json,
                                        const char **out_issues_json) {
    char reason[160];
    if (engine == NULL || out_issues_json == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "validate_config: engine or out_issues_json is NULL");
    }
    *out_issues_json = NULL;
    tj_value config;
    if (tj_parse(config_json, &config, reason, sizeof reason) != 0) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "validate_config: %s", reason);
    }
    if (config.type != TJ_OBJECT) {
        tj_free(&config);
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "validate_config: the configuration must be an object");
    }
    sktest_buffer json = { 0 };
    int count = 0;
    sktest_appendf(&json, "{\"issues\":[");
    for (size_t i = 0; i < config.count; i++) {
        const sktest_setting *setting = sktest_find_setting(config.keys[i]);
        const char *value = tj_string(&config.items[i]);
        double number;
        if (setting == NULL) {
            sktest_append_issue(&json, &count, config.keys[i], "error", "There's no setting with this name.");
        } else if (value == NULL) {
            sktest_append_issue(&json, &count, config.keys[i], "error", "The value must be a string.");
        } else if (sktest_check_value(setting, value, &number, reason, sizeof reason) != 0) {
            sktest_append_issue(&json, &count, config.keys[i], "error", reason);
        } else if (strcmp(setting->key, "layer_height") == 0 && number > 0.32) {
            sktest_append_issue(&json, &count, config.keys[i], "warning",
                                "Layers thicker than 0.32 mm may not bond with a 0.4 mm nozzle.");
        }
    }
    sktest_appendf(&json, "]}");
    tj_free(&config);
    if (json.failed) {
        free(json.data);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "validate_config: out of memory");
    }
    *out_issues_json = sktest_keep(&json, &engine->output);
    return SK_OK;
}

/* ---------------------------------------------------------------- jobs */

typedef struct sktest_object {
    char *name;
    char *mesh;      /* NULL for a model file */
    int mesh_added;
    long triangles;
    double x, y;     /* translation of the object's center from the bed's center */
    int copies;
} sktest_object;

#define SKTEST_MAX_THUMBNAILS 8

struct sk_job {
    sk_engine *engine;
    int thumbnail_sizes[SKTEST_MAX_THUMBNAILS][2]; /* width, height; PNG only */
    size_t thumbnail_count;
    char *gcode_path;
    sktest_object *objects;
    size_t object_count;
    double layer_height;
    double cube_size;
    double layer_delay_ms;
    double fail_layer;
    double bed_size;
    double brim_width; /* of the brim to print, whatever its kind; 0 for none */
    atomic_int cancelled;
    int has_result;
    double duration_s;
    double filament_mm;
    int layers;
    char *result_json;
    char *estimate_json;
};

static void sktest_job_destroy(sk_job *job) {
    if (job == NULL) {
        return;
    }
    for (size_t i = 0; i < job->object_count; i++) {
        free(job->objects[i].name);
        free(job->objects[i].mesh);
    }
    free(job->objects);
    free(job->gcode_path);
    free(job->result_json);
    free(job->estimate_json);
    free(job);
}

static sk_status sktest_read_setting(const tj_value *config, const char *key, double *value) {
    const tj_value *setting = tj_get(config, key);
    char reason[128];
    if (setting == NULL) {
        return SK_OK; /* keep the default */
    }
    const char *text = tj_string(setting);
    char number_text[64];
    if (text == NULL && setting->type == TJ_NUMBER) {
        snprintf(number_text, sizeof number_text, "%.17g", setting->number);
        text = number_text;
    }
    if (text == NULL || sktest_check_value(sktest_find_setting(key), text, value, reason, sizeof reason) != 0) {
        return sktest_fail(SK_ERR_INVALID_CONFIG, "job_create: \"%s\": %s", key, text ? reason : "not a value");
    }
    return SK_OK;
}

/* Triangles in an OBJ file: one per face line (the kit writes triangles). */
static long sktest_count_obj_triangles(FILE *model) {
    long faces = 0;
    char line[256];
    while (fgets(line, sizeof line, model) != NULL) {
        if (line[0] == 'f' && line[1] == ' ') faces++;
    }
    return faces;
}

/* Triangles in a 3MF package whose model part is stored uncompressed, as the kit writes it:
 * the <triangle elements in the raw bytes. */
static long sktest_count_3mf_triangles(FILE *model) {
    static const char tag[] = "<triangle ";
    size_t matched = 0;
    long count = 0;
    int c;
    while ((c = fgetc(model)) != EOF) {
        if (c == tag[matched]) {
            if (++matched == sizeof tag - 1) {
                count++;
                matched = 0;
            }
        } else {
            matched = c == tag[0] ? 1 : 0;
        }
    }
    return count;
}

static int sktest_has_suffix(const char *text, const char *suffix) {
    size_t a = strlen(text), b = strlen(suffix);
    return a >= b && strcasecmp(text + a - b, suffix) == 0;
}

/* Triangles in an STL file: binary when the size matches its triangle count, else ASCII facets. */
static long sktest_count_triangles(FILE *model) {
    unsigned char header[84];
    if (fseek(model, 0, SEEK_END) != 0) return 0;
    long size = ftell(model);
    rewind(model);
    if (size >= 84 && fread(header, 1, 84, model) == 84) {
        unsigned long count = (unsigned long)header[80] | ((unsigned long)header[81] << 8) |
                              ((unsigned long)header[82] << 16) | ((unsigned long)header[83] << 24);
        if ((long)(84 + 50 * count) == size) {
            return (long)count;
        }
    }
    rewind(model);
    long facets = 0;
    char line[256];
    while (fgets(line, sizeof line, model) != NULL) {
        const char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (strncmp(p, "facet", 5) == 0) facets++;
    }
    return facets;
}

static sk_status sktest_read_object(const tj_value *item, size_t index, double bed_size, double cube_size,
                                    sktest_object *object) {
    const char *name = tj_string(tj_get(item, "name"));
    const char *path = tj_string(tj_get(item, "path"));
    const char *mesh = tj_string(tj_get(item, "mesh"));
    const tj_value *transform = tj_get(item, "transform");
    const tj_value *overrides = tj_get(item, "overrides");
    double copies = 1;
    char fallback[32];
    if (name == NULL) {
        snprintf(fallback, sizeof fallback, "Object %zu", index + 1);
        name = fallback;
    }
    object->name = strdup(name);
    object->copies = 1;
    if (object->name == NULL) {
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_create: out of memory");
    }
    if ((path == NULL) == (mesh == NULL)) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"%s\" needs a \"path\" or a \"mesh\"", name);
    }
    if (overrides != NULL && overrides->type == TJ_OBJECT && overrides->count > 0) {
        return sktest_fail(SK_ERR_UNSUPPORTED, "job_create: per-object overrides aren't supported");
    }
    if (tj_get(item, "copies") != NULL &&
        (tj_number(tj_get(item, "copies"), &copies) != 0 || copies < 1 || copies != floor(copies))) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"%s\" needs a whole number of copies", name);
    }
    object->copies = (int)copies;
    if (transform != NULL) {
        double m[16];
        if (transform->type != TJ_ARRAY || transform->count != 16) {
            return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"%s\" has a bad transform", name);
        }
        for (size_t k = 0; k < 16; k++) {
            if (tj_number(&transform->items[k], &m[k]) != 0 || !isfinite(m[k])) {
                return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"%s\" has a bad transform", name);
            }
        }
        object->x = m[12];
        object->y = m[13];
    }
    if (mesh != NULL) {
        object->mesh = strdup(mesh);
        if (object->mesh == NULL) {
            return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_create: out of memory");
        }
    } else {
        FILE *model = fopen(path, "rb");
        if (model == NULL) {
            return sktest_fail(SK_ERR_UNREADABLE_MODEL, "job_create: can't read model at %s", path);
        }
        if (sktest_has_suffix(path, ".obj")) {
            object->triangles = sktest_count_obj_triangles(model);
        } else if (sktest_has_suffix(path, ".3mf")) {
            object->triangles = sktest_count_3mf_triangles(model);
        } else {
            object->triangles = sktest_count_triangles(model);
        }
        fclose(model);
    }
    /* Copies sit side by side along X, 5 mm apart. Every instance must fit on the bed. */
    double half = cube_size / 2.0;
    double center = bed_size / 2.0;
    double last = object->x + (object->copies - 1) * (cube_size + 5.0);
    if (center + object->x - half < 0 || center + last + half > bed_size ||
        center + object->y - half < 0 || center + object->y + half > bed_size) {
        return sktest_fail(SK_ERR_OUTSIDE_BUILD_VOLUME, "job_create: \"%s\" is outside the build volume", name);
    }
    return SK_OK;
}

static sk_status sktest_job_create(sk_engine *engine, const char *job_json, sk_job **out_job) {
    char reason[128];
    tj_value document;
    sk_status status = SK_OK;
    double max_height = 250;
    double broken_brim_width = -1;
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
    job->bed_size = 220.0;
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
    const tj_value *thumbnails = tj_get(tj_get(&document, "options"), "thumbnails");
    if (status == SK_OK && thumbnails != NULL) {
        if (thumbnails->type != TJ_ARRAY || thumbnails->count > SKTEST_MAX_THUMBNAILS) {
            status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: \"thumbnails\" is an array of up to %d sizes",
                                 SKTEST_MAX_THUMBNAILS);
        }
        for (size_t i = 0; status == SK_OK && i < thumbnails->count; i++) {
            double width = 0, height = 0;
            const char *format = tj_string(tj_get(&thumbnails->items[i], "format"));
            if (tj_number(tj_get(&thumbnails->items[i], "width"), &width) != 0 ||
                tj_number(tj_get(&thumbnails->items[i], "height"), &height) != 0 ||
                width < 1 || width > 1024 || height < 1 || height > 1024) {
                status = sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_create: a thumbnail is 1 to 1024 pixels a side");
            } else if (format != NULL && strcmp(format, "png") != 0) {
                status = sktest_fail(SK_ERR_UNSUPPORTED, "job_create: thumbnails are PNG only");
            } else {
                job->thumbnail_sizes[i][0] = (int)width;
                job->thumbnail_sizes[i][1] = (int)height;
                job->thumbnail_count = i + 1;
            }
        }
    }
    if (status == SK_OK) status = sktest_read_setting(config, "layer_height", &job->layer_height);
    if (status == SK_OK) status = sktest_read_setting(config, "sktest_cube_size", &job->cube_size);
    if (status == SK_OK) status = sktest_read_setting(config, "sktest_layer_delay_ms", &job->layer_delay_ms);
    if (status == SK_OK) status = sktest_read_setting(config, "sktest_fail_layer", &job->fail_layer);
    if (status == SK_OK) status = sktest_read_setting(config, "bed_size", &job->bed_size);
    if (status == SK_OK) status = sktest_read_setting(config, "max_height", &max_height);
    if (status == SK_OK) status = sktest_read_setting(config, "brim_type", NULL);
    if (status == SK_OK) status = sktest_read_setting(config, "brim_width", &job->brim_width);
    if (status == SK_OK) status = sktest_read_setting(config, "sktest_brim_width", &broken_brim_width);
    if (status == SK_OK) {
        const char *brim = tj_string(tj_get(config, "brim_type"));
        if (brim == NULL || strcmp(brim, "outer") != 0) job->brim_width = 0;
        if (broken_brim_width >= 0) job->brim_width = broken_brim_width;
    }
    if (status == SK_OK && job->cube_size > max_height) {
        status = sktest_fail(SK_ERR_OUTSIDE_BUILD_VOLUME, "job_create: the objects are taller than the printer");
    }
    if (status == SK_OK) {
        job->objects = calloc(objects->count, sizeof *job->objects);
        if (job->objects == NULL) {
            status = sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_create: out of memory");
        }
    }
    for (size_t i = 0; status == SK_OK && i < objects->count; i++) {
        job->object_count = i + 1;
        status = sktest_read_object(&objects->items[i], i, job->bed_size, job->cube_size, &job->objects[i]);
    }
    if (status == SK_OK) {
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
    if (job == NULL || mesh_name == NULL || vertices == NULL || indices == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: a required argument is NULL");
    }
    if (vertex_count == 0 || index_count == 0 || index_count % 3 != 0) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: the mesh needs vertices and whole triangles");
    }
    sktest_object *object = NULL;
    for (size_t i = 0; i < job->object_count; i++) {
        if (job->objects[i].mesh != NULL && strcmp(job->objects[i].mesh, mesh_name) == 0) {
            object = &job->objects[i];
        }
    }
    if (object == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: no object uses a mesh named \"%s\"", mesh_name);
    }
    for (size_t i = 0; i < 3 * vertex_count; i++) {
        if (!isfinite(vertices[i])) {
            return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: \"%s\" has a vertex that isn't finite", mesh_name);
        }
    }
    for (size_t i = 0; i < index_count; i++) {
        if (indices[i] >= vertex_count) {
            return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_add_mesh: an index is out of range");
        }
    }
    object->triangles = (long)(index_count / 3);
    object->mesh_added = 1;
    return SK_OK;
}

static int sktest_instance_count(const sk_job *job) {
    int count = 0;
    for (size_t i = 0; i < job->object_count; i++) {
        count += job->objects[i].copies;
    }
    return count;
}

static int sktest_layer_count(const sk_job *job) {
    int layers = (int)lround(job->cube_size / job->layer_height);
    return layers < 1 ? 1 : layers;
}

static sk_status sktest_job_estimate(sk_job *job, const char **out_estimate_json) {
    if (job == NULL || out_estimate_json == NULL) {
        return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_estimate: job or out_estimate_json is NULL");
    }
    *out_estimate_json = NULL;
    long triangles = 0;
    int missing = 0;
    for (size_t i = 0; i < job->object_count; i++) {
        triangles += job->objects[i].triangles;
        missing |= job->objects[i].mesh != NULL && !job->objects[i].mesh_added;
    }
    int instances = sktest_instance_count(job);
    long long peak = 4LL * 1024 * 1024 + (long long)triangles * 200 + (long long)sktest_layer_count(job) * instances * 512;
    sktest_buffer json = { 0 };
    sktest_appendf(&json, "{\"triangles\":%ld,\"objects\":%d,\"peak_bytes_estimate\":%lld,\"notes\":[%s]}",
                   triangles, instances, peak, missing ? "\"A mesh hasn't been added yet.\"" : "");
    if (json.failed) {
        free(json.data);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_estimate: out of memory");
    }
    *out_estimate_json = sktest_keep(&json, &job->estimate_json);
    return SK_OK;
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

/* A square loop of one line type around (cx, cy), half its edge away on each side. */
static void sktest_square(sktest_writer *writer, const char *type, double cx, double cy, double half, double layer_height) {
    double x0 = cx - half, x1 = cx + half;
    double y0 = cy - half, y1 = cy + half;
    sktest_move(writer, x0, y0, layer_height, 0);
    if (writer->file != NULL) {
        fprintf(writer->file, ";TYPE:%s\nG1 F%.0f\n", type, sktest_print_feed);
    }
    sktest_move(writer, x1, y0, layer_height, 1);
    sktest_move(writer, x1, y1, layer_height, 1);
    sktest_move(writer, x0, y1, layer_height, 1);
    sktest_move(writer, x0, y0, layer_height, 1);
}

/* Two square perimeters per instance and layer, outer then inner; on the first layer, as many
 * whole lines of brim outside them as fit in its width. */
static void sktest_layer(sktest_writer *writer, const sk_job *job, int index) {
    int brim_lines = index == 0 ? (int)floor(job->brim_width / sktest_line_width + 1e-6) : 0;
    double z = (index + 1) * job->layer_height;
    double center = job->bed_size / 2.0;
    if (writer->file != NULL) {
        fprintf(writer->file, ";LAYER_CHANGE\n;Z:%.3f\nG1 Z%.3f F600\n", z, z);
    }
    for (size_t o = 0; o < job->object_count; o++) {
        const sktest_object *object = &job->objects[o];
        for (int copy = 0; copy < object->copies; copy++) {
            double cx = center + object->x + copy * (job->cube_size + 5.0);
            double cy = center + object->y;
            double edge = job->cube_size / 2.0;
            for (int line = 0; line < brim_lines; line++) {
                sktest_square(writer, "Brim", cx, cy, edge + (line + 0.5) * sktest_line_width, job->layer_height);
            }
            for (int loop = 0; loop < 2; loop++) {
                sktest_square(writer, loop == 0 ? "External perimeter" : "Perimeter", cx, cy,
                              edge - (loop + 0.5) * sktest_line_width, job->layer_height);
            }
        }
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

/* ---------------------------------------------------------------- thumbnails */

static uint32_t sktest_crc32(uint32_t crc, const unsigned char *bytes, size_t count) {
    crc = ~crc;
    for (size_t i = 0; i < count; i++) {
        crc ^= bytes[i];
        for (int k = 0; k < 8; k++) crc = (crc & 1) ? (crc >> 1) ^ 0xEDB88320u : crc >> 1;
    }
    return ~crc;
}

static void sktest_put32(unsigned char *out, uint32_t value) {
    out[0] = (unsigned char)(value >> 24);
    out[1] = (unsigned char)(value >> 16);
    out[2] = (unsigned char)(value >> 8);
    out[3] = (unsigned char)value;
}

/* Appends a PNG chunk: length, type, data, CRC over type and data. */
static void sktest_png_chunk(unsigned char *png, size_t *size, const char *type, const unsigned char *data, size_t count) {
    sktest_put32(png + *size, (uint32_t)count);
    memcpy(png + *size + 4, type, 4);
    if (count > 0) memcpy(png + *size + 8, data, count);
    sktest_put32(png + *size + 8 + count, sktest_crc32(0, png + *size + 4, count + 4));
    *size += 12 + count;
}

/* A blank 1-bit grayscale PNG of the size given, with its image data in stored deflate
 * blocks, so it needs no compressor. Returns its size, or 0 when out of memory. */
static size_t sktest_png(int width, int height, unsigned char **out) {
    size_t row = 1 + ((size_t)width + 7) / 8; /* filter byte + bits */
    size_t raw = row * (size_t)height;
    size_t blocks = raw / 65535 + 1;
    size_t zlib = 2 + raw + blocks * 5 + 4;
    unsigned char *png = malloc(8 + 25 + 12 + zlib + 12);
    unsigned char *stream = malloc(zlib);
    if (png == NULL || stream == NULL) {
        free(png);
        free(stream);
        return 0;
    }
    static const unsigned char signature[8] = { 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };
    memcpy(png, signature, 8);
    size_t size = 8;
    unsigned char header[13] = { 0 };
    sktest_put32(header, (uint32_t)width);
    sktest_put32(header + 4, (uint32_t)height);
    header[8] = 1; /* bit depth; color type 0 (gray), the rest zero */
    sktest_png_chunk(png, &size, "IHDR", header, sizeof header);

    size_t at = 0;
    stream[at++] = 0x78;
    stream[at++] = 0x01;
    uint32_t a = 1, b = 0; /* Adler-32 of the raw bytes, all zero */
    for (size_t left = raw; ; ) {
        size_t count = left < 65535 ? left : 65535;
        left -= count;
        stream[at++] = left == 0 ? 1 : 0;
        stream[at++] = (unsigned char)count;
        stream[at++] = (unsigned char)(count >> 8);
        stream[at++] = (unsigned char)~count;
        stream[at++] = (unsigned char)(~count >> 8);
        memset(stream + at, 0, count);
        at += count;
        for (size_t i = 0; i < count; i++) b = (b + a) % 65521;
        if (left == 0) break;
    }
    sktest_put32(stream + at, (b << 16) | a);
    at += 4;
    sktest_png_chunk(png, &size, "IDAT", stream, at);
    sktest_png_chunk(png, &size, "IEND", NULL, 0);
    free(stream);
    *out = png;
    return size;
}

/* Writes the thumbnails the job asked for, as OrcaSlicer and PrusaSlicer lay them out. */
static int sktest_write_thumbnails(FILE *file, const sk_job *job) {
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    for (size_t i = 0; i < job->thumbnail_count; i++) {
        unsigned char *png = NULL;
        size_t size = sktest_png(job->thumbnail_sizes[i][0], job->thumbnail_sizes[i][1], &png);
        if (size == 0) return -1;
        size_t encoded = 4 * ((size + 2) / 3);
        fprintf(file, ";\n; thumbnail begin %dx%d %zu\n", job->thumbnail_sizes[i][0], job->thumbnail_sizes[i][1], encoded);
        size_t column = 0;
        for (size_t at = 0; at < size; at += 3) {
            uint32_t group = (uint32_t)png[at] << 16;
            if (at + 1 < size) group |= (uint32_t)png[at + 1] << 8;
            if (at + 2 < size) group |= png[at + 2];
            char quad[5] = { alphabet[(group >> 18) & 63], alphabet[(group >> 12) & 63],
                             at + 1 < size ? alphabet[(group >> 6) & 63] : '=', at + 2 < size ? alphabet[group & 63] : '=', 0 };
            if (column == 0) fputs("; ", file);
            fputs(quad, file);
            column += 4;
            if (column >= 76) {
                fputc('\n', file);
                column = 0;
            }
        }
        if (column > 0) fputc('\n', file);
        fputs("; thumbnail end\n;\n", file);
        free(png);
    }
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
    for (size_t i = 0; i < job->object_count; i++) {
        if (job->objects[i].mesh != NULL && !job->objects[i].mesh_added) {
            return sktest_fail(SK_ERR_INVALID_ARGUMENT, "job_run: the mesh \"%s\" was never added",
                               job->objects[i].mesh);
        }
    }
    int layers = sktest_layer_count(job);
    if (log != NULL) {
        log(context, SK_LOG_INFO, "sktest: writing fake G-code for a cube");
    }
    if (progress != NULL) {
        progress(context, 0.0, "prepare");
    }

    /* Measure first, so the header can carry the totals. */
    double center = job->bed_size / 2.0;
    sktest_writer measure = { NULL, center, center, 0, 0 };
    for (int i = 0; i < layers; i++) {
        sktest_layer(&measure, job, i);
    }

    FILE *file = fopen(job->gcode_path, "w");
    if (file == NULL) {
        return sktest_fail(SK_ERR_IO, "job_run: can't write %s", job->gcode_path);
    }
    char duration[64];
    sktest_format_duration(measure.duration_s, duration, sizeof duration);
    if (sktest_write_thumbnails(file, job) != 0) {
        fclose(file);
        remove(job->gcode_path);
        return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_run: out of memory for thumbnails");
    }
    fprintf(file,
            "; generated by SKTestEngine " SKTEST_VERSION " (fake G-code for tests; do not print)\n"
            "; estimated printing time (normal mode) = %s\n"
            "; total layer number: %d\n"
            "; layer_height = %.2f\n"
            "; objects = %d\n"
            "G90\nM83\nG92 E0\n",
            duration, layers, job->layer_height, sktest_instance_count(job));

    sktest_writer writer = { file, center, center, 0, 0 };
    for (int i = 0; i < layers; i++) {
        if (atomic_load(&job->cancelled)) {
            fclose(file);
            remove(job->gcode_path);
            return SK_ERR_CANCELLED;
        }
        if (job->fail_layer >= 1 && i + 1 == (int)job->fail_layer) {
            fclose(file);
            remove(job->gcode_path);
            const char *name = job->object_count > 0 ? job->objects[0].name : "";
            sk_status status = sktest_fail(SK_ERR_INVALID_CONFIG, "%s: layer %d can't be printed (sktest_fail_layer)", name, i + 1);
            sktest_buffer detail = { 0 };
            sktest_appendf(&detail, "{\"code\":\"sktest_fail_layer\",\"message\":");
            sktest_append_string(&detail, sktest_error);
            sktest_appendf(&detail, ",\"objects\":[");
            sktest_append_string(&detail, name);
            sktest_appendf(&detail, "],\"height_mm\":%.2f,\"setting\":\"sktest_fail_layer\"}", (i + 1) * job->layer_height);
            if (!detail.failed && detail.length < sizeof sktest_error_json) {
                memcpy(sktest_error_json, detail.data, detail.length);
                sktest_error_json[detail.length] = '\0';
            }
            free(detail.data);
            return status;
        }
        sktest_layer(&writer, job, i);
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
        double grams = job->filament_mm * sktest_filament_area * sktest_density_g_per_mm3;
        sktest_buffer json = { 0 };
        sktest_appendf(&json, "{\"gcode_path\":");
        sktest_append_string(&json, job->gcode_path);
        sktest_appendf(&json,
                       ",\"statistics\":{\"duration_s\":%.3f,\"filament_mm\":%.3f,\"filament_g\":%.3f,\"layers\":%d},"
                       "\"warnings\":[],"
                       "\"resolved_settings_sha256\":null,"
                       "\"preview_data_path\":null}",
                       job->duration_s, job->filament_mm, grams, job->layers);
        if (json.failed) {
            free(json.data);
            return sktest_fail(SK_ERR_OUT_OF_MEMORY, "job_result_json: out of memory");
        }
        sktest_keep(&json, &job->result_json);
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
    sktest_last_error_json,
};

const struct sk_engine_vtable *sk_test_engine(uint32_t abi_major) {
    return abi_major == SK_ABI_VERSION_MAJOR ? &sktest_vtable : NULL;
}

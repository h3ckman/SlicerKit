/*
 * abi_smoke.c: drives our engine's dylib from C through abi/sk_engine.h, so the Rust table's
 * layout is checked against the real header. Built and run by scripts/abi-smoke.sh.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "sk_native_engine.h"

#define CHECK(cond, ...)                                       \
    do {                                                       \
        if (!(cond)) {                                         \
            fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__); \
            fprintf(stderr, __VA_ARGS__);                      \
            fprintf(stderr, "\n");                             \
            return 1;                                          \
        }                                                      \
    } while (0)

static double last_fraction = -1.0;

static void on_progress(void *context, double fraction, const char *stage) {
    (void)context;
    (void)stage;
    last_fraction = fraction;
}

int main(int argc, char **argv) {
    CHECK(argc == 4, "usage: abi_smoke <profiles dir> <model.stl> <out.gcode>");
    const struct sk_engine_vtable *t = sk_native_engine(SK_ABI_VERSION_MAJOR);
    CHECK(t != NULL, "no table for ABI %u", SK_ABI_VERSION_MAJOR);
    CHECK(sk_native_engine(SK_ABI_VERSION_MAJOR + 1) == NULL, "accepted a future major version");
    CHECK(t->abi_major == SK_ABI_VERSION_MAJOR && t->abi_minor == SK_ABI_VERSION_MINOR, "version %u.%u", t->abi_major, t->abi_minor);
    CHECK(t->struct_size == sizeof(struct sk_engine_vtable), "struct_size %zu, header says %zu", t->struct_size, sizeof(struct sk_engine_vtable));
    CHECK(t->last_error != NULL && t->job_destroy != NULL, "missing slots");

    const char *info = t->info_json();
    CHECK(strstr(info, "\"id\":\"native\"") != NULL, "info: %s", info);

    sk_engine *engine = NULL;
    CHECK(t->create("{\"resources_dir\":\"\",\"temp_dir\":\"/tmp\",\"max_threads\":2,\"log_level\":\"info\"}", &engine) == SK_OK, "create: %s", t->last_error());

    const char *catalog = NULL;
    CHECK(t->load_profiles(engine, argv[1], &catalog) == SK_OK, "load_profiles: %s", t->last_error());
    const char *config = NULL;
    CHECK(t->resolve_profiles(engine,
                              "{\"printer\":\"creality-ender3pro-klipper\",\"process\":\"0.20mm-vase\",\"filaments\":[\"generic-pla\"]}",
                              &config) == SK_OK,
          "resolve_profiles: %s", t->last_error());

    size_t length = strlen(config) + strlen(argv[2]) + strlen(argv[3]) + 256;
    char *job_json = malloc(length);
    snprintf(job_json, length, "{\"config\":%s,\"objects\":[{\"name\":\"vase\",\"path\":\"%s\"}],\"outputs\":{\"gcode_path\":\"%s\"}}", config, argv[2], argv[3]);
    sk_job *job = NULL;
    CHECK(t->job_create(engine, job_json, &job) == SK_OK, "job_create: %s", t->last_error());
    free(job_json);
    const char *estimate = NULL;
    CHECK(t->job_estimate(job, &estimate) == SK_OK, "job_estimate: %s", t->last_error());
    CHECK(t->job_run(job, on_progress, NULL, NULL) == SK_OK, "job_run: %s", t->last_error());
    CHECK(last_fraction == 1.0, "progress ended at %f", last_fraction);
    const char *result = NULL;
    CHECK(t->job_result_json(job, &result) == SK_OK, "job_result_json: %s", t->last_error());
    printf("%s\n", result);
    t->job_destroy(job);
    t->destroy(engine);
    return 0;
}

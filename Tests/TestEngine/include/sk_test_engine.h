// SPDX-License-Identifier: MPL-2.0
/*
 * sk_test_engine.h: the entry point of SKTestEngine, SlicerKit's test engine.
 *
 * SKTestEngine implements the whole SlicerKit engine ABI (abi/sk_engine.h) without any
 * slicer behind it: a settings schema, built-in profiles (or sktest-profiles.json in a
 * folder), resolution and validation, and jobs that write deterministic fake G-code (two
 * square perimeters per layer for each instance, and a brim if asked), with estimates,
 * progress, and cancel.
 * SlicerKit's own tests and the conformance kit run against it, so they need no real
 * engine and run in seconds on any platform.
 *
 * Like a real engine's entry header (engines/orca/shim/include/sk_orca_engine.h), the
 * table is only forward-declared here, so Swift sees the result as an OpaquePointer
 * and can pass sk_test_engine straight to NativeEngine(entryPoint:resources:).
 *
 * Settings a job reads from its "config" (strings or numbers; the schema lists all):
 *   layer_height           layer height in mm (default 0.2)
 *   bed_size, max_height   the square bed's edge and the height limit in mm (220, 250)
 *   brim_type, brim_width  "outer" prints a brim that wide, in mm; "none" and "auto", the
 *                          default, print none
 *   sktest_cube_size       edge of the cube every object prints as, in mm (default 20)
 *   sktest_layer_delay_ms  sleep per layer, so tests can cancel mid-job (default 0)
 *   sktest_fail_layer      fail at this layer, with error detail (default 0, never)
 *   sktest_brim_width      print a brim this wide whatever the two above say, as a broken
 *                          engine would (default -1, follow them)
 * And one that resolve_profiles reads:
 *   sktest_misread         resolve supports, the layer height or the brim to another value
 *                          than was set, as a broken engine would (default "nothing")
 * An object's transform moves it (translation only); copies sit 5 mm apart along X.
 */
#ifndef SK_TEST_ENGINE_H
#define SK_TEST_ENGINE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct sk_engine_vtable;

/* The table for ABI major version 1, or NULL for any other major version. */
const struct sk_engine_vtable *sk_test_engine(uint32_t abi_major);

#ifdef __cplusplus
}
#endif

#endif /* SK_TEST_ENGINE_H */

// SPDX-License-Identifier: MPL-2.0
/*
 * sk_test_engine.h: the entry point of SKTestEngine, SlicerKit's test engine.
 *
 * SKTestEngine implements the SlicerKit engine ABI (abi/sk_engine.h) without any
 * slicer behind it: a job writes deterministic fake G-code for a cube, reports
 * progress, and can be cancelled. SlicerKit's own tests and, later, the conformance
 * kit run against it, so they need no real engine and run in seconds on any platform.
 *
 * Like a real engine's entry header (engines/orca/shim/include/sk_orca_engine.h), the
 * table is only forward-declared here, so Swift sees the result as an OpaquePointer
 * and can pass sk_test_engine straight to NativeEngine(entryPoint:resources:).
 *
 * Engine-specific settings it reads from the job's "config" (strings or numbers):
 *   layer_height         layer height in mm (default 0.2)
 *   sktest_cube_size     edge of the fake cube in mm (default 20)
 *   sktest_layer_delay_ms  sleep per layer, so tests can cancel mid-job (default 0)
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

// SPDX-License-Identifier: AGPL-3.0-only
/*
 * sk_prusa_engine.h: the only public symbol of SlicerKitPrusa's engine binary.
 *
 * Returns PrusaSlicer's SlicerKit engine table for the requested ABI major version, or NULL if
 * this build doesn't implement it. The struct is defined by SlicerKit (abi/sk_engine.h); it is
 * only forward-declared here, so this module never redefines SlicerKit's types. Swift sees the
 * result as an OpaquePointer, which SlicerKit casts to its own sk_engine_vtable.
 *
 * Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#ifndef SK_PRUSA_ENGINE_H
#define SK_PRUSA_ENGINE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct sk_engine_vtable;

__attribute__((visibility("default")))
const struct sk_engine_vtable *sk_prusa_engine(uint32_t abi_major);

#ifdef __cplusplus
}
#endif

#endif /* SK_PRUSA_ENGINE_H */

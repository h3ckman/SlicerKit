// SPDX-License-Identifier: AGPL-3.0-only
/*
 * sk_orca_engine.h: the only public symbol of SlicerKitOrca's engine binary.
 *
 * Returns OrcaSlicer's SlicerKit engine table for the requested ABI major version,
 * or NULL if this build doesn't implement it. The struct is defined by SlicerKit
 * (abi/sk_engine.h); it is only forward-declared here, so this module never
 * redefines SlicerKit's types. Swift sees the result as an OpaquePointer, which
 * SlicerKit casts to its own sk_engine_vtable.
 *
 * Part of SlicerKitOrca (AGPL-3.0-only).
 */
#ifndef SK_ORCA_ENGINE_H
#define SK_ORCA_ENGINE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct sk_engine_vtable;

__attribute__((visibility("default")))
const struct sk_engine_vtable *sk_orca_engine(uint32_t abi_major);

#ifdef __cplusplus
}
#endif

#endif /* SK_ORCA_ENGINE_H */

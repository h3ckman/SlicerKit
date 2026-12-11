/*
 * sk_native_engine.h: the entry point of SlicerKit's own engine (engines/native).
 *
 * The library exports exactly this symbol; everything else is reached through the table it
 * returns, as abi/sk_engine.h describes.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
#ifndef SK_NATIVE_ENGINE_H
#define SK_NATIVE_ENGINE_H

#include "sk_engine.h"

#ifdef __cplusplus
extern "C" {
#endif

/* The table for ABI major version `abi_major` (1), or NULL. */
const struct sk_engine_vtable *sk_native_engine(uint32_t abi_major);

#ifdef __cplusplus
}
#endif

#endif /* SK_NATIVE_ENGINE_H */

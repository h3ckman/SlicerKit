// SPDX-License-Identifier: MPL-2.0
/*
 * sk_engine_check.c: compile-time checks for sk_engine.h. Defines no symbols.
 *
 * SwiftPM needs at least one source file to build the SlicerKitABI library product
 * (a header-only C target fails at the archive step), so this file doubles as a
 * check that the header compiles as plain C11 and that the table's version fields
 * stay at the front, where every caller reads them before anything else.
 */
#include "sk_engine.h"

_Static_assert(offsetof(sk_engine_vtable, abi_major) == 0,
               "abi_major must be the first field of sk_engine_vtable");
_Static_assert(offsetof(sk_engine_vtable, abi_minor) == sizeof(uint32_t),
               "abi_minor must follow abi_major");
_Static_assert(SK_ABI_VERSION_MAJOR == 1u, "SlicerKit's Swift code implements ABI major 1");
_Static_assert(offsetof(sk_engine_vtable, last_error_json) ==
                   offsetof(sk_engine_vtable, last_error) + sizeof(void *),
               "ABI 1.1 appends last_error_json right after the 1.0 table");

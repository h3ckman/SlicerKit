// SPDX-License-Identifier: AGPL-3.0-only
/*
 * profiles.cpp: the catalog of printers and profiles, and one configuration out of a selection.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "shim.hpp"

namespace sk_prusa {

sk_status load_profiles(sk_engine *, const char *, const char **) {
    return fail(SK_ERR_UNSUPPORTED, "load_profiles: not in this engine yet");
}

sk_status resolve_profiles(sk_engine *, const char *, const char **) {
    return fail(SK_ERR_UNSUPPORTED, "resolve_profiles: not in this engine yet");
}

} // namespace sk_prusa

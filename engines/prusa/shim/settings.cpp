// SPDX-License-Identifier: AGPL-3.0-only
/*
 * settings.cpp: the settings schema and the check of a configuration.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "shim.hpp"

namespace sk_prusa {

sk_status settings_schema_json(sk_engine *, const char **) {
    return fail(SK_ERR_UNSUPPORTED, "settings_schema_json: not in this engine yet");
}

sk_status validate_config(sk_engine *, const char *, const char **) {
    return fail(SK_ERR_UNSUPPORTED, "validate_config: not in this engine yet");
}

} // namespace sk_prusa

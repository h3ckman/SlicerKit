// SPDX-License-Identifier: AGPL-3.0-only
/*
 * selection.cpp: see selection.hpp.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "selection.hpp"

#include "shim.hpp"

namespace sk_prusa {

FlatSettings flattened(const Slic3r::Domain::Preset::SelectedPreset &) {
    throw Failure(SK_ERR_UNSUPPORTED, "settings as a flat list: not in this engine yet");
}

Slic3r::Domain::Preset::SelectedPreset selection_from(const FlatSettings &) {
    throw Failure(SK_ERR_UNSUPPORTED, "settings from a flat list: not in this engine yet");
}

} // namespace sk_prusa

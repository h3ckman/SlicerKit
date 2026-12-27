// SPDX-License-Identifier: AGPL-3.0-only
/*
 * selection.hpp: one printer with its print settings and filament, in PrusaSlicer's types and as
 * the flat list of texts that crosses the ABI.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#ifndef SK_PRUSA_SELECTION_HPP
#define SK_PRUSA_SELECTION_HPP

#include <Slic3r/Domain/Preset/SelectedPreset.hpp>

#include <map>
#include <string>

namespace sk_prusa {

using FlatSettings = std::map<std::string, std::string>;

// Every setting of the selection by its key, and the hardware and the profiles it's for under a key
// of SlicerKit's own.
FlatSettings flattened(const Slic3r::Domain::Preset::SelectedPreset &selection);

// flattened() turned around. Throws Failure for a key or a value that PrusaSlicer doesn't know.
Slic3r::Domain::Preset::SelectedPreset selection_from(const FlatSettings &settings);

} // namespace sk_prusa

#endif // SK_PRUSA_SELECTION_HPP

// SPDX-License-Identifier: AGPL-3.0-only
/*
 * selection.hpp: one printer with its print settings and filament, in PrusaSlicer's types and as
 * the flat list of texts that crosses the ABI.
 *
 * PrusaSlicer 3.0 keeps settings in boxes (printer, print, tool, filament), each value with its
 * type, next to a description of the printer's hardware. The flat list has every setting of every
 * box by its key: no key is in two of them. A box can also hold exceptions to another box's
 * settings, such as a filament's own retraction. Those are in the list as "filament.<key>" and
 * "tool.<key>". The hardware and the profiles' names are one JSON text under profiles_key.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#ifndef SK_PRUSA_SELECTION_HPP
#define SK_PRUSA_SELECTION_HPP

#include "shim.hpp"

#include <Slic3r/Domain/ConfigPack.hpp>
#include <Slic3r/Domain/ConfigValue.hpp>
#include <Slic3r/Domain/Preset/SelectedPreset.hpp>

#include <functional>
#include <map>
#include <string>
#include <utility>
#include <vector>

namespace sk_prusa {

using FlatSettings = std::map<std::string, std::string>;

// SlicerKit's own key, for what PrusaSlicer has beside its settings.
inline const std::string profiles_key = "slicerkit_prusa_profiles";

// A value as text: 1 or 0, 0.2, 15%, 200x210, a choice's name, and lists of them with commas.
// A list of texts is a JSON array.
std::string text_of(const Slic3r::Domain::ConfigValue &value);

// Reads text_of() back into an item. Throws std::invalid_argument, with a sentence that says what
// the setting takes, and leaves the item as it was.
void set_text(Slic3r::Domain::ConfigItem &item, const std::string &text);

// The boxes with the settings of a one-tool printer, each with the prefix of its exceptions.
using Boxes = std::vector<std::pair<std::string, std::reference_wrapper<Slic3r::Domain::ConfigBox>>>;
Boxes boxes(Slic3r::Domain::ConfigPackFDM &config);

// The settings of a JSON object that has a text for each key. Throws Failure for anything else.
FlatSettings flat_settings(const json &document);

// The value of a print setting that a slice goes by: the filament's exception to it, or else the
// printer's or the tool's, or else the print setting's own.
Slic3r::Domain::ConfigValue value_in_slice(const Slic3r::Domain::ConfigPackFDM &config, const std::string &key);

// The first tool's nozzle, in millimeters.
double nozzle_diameter(const Slic3r::Domain::Preset::HwPrinterConfig &hardware);

// Every setting of the selection by its key, and the hardware and the profiles it's for.
FlatSettings flattened(const Slic3r::Domain::Preset::SelectedPreset &selection);

// What's wrong with a list that hasn't got profiles_key.
Failure missing_profiles();

// Throws Failure for values that are fine by themselves and can't be sliced together.
void check_together(const Slic3r::Domain::ConfigPackFDM &config);

// flattened() turned around. A setting that isn't in the list has PrusaSlicer's own default. Throws
// Failure for a key or a value that PrusaSlicer doesn't know, and for what check_together() finds.
Slic3r::Domain::Preset::SelectedPreset selection_from(const FlatSettings &settings);

// PrusaSlicer's settings with their defaults, set one by one from entries of the list.
class EditableConfig {
public:
    EditableConfig();
    EditableConfig(const EditableConfig &) = delete;
    // Throws Failure for a key or a value that PrusaSlicer doesn't know, and changes nothing then.
    void set(const std::string &key, const std::string &text);
    const Slic3r::Domain::ConfigPackFDM &config() const { return pack; }

private:
    Slic3r::Domain::ConfigPackFDM pack{1};
    std::map<std::string, Slic3r::Domain::ConfigItem *> items;
    std::map<std::string, std::pair<Slic3r::Domain::ConfigOverrides *, Slic3r::Domain::ConfigItem *>> exceptions;
};

// Gives a setting this value for the whole print: an exception to it gets the value too. Throws
// Failure for a key or a value that PrusaSlicer doesn't know.
void set_everywhere(FlatSettings &settings, const std::string &key, const std::string &text);

} // namespace sk_prusa

#endif // SK_PRUSA_SELECTION_HPP

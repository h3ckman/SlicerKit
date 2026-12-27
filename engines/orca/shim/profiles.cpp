// SPDX-License-Identifier: AGPL-3.0-only
/*
 * profiles.cpp: load_profiles and resolve_profiles for the OrcaSlicer ABI shim.
 *
 * Orca's profiles are JSON files in vendor bundles: <root>/<Vendor>.json lists the
 * bundle's machine, process, and filament files, which live under <root>/<Vendor>/.
 * Each file may name a parent ("inherits") in the same bundle; filaments may also
 * inherit from OrcaFilamentLibrary. Only files with "instantiation": "true" are
 * selectable; the rest are bases.
 *
 * What the catalog says about a profile comes from the nearest file in its chain that has
 * the key, the way its settings do. Catalog ids are "<Vendor>/<name>", stable for a given
 * set of profile files.
 *
 * resolve_profiles starts from libslic3r's defaults and loads each file of the
 * printer, process, and filament chains, base first, with libslic3r's own JSON
 * loader (which also renames legacy keys). Then it picks the build plate the desktop app
 * would start with, since libslic3r's own default is another, and applies the overrides.
 *
 * Written for SlicerKit. Part of SlicerKitOrca (AGPL-3.0-only).
 */
#include "shim.hpp"

#include <libslic3r/BoundingBox.hpp>
#include <libslic3r/Config.hpp>
#include <libslic3r/GCode/Thumbnails.hpp>
#include <libslic3r/PrintConfig.hpp>

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <new>
#include <optional>

namespace fs = std::filesystem;

namespace sk_orca {

namespace {

// Other vendors' filaments inherit from this bundle; it is searched after the profile's own.
const char *const kFilamentLibrary = "OrcaFilamentLibrary";
// Inheritance deeper than this is treated as a cycle.
const int kMaxInheritanceDepth = 32;

std::string key_of(const std::string &vendor, const std::string &type) {
    return vendor + "|" + type;
}

std::string first_string(const json &value) {
    if (value.is_string()) return value.get<std::string>();
    if (value.is_array() && !value.empty() && value[0].is_string()) return value[0].get<std::string>();
    return {};
}

// The names in a list setting: an array, or one text the way libslic3r writes such a list.
std::vector<std::string> string_list(const json &value) {
    std::vector<std::string> names;
    if (value.is_string()) {
        Slic3r::unescape_strings_cstyle(value.get<std::string>(), names);
    } else if (value.is_array()) {
        for (const json &item : value)
            if (item.is_string()) names.push_back(item.get<std::string>());
    }
    names.erase(std::remove(names.begin(), names.end(), std::string()), names.end());
    return names;
}

// A setting that profiles write as one text or as an array of its parts, as the one text that
// libslic3r's own readers take.
std::string joined(const json &value) {
    if (!value.is_array()) return first_string(value);
    std::string text;
    for (const json &item : value)
        if (item.is_string()) text += (text.empty() ? "" : ",") + item.get<std::string>();
    return text;
}

bool is_true(const json &value) {
    if (value.is_boolean()) return value.get<bool>();
    if (value.is_string()) return value.get<std::string>() == "true" || value.get<std::string>() == "1";
    return false;
}

json read_json_file(const fs::path &path) {
    std::ifstream stream(path);
    if (!stream) throw std::runtime_error("can't read " + path.string());
    return json::parse(stream);
}

// Reads one vendor bundle. A broken bundle or file is skipped, never fatal: one vendor
// must not take the others down.
void index_vendor(ProfileIndex &index, const fs::path &bundle, std::vector<std::string> &problems) {
    const std::string vendor = bundle.stem().string();
    json document;
    try {
        document = read_json_file(bundle);
    } catch (const std::exception &error) {
        problems.push_back(vendor + ": " + error.what());
        return;
    }
    static const std::pair<const char *, const char *> lists[] = {
        {"machine_list", "machine"}, {"process_list", "process"}, {"filament_list", "filament"}};
    for (const auto &[list, type] : lists) {
        if (!document.contains(list) || !document[list].is_array()) continue;
        for (const json &item : document[list]) {
            if (!item.is_object() || !item.contains("sub_path")) continue;
            ProfileEntry entry;
            entry.vendor = vendor;
            entry.type = type;
            entry.path = (bundle.parent_path() / vendor / item["sub_path"].get<std::string>()).string();
            try {
                json profile = read_json_file(entry.path);
                entry.name = profile.value("name", item.value("name", std::string()));
                entry.inherits = profile.value("inherits", std::string());
                entry.instantiated = profile.contains("instantiation") && is_true(profile["instantiation"]);
                if (profile.contains("printer_model")) entry.printer_model = first_string(profile["printer_model"]);
                if (profile.contains("nozzle_diameter"))
                    entry.nozzle_diameter = std::strtod(first_string(profile["nozzle_diameter"]).c_str(), nullptr);
                if (profile.contains("default_print_profile"))
                    entry.default_process = first_string(profile["default_print_profile"]);
                if (profile.contains("default_filament_profile")) {
                    const auto names = string_list(profile["default_filament_profile"]);
                    entry.default_filament = names.empty() ? std::string() : names.front();
                }
                if (profile.contains("compatible_printers"))
                    entry.compatible_printers = string_list(profile["compatible_printers"]);
                if (profile.contains("printable_area")) entry.printable_area = joined(profile["printable_area"]);
                if (profile.contains("printable_height"))
                    entry.printable_height = std::strtod(first_string(profile["printable_height"]).c_str(), nullptr);
                if (profile.contains("thumbnails")) entry.thumbnails = joined(profile["thumbnails"]);
                if (profile.contains("thumbnails_format"))
                    entry.thumbnails_format = first_string(profile["thumbnails_format"]);
                if (profile.contains("filament_type")) entry.filament_type = first_string(profile["filament_type"]);
            } catch (const std::exception &error) {
                problems.push_back(entry.path + ": " + error.what());
                continue;
            }
            if (entry.name.empty()) continue;
            index.by_vendor_type[key_of(vendor, type)][entry.name] = std::move(entry);
        }
    }
}

std::string catalog_id(const ProfileEntry &entry) {
    return entry.vendor + "/" + entry.name;
}

// The profile that this one inherits from, or null when it names none or the profiles don't
// have it.
const ProfileEntry *parent_of(const ProfileIndex &index, const ProfileEntry &entry) {
    return entry.inherits.empty() ? nullptr : index.find(entry.vendor, entry.type, entry.inherits);
}

// What a profile has under a key: from its own file, or else from the nearest parent whose
// file has the key. No value when none has.
template <typename Value>
std::optional<Value> stated(const ProfileIndex &index, const ProfileEntry &profile,
                            std::optional<Value> ProfileEntry::*key) {
    const ProfileEntry *entry = &profile;
    for (int depth = 0; entry != nullptr && depth < kMaxInheritanceDepth; ++depth) {
        if (entry->*key) return entry->*key;
        entry = parent_of(index, *entry);
    }
    return std::nullopt;
}

// The same, empty (or 0) when none has the key.
template <typename Value>
Value inherited(const ProfileIndex &index, const ProfileEntry &profile, std::optional<Value> ProfileEntry::*key) {
    return stated(index, profile, key).value_or(Value());
}

// The corners of a printer's bed, read the way the slicer reads them for bed_box (job.cpp).
// Null when the profiles don't say, or not with corners that enclose anything.
json bed_outline(const std::string &printable_area) {
    Slic3r::ConfigOptionPoints area;
    if (!area.deserialize(printable_area) || area.values.size() < 3) return nullptr;
    const Slic3r::BoundingBoxf box(area.values);
    if (box.size().x() <= 0 || box.size().y() <= 0) return nullptr;
    json corners = json::array();
    for (const Slic3r::Vec2d &corner : area.values) corners.push_back({corner.x(), corner.y()});
    return corners;
}

// The pictures a printer wants, read the way the slicer reads them. A size without a format is
// in the printer's thumbnails_format, else a PNG, which is what the slicer takes it for. Null
// when the profiles don't say, when they can't be read, or when they want only formats a job
// can't ask for (SlicerKit's are PNG, JPG and QOI).
json pictures(const std::optional<std::string> &thumbnails, const std::string &format) {
    using Slic3r::GCodeThumbnailsFormat;
    if (!thumbnails) return nullptr;
    const auto [wanted, errors] = Slic3r::GCodeThumbnails::make_and_check_thumbnail_list(*thumbnails, format);
    if (errors != Slic3r::ThumbnailErrors()) return nullptr;
    json pictures = json::array();
    for (const auto &[kind, size] : wanted) {
        const char *name = kind == GCodeThumbnailsFormat::PNG ? "png" : kind == GCodeThumbnailsFormat::JPG ? "jpg"
                         : kind == GCodeThumbnailsFormat::QOI ? "qoi" : nullptr;
        if (name != nullptr) pictures.push_back({{"width", int(size.x())}, {"height", int(size.y())}, {"format", name}});
    }
    return pictures.empty() && !wanted.empty() ? json(nullptr) : pictures;
}

// Whether a process or filament names the printer among those it's meant for. The catalog
// lists them by the profile's own vendor (load_profiles).
bool lists_printer(const ProfileIndex &index, const ProfileEntry &profile, const ProfileEntry &printer) {
    if (profile.vendor != printer.vendor) return false;
    const auto printers = inherited(index, profile, &ProfileEntry::compatible_printers);
    return std::find(printers.begin(), printers.end(), printer.name) != printers.end();
}

// A profile's name without the printers after the "@": "0.20mm Standard" of
// "0.20mm Standard @Creality K1C".
std::string plain_name(const std::string &name) {
    std::string plain = name.substr(0, name.find('@'));
    plain.erase(plain.find_last_not_of(' ') + 1);
    return plain;
}

// The catalog id of the process or filament a printer starts with: the one it names, when
// that's in the catalog and meant for the printer. Some of Orca's printers still name one that
// was renamed since, or one written for another model. Then it's the profile with the same
// plain name that lists the printer, and null when there's none, or more than one to pick from.
json default_id(const ProfileIndex &index, const ProfileEntry &printer, const std::string &type,
                const std::string &name) {
    if (name.empty()) return nullptr;
    const ProfileEntry *named = index.find(printer.vendor, type, name);
    if (named != nullptr && named->instantiated &&
        (lists_printer(index, *named, printer) ||
         inherited(index, *named, &ProfileEntry::compatible_printers).empty()))
        return catalog_id(*named);
    const auto profiles = index.by_vendor_type.find(key_of(printer.vendor, type));
    if (profiles == index.by_vendor_type.end()) return nullptr;
    const ProfileEntry *renamed = nullptr;
    for (const auto &[_, entry] : profiles->second) {
        if (!entry.instantiated || plain_name(entry.name) != plain_name(name) || !lists_printer(index, entry, printer))
            continue;
        if (renamed != nullptr) return nullptr;
        renamed = &entry;
    }
    return renamed == nullptr ? json(nullptr) : json(catalog_id(*renamed));
}

// Splits "<Vendor>/<name>" at the first slash (vendor folder names have none).
bool split_id(const std::string &id, std::string &vendor, std::string &name) {
    auto slash = id.find('/');
    if (slash == std::string::npos || slash == 0 || slash + 1 == id.size()) return false;
    vendor = id.substr(0, slash);
    name = id.substr(slash + 1);
    return true;
}

// The files of a profile's chain, base first.
sk_status chain_for(const ProfileIndex &index, const std::string &id, const std::string &type,
                    std::vector<const ProfileEntry *> &chain) {
    std::string vendor, name;
    if (!split_id(id, vendor, name))
        return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: \"" + id + "\" isn't a catalog id");
    const ProfileEntry *entry = index.find(vendor, type, name);
    if (entry == nullptr || !entry->instantiated)
        return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: no " + type + " profile \"" + id + "\"");
    chain.clear();
    while (entry != nullptr) {
        if ((int)chain.size() >= kMaxInheritanceDepth)
            return fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: \"" + id + "\" inherits in a cycle");
        chain.insert(chain.begin(), entry);
        if (entry->inherits.empty()) break;
        const ProfileEntry *parent = parent_of(index, *entry);
        if (parent == nullptr)
            return fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: \"" + entry->name + "\" inherits \"" +
                                                   entry->inherits + "\", which isn't in the profiles");
        entry = parent;
    }
    return SK_OK;
}

sk_status apply_chain(Slic3r::DynamicPrintConfig &config, const std::vector<const ProfileEntry *> &chain) {
    for (const ProfileEntry *entry : chain) {
        Slic3r::ConfigSubstitutionContext substitutions(Slic3r::ForwardCompatibilitySubstitutionRule::EnableSilent);
        std::map<std::string, std::string> key_values;
        std::string reason;
        if (config.load_from_json(entry->path, substitutions, false, key_values, reason) != 0)
            return fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: can't load \"" + entry->name + "\"" +
                                                   (reason.empty() ? std::string() : ": " + reason));
    }
    return SK_OK;
}

// The build plate the desktop app starts a printer on when nobody has picked one: the one the
// printer's profile names (default_bed_type, as a name or as the enum's number), else the High
// Temp Plate. Orca keeps a bed temperature for each kind of plate, so this decides how hot the
// bed gets. The same rule as Preset::get_default_bed_type, which needs the desktop's
// PresetBundle, without its exception for some Bambu Lab models.
Slic3r::BedType default_plate(const Slic3r::DynamicPrintConfig &printer) {
    const auto *option = printer.option<Slic3r::ConfigOptionString>("default_bed_type");
    const std::string named = option == nullptr ? std::string() : option->value;
    Slic3r::BedType plate;
    if (Slic3r::ConfigOptionEnum<Slic3r::BedType>::from_string(named, plate) && plate > Slic3r::btDefault &&
        plate < Slic3r::btCount)
        return plate;
    const int number = std::atoi(named.c_str());
    return number > Slic3r::btDefault && number < Slic3r::btCount ? Slic3r::BedType(number) : Slic3r::btPEI;
}

} // namespace

void reset_to_defaults(Slic3r::DynamicPrintConfig &config) {
    config = Slic3r::DynamicPrintConfig::full_print_config();
    // The defaults copy enum-list options without their value tables (keys_map is null),
    // and deserializing into such an option dereferences it. The desktop app never
    // deserializes into a copy of the defaults, so it doesn't notice; reattach them here.
    for (const std::string &key : config.keys()) {
        const Slic3r::ConfigOptionDef *def = config.def()->get(key);
        if (def == nullptr || def->enum_keys_map == nullptr) continue;
        Slic3r::ConfigOption *option = config.optptr(key);
        if (auto *list = dynamic_cast<Slic3r::ConfigOptionEnumsGeneric *>(option)) {
            if (list->keys_map == nullptr) list->keys_map = def->enum_keys_map;
        } else if (auto *nullable = dynamic_cast<Slic3r::ConfigOptionEnumsGenericNullable *>(option)) {
            if (nullable->keys_map == nullptr) nullable->keys_map = def->enum_keys_map;
        } else if (auto *single = dynamic_cast<Slic3r::ConfigOptionEnumGeneric *>(option)) {
            if (single->keys_map == nullptr) single->keys_map = def->enum_keys_map;
        }
    }
}

const ProfileEntry *ProfileIndex::find(const std::string &vendor, const std::string &type,
                                       const std::string &name) const {
    for (const std::string &where : {vendor, std::string(kFilamentLibrary)}) {
        if (where == kFilamentLibrary && type != "filament" && where != vendor) break;
        auto bucket = by_vendor_type.find(key_of(where, type));
        if (bucket == by_vendor_type.end()) continue;
        auto found = bucket->second.find(name);
        if (found != bucket->second.end()) return &found->second;
    }
    return nullptr;
}

sk_status load_profiles(sk_engine *engine, const char *folder_path, const char **out_catalog_json) {
    if (engine == nullptr || out_catalog_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "load_profiles: engine or out_catalog_json is NULL");
    *out_catalog_json = nullptr;
    try {
        fs::path root = (folder_path && *folder_path) ? fs::path(folder_path)
                                                      : fs::path(engine->resources_dir) / "profiles";
        std::error_code error;
        if (!fs::is_directory(root, error))
            return fail(SK_ERR_IO, "load_profiles: no profile folder at " + root.string());

        ProfileIndex index;
        index.root = root.string();
        std::vector<std::string> problems;
        std::vector<fs::path> bundles;
        for (const auto &item : fs::directory_iterator(root, error))
            if (item.is_regular_file() && item.path().extension() == ".json") bundles.push_back(item.path());
        std::sort(bundles.begin(), bundles.end());
        for (const fs::path &bundle : bundles) index_vendor(index, bundle, problems);

        json printers = json::array(), processes = json::array(), filaments = json::array();
        for (const auto &[bucket_key, entries] : index.by_vendor_type) {
            for (const auto &[name, entry] : entries) {
                if (!entry.instantiated) continue;
                if (entry.type == "machine") {
                    json printer = {{"id", catalog_id(entry)}, {"name", entry.name}, {"vendor", entry.vendor}};
                    const std::string model = inherited(index, entry, &ProfileEntry::printer_model);
                    const double nozzle = inherited(index, entry, &ProfileEntry::nozzle_diameter);
                    printer["model"] = model.empty() ? json(nullptr) : json(model);
                    printer["nozzle_diameter"] = nozzle > 0 ? json(nozzle) : json(nullptr);
                    printer["default_process"] =
                        default_id(index, entry, "process", inherited(index, entry, &ProfileEntry::default_process));
                    printer["default_filament"] =
                        default_id(index, entry, "filament", inherited(index, entry, &ProfileEntry::default_filament));
                    const double height = inherited(index, entry, &ProfileEntry::printable_height);
                    printer["bed_outline"] = bed_outline(inherited(index, entry, &ProfileEntry::printable_area));
                    printer["printable_height"] = height > 0 ? json(height) : json(nullptr);
                    printer["thumbnails"] = pictures(stated(index, entry, &ProfileEntry::thumbnails),
                                                     inherited(index, entry, &ProfileEntry::thumbnails_format));
                    printers.push_back(std::move(printer));
                } else {
                    json profile = {{"id", catalog_id(entry)}, {"name", entry.name}, {"vendor", entry.vendor}};
                    json ids = json::array();
                    for (const std::string &printer : inherited(index, entry, &ProfileEntry::compatible_printers))
                        ids.push_back(entry.vendor + "/" + printer);
                    profile["compatible_printers"] = ids.empty() ? json(nullptr) : std::move(ids);
                    if (entry.type == "filament") {
                        const std::string material = inherited(index, entry, &ProfileEntry::filament_type);
                        profile["material"] = material.empty() ? json(nullptr) : json(material);
                    }
                    (entry.type == "process" ? processes : filaments).push_back(std::move(profile));
                }
            }
        }
        if (printers.empty())
            return fail(SK_ERR_IO, "load_profiles: no printer profiles in " + root.string() +
                                       (problems.empty() ? std::string() : " (first problem: " + problems.front() + ")"));

        engine->profiles = std::move(index);
        engine->profiles_loaded = true;
        json catalog = {{"printers", std::move(printers)}, {"processes", std::move(processes)},
                        {"filaments", std::move(filaments)}};
        engine->out_json = catalog.dump();
        *out_catalog_json = engine->out_json.c_str();
        clear_error();
        return SK_OK;
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "load_profiles: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("load_profiles: ") + error.what());
    } catch (...) {
        return fail(SK_ERR_INTERNAL, "load_profiles: unknown error");
    }
}

sk_status resolve_profiles(sk_engine *engine, const char *selection_json, const char **out_config_json) {
    if (engine == nullptr || out_config_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: engine or out_config_json is NULL");
    *out_config_json = nullptr;
    if (!engine->profiles_loaded)
        return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: call load_profiles first");
    try {
        json selection = json::parse(selection_json ? selection_json : "");
        if (!selection.is_object() || !selection.contains("printer") || !selection.contains("process") ||
            !selection.contains("filaments") || !selection["filaments"].is_array())
            return fail(SK_ERR_INVALID_ARGUMENT,
                        "resolve_profiles: the selection needs \"printer\", \"process\", and \"filaments\"");
        if (selection["filaments"].size() != 1)
            return fail(SK_ERR_UNSUPPORTED, "resolve_profiles: exactly one filament for now (multi_material isn't supported yet)");

        const std::string printer_id = selection["printer"].get<std::string>();
        const std::string process_id = selection["process"].get<std::string>();
        const std::string filament_id = selection["filaments"][0].get<std::string>();

        std::vector<const ProfileEntry *> printer, process, filament;
        sk_status status = chain_for(engine->profiles, printer_id, "machine", printer);
        if (status == SK_OK) status = chain_for(engine->profiles, process_id, "process", process);
        if (status == SK_OK) status = chain_for(engine->profiles, filament_id, "filament", filament);
        if (status != SK_OK) return status;

        Slic3r::DynamicPrintConfig config;
        reset_to_defaults(config);
        if ((status = apply_chain(config, printer)) != SK_OK) return status;
        const Slic3r::BedType plate = default_plate(config);
        if ((status = apply_chain(config, process)) != SK_OK) return status;
        if ((status = apply_chain(config, filament)) != SK_OK) return status;

        // Desktop Orca records which presets made the config; G-code headers print them.
        config.set_key_value("printer_settings_id", new Slic3r::ConfigOptionString(printer.back()->name));
        config.set_key_value("print_settings_id", new Slic3r::ConfigOptionString(process.back()->name));
        config.set_key_value("filament_settings_id", new Slic3r::ConfigOptionStrings({filament.back()->name}));
        config.erase("inherits");
        config.set_key_value("curr_bed_type", new Slic3r::ConfigOptionEnum<Slic3r::BedType>(plate));

        if (selection.contains("overrides")) {
            const json &overrides = selection["overrides"];
            if (!overrides.is_object())
                return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: \"overrides\" must be an object");
            Slic3r::ConfigSubstitutionContext substitutions(Slic3r::ForwardCompatibilitySubstitutionRule::Disable);
            for (const auto &[key, value] : overrides.items()) {
                if (!value.is_string())
                    return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: override \"" + key + "\" must be a string");
                if (config.def()->get(key) == nullptr)
                    return fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: unknown setting \"" + key + "\"");
                try {
                    config.set_deserialize(key, value.get<std::string>(), substitutions);
                } catch (const std::exception &error) {
                    return fail(SK_ERR_INVALID_CONFIG, "resolve_profiles: bad value for \"" + key + "\": " + error.what());
                }
            }
        }

        json flat = json::object();
        for (const std::string &key : config.keys()) flat[key] = config.opt_serialize(key);
        engine->out_json = flat.dump();
        *out_config_json = engine->out_json.c_str();
        clear_error();
        return SK_OK;
    } catch (const json::exception &error) {
        return fail(SK_ERR_INVALID_ARGUMENT, std::string("resolve_profiles: ") + error.what());
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "resolve_profiles: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("resolve_profiles: ") + error.what());
    } catch (...) {
        return fail(SK_ERR_INTERNAL, "resolve_profiles: unknown error");
    }
}

} // namespace sk_orca

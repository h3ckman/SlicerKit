// SPDX-License-Identifier: AGPL-3.0-only
/*
 * profiles.cpp: the list of printers and profiles, and one configuration out of a selection.
 *
 * PrusaSlicer 3.0's profiles are trees of YAML with a condition on each branch. Which ones fit a
 * printer only comes out of evaluating them for its hardware, so the list evaluates every printer
 * with every nozzle, and a selection evaluates its one printer.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "selection.hpp"
#include "shim.hpp"

#include <Slic3r/Biz/Preset/HwConfigEvaluator.hpp>
#include <Slic3r/Biz/Preset/IO/BundleLoader.hpp>
#include <Slic3r/Biz/Preset/PresetEvaluator.hpp>
#include <Slic3r/Domain/ConfigBoxesFDM.hpp>
#include <Slic3r/Domain/Preset/Bundle.hpp>

#include <fast_float.h>
#include <tbb/parallel_for.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <regex>
#include <set>
#include <sstream>

namespace sk_prusa {

namespace fs = std::filesystem;
namespace Preset = Slic3r::Domain::Preset;
using Slic3r::Biz::Preset::HwConfigEvaluator;
using Slic3r::Biz::Preset::PresetEvaluator;
using Slic3r::Domain::ConfigBox;
using Slic3r::Domain::Vec2ds;

namespace {

// ---------------------------------------------------------------- names

std::vector<std::string> words(const std::string &text) {
    std::istringstream stream(text);
    return {std::istream_iterator<std::string>(stream), {}};
}

std::string joined(const std::vector<std::string> &words) {
    std::string text;
    for (const std::string &word : words) text += (text.empty() ? "" : " ") + word;
    return text;
}

// What people call a printer: its profile's name without the maker, and when that's for two
// models, each of them. "Prusa CORE One & One+" is "CORE One" and "CORE One+": what follows the
// "&" takes the place of as many words at the end of the first name.
std::vector<std::string> model_names(const std::string &name, const std::string &maker) {
    std::vector<std::string> first = words(name), rest;
    if (first.size() > 1 && first.front() == maker) first.erase(first.begin());
    std::vector<std::vector<std::string>> parts = {{}};
    for (const std::string &word : first) {
        if (word == "&") parts.emplace_back();
        else parts.back().push_back(word);
    }
    std::vector<std::string> names = {joined(parts.front())};
    for (size_t index = 1; index < parts.size(); ++index) {
        std::vector<std::string> other = parts.front();
        other.resize(other.size() - std::min(other.size(), parts[index].size()));
        other.insert(other.end(), parts[index].begin(), parts[index].end());
        names.push_back(joined(other));
    }
    return names;
}

// The maker as people say it, "Prusa" and not "Prusa Research FFF": the word that every one of its
// printers' names starts with.
std::string maker_name(const Preset::VendorData &vendor) {
    std::set<std::string> first;
    for (const auto &printer : vendor.printer_configs) {
        const auto name = words(printer.name);
        first.insert(name.size() > 1 ? name.front() : "");
    }
    return first.size() == 1 && !first.begin()->empty() ? *first.begin() : vendor.info.name;
}

// ---------------------------------------------------------------- the profiles of a folder

struct Printer {
    std::string id;                         // in the list
    std::string maker;
    const Preset::VendorData *vendor;
    const PresetEvaluator *evaluator;       // for everything of this maker
    Preset::HwPrinterConfig hardware;       // with this nozzle
};

} // namespace

// A folder of profiles, read once.
struct Profiles {
    Profiles() = default;
    Profiles(const Profiles &) = delete;
    // Each evaluator puts back the handler for failed checks that it found when it was made.
    ~Profiles() {
        evaluators.clear();
        catch_failed_checks();
    }

    Preset::Bundle bundle;
    std::vector<std::unique_ptr<PresetEvaluator>> evaluators;
    std::vector<Printer> printers;
    std::string catalog;                    // the ABI's document
};

namespace {

std::string id_of(const Preset::VendorData &vendor, const std::string &id) {
    return vendor.info.id + "/" + id;
}

// PrusaSlicer leaves out a maker whose files it can't read, and only logs that.
void check_all_read(const fs::path &folder, const Preset::Bundle &bundle) {
    for (const auto &source : fs::directory_iterator(folder)) {
        if (!source.is_directory()) continue;
        for (const auto &maker : fs::directory_iterator(source.path())) {
            if (!fs::exists(maker.path() / "vendor.yaml")) continue;
            const std::string name = maker.path().filename().string();
            const auto is_it = [&](const auto &entry) { return entry.second.vendor_data.info.id == name; };
            if (std::none_of(bundle.vendor_bundles.begin(), bundle.vendor_bundles.end(), is_it))
                throw Failure(SK_ERR_IO, "PrusaSlicer can't read the profiles in " + maker.path().string() + ", or its vendor.yaml has another id than the folder's name");
        }
    }
}

// Every printer with one tool and no filament changer, once for each nozzle that fits it: the one
// it's sold with first. The makers' families give the order.
std::vector<Printer> printers_of(const Preset::VendorData &vendor, const PresetEvaluator &evaluator) {
    const HwConfigEvaluator hardware_evaluator;
    const std::string maker = maker_name(vendor);
    std::vector<const Preset::HwPrinterConfigTemplate *> order;
    const auto add = [&](const Preset::HwPrinterConfigTemplate *entry) {
        if (entry != nullptr && std::find(order.begin(), order.end(), entry) == order.end()) order.push_back(entry);
    };
    for (const auto &family : vendor.info.printer_families)
        for (const std::string &id : family.printer_configs_order) add(vendor.find_printer_config_template_by_id(id));
    for (const auto &entry : vendor.printer_configs) add(&entry);

    std::vector<Printer> printers;
    for (const auto *entry : order) {
        const auto as_sold = hardware_evaluator.create_printer_config(*entry, vendor);
        if (as_sold.technology != Slic3r::Domain::PrinterTechnology::FFF || as_sold.tool_count != 1 || as_sold.tools.size() != 1
            || !as_sold.feeders.empty())
            continue;
        const size_t first = printers.size();
        const auto &tools = vendor.defs.at(as_sold.technology).tools;
        for (auto tool = hardware_evaluator.iterate_tools(as_sold, tools); tool != std::end(tool); ++tool) {
            const std::string &nozzle = (*tool).id;
            Printer printer{id_of(vendor, entry->id + "/" + nozzle), maker, &vendor, &evaluator, as_sold};
            if (nozzle != as_sold.tools.front().id) printer.hardware.tools = {Slic3r::Biz::Preset::from_def(vendor, *tool)};
            // PrusaSlicer makes up an id, and the same job has to give the same file.
            printer.hardware.id = printer.id;
            printer.hardware.name = Preset::suggest_name(printer.hardware, vendor, false);
            printers.push_back(std::move(printer));
        }
        std::stable_partition(printers.begin() + long(first), printers.end(), [&](const Printer &printer) {
            return printer.hardware.tools.front().id == as_sold.tools.front().id;
        });
    }
    return printers;
}

// ---------------------------------------------------------------- one printer's profiles

std::string text_in(const ConfigBox &box, const char *key) {
    return box.items.opt(key).get<std::string>();
}

// The profile that another one names, without the part after the "@".
template <typename Profile>
const Profile *named(const std::vector<Profile> &profiles, const std::string &name) {
    for (const Profile &profile : profiles)
        if (profile.preset.short_name() == name) return &profile;
    return nullptr;
}

template <typename Profile>
const Profile *with_id(const std::vector<Profile> &profiles, const Preset::VendorData &vendor, const std::string &id) {
    for (const Profile &profile : profiles)
        if (id_of(vendor, profile.preset.id) == id) return &profile;
    return nullptr;
}

const std::vector<Preset::EvaluatedMaterialPreset> &filaments_of(const Preset::EvaluatedPrintPreset &print) {
    static const std::vector<Preset::EvaluatedMaterialPreset> none;
    return print.materials.empty() ? none : print.materials.front();
}

// The print setting that the printer's profile names. When that one is gone, the only one with its
// layer height clearly replaced it. Several, or none, and the person has to choose: PrusaSlicer's app
// takes the first that fits, which can be a very different one (abi/schemas/catalog.schema.json).
const Preset::EvaluatedPrintPreset *starting_print(const std::vector<Preset::EvaluatedPrintPreset> &prints, const std::string &name) {
    if (const auto *print = named(prints, name)) return print;
    double height = 0;      // "0.15mm QUALITY" starts with it
    if (fast_float::from_chars(name.data(), name.data() + name.size(), height).ec != std::errc()) return nullptr;
    const Preset::EvaluatedPrintPreset *found = nullptr;
    for (const auto &print : prints) {
        if (std::abs(print.preset.config_box().items.opt("layer_height").get<double>() - height) > 1e-6) continue;
        if (found != nullptr) return nullptr;
        found = &print;
    }
    return found;
}

// The filament that the starting print setting names. Without one, the filament that every print
// setting for the printer names, if they agree.
const Preset::EvaluatedMaterialPreset *starting_filament(const std::vector<Preset::EvaluatedPrintPreset> &prints, const Preset::EvaluatedPrintPreset *print) {
    const auto of = [](const Preset::EvaluatedPrintPreset &one) {
        return named(filaments_of(one), text_in(one.preset.config_box(), "default_material"));
    };
    if (print != nullptr) return of(*print);
    const Preset::EvaluatedMaterialPreset *found = prints.empty() ? nullptr : of(prints.front());
    for (const auto &one : prints) {
        const auto *filament = of(one);
        if (found == nullptr || filament == nullptr || filament->preset.id != found->preset.id) return nullptr;
    }
    return found;
}

// The pictures as a job's options ask for them. Null when the profile wants only kinds that a job
// can't ask for.
json pictures(const std::string &text) {
    static const std::regex one(R"((\d+)x(\d+)/(\w+))");
    static const std::map<std::string, const char *> formats = {{"PNG", "png"}, {"JPG", "jpg"}, {"QOI", "qoi"}};
    json pictures = json::array();
    bool is_asked = false;
    for (std::sregex_iterator match(text.begin(), text.end(), one), end; match != end; ++match) {
        is_asked = true;
        if (const auto format = formats.find((*match)[3]); format != formats.end())
            pictures.push_back({{"width", std::stoi((*match)[1])}, {"height", std::stoi((*match)[2])}, {"format", format->second}});
    }
    return pictures.empty() && (is_asked || !text.empty()) ? json(nullptr) : pictures;
}

// What the list says of one printer, and of the profiles that fit it.
struct Listed {
    struct Profile {
        std::string id, name, material;
    };
    json printer;                           // null when nothing fits it
    std::vector<Profile> processes, filaments;
};

Listed listed(const Printer &printer) {
    const Preset::VendorData &vendor = *printer.vendor;
    const auto evaluated = printer.evaluator->evaluate(printer.hardware);
    if (evaluated.empty()) return {};
    const auto &prints = evaluated.front().prints;
    const ConfigBox &settings = evaluated.front().preset.config_box();
    const auto *print = starting_print(prints, text_in(settings, "default_print"));
    const auto *filament = starting_filament(prints, print);

    Listed listed;
    std::set<std::string> seen;
    for (const auto &each : prints) {
        listed.processes.push_back({id_of(vendor, each.preset.id), std::string(each.preset.short_name()), ""});
        for (const auto &one : filaments_of(each)) {
            if (!seen.insert(one.preset.id).second) continue;
            // Every other maker of filament and slicer says TPU.
            const std::string type = text_in(one.preset.config_box(), "filament_type");
            listed.filaments.push_back({id_of(vendor, one.preset.id), std::string(one.preset.short_name()), type == "FLEX" ? "TPU" : type});
        }
    }
    if (listed.filaments.empty()) return {};
    json outline = json::array();
    for (const auto &corner : settings.items.opt("bed_shape").get<Vec2ds>()) outline.push_back({corner.x(), corner.y()});
    const double height = settings.items.opt("max_print_height").get<double>();
    std::vector<std::string> names = model_names(printer.hardware.short_name, printer.maker);
    listed.printer = {
        {"id", printer.id},
        {"name", printer.hardware.name},
        {"vendor", printer.maker},
        {"model", names.front()},
        {"other_model_names", std::vector<std::string>(names.begin() + 1, names.end())},
        {"nozzle_diameter", nozzle_diameter(printer.hardware)},
        {"bed_outline", outline.size() < 3 ? json(nullptr) : std::move(outline)},
        {"printable_height", height > 0 ? json(height) : json(nullptr)},
        {"thumbnails", pictures(text_in(settings, "thumbnails"))},
        {"default_process", print == nullptr ? json(nullptr) : json(id_of(vendor, print->preset.id))},
        {"default_filament", filament == nullptr ? json(nullptr) : json(id_of(vendor, filament->preset.id))},
    };
    return listed;
}

// ---------------------------------------------------------------- the list

// The profiles in the order they're first seen, each with the printers it fits.
class Merged {
public:
    void add(const Listed::Profile &profile, const Printer &printer) {
        const auto [entry, is_new] = places.try_emplace(profile.id, all.size());
        if (is_new) {
            all.push_back({{"id", profile.id}, {"name", profile.name}, {"vendor", printer.maker}, {"compatible_printers", json::array()}});
            if (!profile.material.empty()) all.back()["material"] = profile.material;
        }
        all[entry->second]["compatible_printers"].push_back(printer.id);
    }
    json all = json::array();

private:
    std::map<std::string, size_t> places;
};

std::shared_ptr<const Profiles> read_profiles(const fs::path &folder, int max_threads) {
    if (!fs::is_directory(folder)) throw Failure(SK_ERR_IO, "no profile folder at " + folder.string());
    auto profiles = std::make_shared<Profiles>();
    Slic3r::Biz::Preset::IO::BundlePaths paths;
    paths.app_bundle_path = folder.string();
    with_threads(max_threads, [&] { profiles->bundle = Slic3r::Biz::Preset::IO::load_bundle(paths); });
    check_all_read(folder, profiles->bundle);

    std::vector<Listed> all;
    with_threads(max_threads, [&] {
        for (const auto &[id, vendor] : profiles->bundle.vendor_bundles) {
            profiles->evaluators.push_back(std::make_unique<PresetEvaluator>(vendor.presets, vendor.vendor_data.info));
            catch_failed_checks();          // an evaluator sets PrusaSlicer's own handler as it's made
            for (Printer &printer : printers_of(vendor.vendor_data, *profiles->evaluators.back())) profiles->printers.push_back(std::move(printer));
        }
        all.resize(profiles->printers.size());
        tbb::parallel_for(size_t(0), all.size(), [&](size_t index) { all[index] = listed(profiles->printers[index]); }, tbb::simple_partitioner());
    });

    json printers = json::array();
    Merged processes, filaments;
    for (size_t index = 0; index < all.size(); ++index) {
        if (all[index].printer.is_null()) continue;
        printers.push_back(std::move(all[index].printer));
        for (const auto &profile : all[index].processes) processes.add(profile, profiles->printers[index]);
        for (const auto &profile : all[index].filaments) filaments.add(profile, profiles->printers[index]);
    }
    if (printers.empty()) throw Failure(SK_ERR_IO, "no printer that PrusaSlicer has profiles for in " + folder.string());
    profiles->catalog = json({{"printers", std::move(printers)}, {"processes", std::move(processes.all)}, {"filaments", std::move(filaments.all)}}).dump();
    return profiles;
}

// The engine's own profiles never change while the app runs, so they're read once, whichever
// engine asks first.
std::shared_ptr<const Profiles> bundled_profiles(const fs::path &folder, int max_threads) {
    static std::mutex mutex;
    static std::map<fs::path, std::shared_ptr<const Profiles>> read;
    const std::lock_guard lock(mutex);
    auto &profiles = read[folder];
    if (!profiles) profiles = read_profiles(folder, max_threads);
    return profiles;
}

// ---------------------------------------------------------------- one selection

Preset::SelectedPreset selected(const Printer &printer, const std::string &process_id, const std::string &filament_id) {
    const auto evaluated = printer.evaluator->evaluate(printer.hardware);
    const auto missing = [&](const std::string &kind, const std::string &id) {
        return Failure(SK_ERR_INVALID_ARGUMENT, "no " + kind + " \"" + id + "\" for " + printer.hardware.name);
    };
    const auto *print = evaluated.empty() ? nullptr : with_id(evaluated.front().prints, *printer.vendor, process_id);
    if (print == nullptr) throw missing("process", process_id);
    const auto *filament = with_id(filaments_of(*print), *printer.vendor, filament_id);
    if (filament == nullptr) throw missing("filament", filament_id);
    // The part of a print setting that belongs to one tool. Most print settings have one that does
    // nothing. The XL's have two of their layer height, SPEED and STRUCTURAL, and name the SPEED one of
    // the starting layer height: the others take their first, which is SPEED too. A catalog has no
    // place to offer the choice.
    const auto *tool = print->tools.empty() ? nullptr
        : named(print->tools.front(), text_in(print->preset.config_box(), "default_tool_print"));
    if (tool == nullptr && !print->tools.empty() && !print->tools.front().empty()) tool = &print->tools.front().front();

    Preset::SelectedPreset selection{
        .hw_config = printer.hardware,
        .printer = evaluated.front().preset,
        .print = print->preset,
        .materials = {filament->preset},
        .material_matdb_uuids = Preset::MatDbUuids(1),
        .macro_overrides = Slic3r::Domain::MacroOverridesMapFDM{},
    };
    selection.tools.push_back(tool ? tool->preset : PresetEvaluator::tool_print_placeholder(print->preset, printer.hardware));
    auto &material = selection.hw_config.materials[Preset::MaterialIterator::from_slot_index(selection.hw_config, 0).address()];
    material.id = filament->preset.id;
    material.type = text_in(filament->preset.config_box(), "filament_type");
    Preset::override_features(material.features, filament->preset.features);
    return selection;
}

} // namespace

// ---------------------------------------------------------------- the ABI's calls

sk_status load_profiles(sk_engine *engine, const char *folder_path, const char **out_catalog_json) {
    if (engine == nullptr || out_catalog_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "load_profiles: engine or out_catalog_json is NULL");
    *out_catalog_json = nullptr;
    return guarded("load_profiles", [&] {
        const bool is_own = folder_path != nullptr && *folder_path != '\0';
        engine->profiles = is_own ? read_profiles(folder_path, engine->max_threads)
                                  : bundled_profiles(fs::path(engine->resources_dir) / "presets", engine->max_threads);
        *out_catalog_json = engine->profiles->catalog.c_str();
    });
}

sk_status resolve_profiles(sk_engine *engine, const char *selection_json, const char **out_config_json) {
    if (engine == nullptr || out_config_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: engine or out_config_json is NULL");
    *out_config_json = nullptr;
    if (!engine->profiles) return fail(SK_ERR_INVALID_ARGUMENT, "resolve_profiles: call load_profiles first");
    return guarded("resolve_profiles", [&] {
        const json selection = json::parse(selection_json ? selection_json : "");
        const auto process = selection.at("process").get<std::string>();
        const auto filaments = selection.at("filaments").get<std::vector<std::string>>();
        if (filaments.size() != 1) throw Failure(SK_ERR_UNSUPPORTED, "exactly one filament for now");
        const auto id = selection.at("printer").get<std::string>();
        const auto &printers = engine->profiles->printers;
        const auto printer = std::find_if(printers.begin(), printers.end(), [&](const Printer &each) { return each.id == id; });
        if (printer == printers.end()) throw Failure(SK_ERR_INVALID_ARGUMENT, "no printer \"" + id + "\"");

        FlatSettings settings;
        with_threads(engine->max_threads, [&] { settings = flattened(selected(*printer, process, filaments.front())); });
        for (const auto &[key, text] : flat_settings(selection.value("overrides", json::object()))) set_everywhere(settings, key, text);
        // A phone runs no scripts, whatever a profile says.
        settings["post_process"] = "";
        engine->out_json = json(settings).dump();
        *out_config_json = engine->out_json.c_str();
    });
}

} // namespace sk_prusa

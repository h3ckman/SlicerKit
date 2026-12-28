// SPDX-License-Identifier: AGPL-3.0-only
/*
 * settings.cpp: the settings schema and the check of a configuration.
 *
 * The schema has every setting of a printer with one tool as PrusaSlicer describes it: its type,
 * unit, default, limits, choices, label and tooltip. It also says which of SlicerKit's common
 * settings each one is (docs/engines.md, "Common settings").
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "selection.hpp"
#include "shim.hpp"

#include <Slic3r/Domain/Config.hpp>
#include <Slic3r/Domain/ConfigDef.hpp>

#include <cctype>
#include <map>

namespace sk_prusa {

using namespace Slic3r::Domain;

namespace {

// ---------------------------------------------------------------- SlicerKit's words

// PrusaSlicer's keys and the common setting each one is. One can span several keys: supports and
// their style, a brim's kind and its width, and a temperature for the first layer and the others.
const std::map<std::string, std::string> common_settings = {
    {"layer_height", "layer_height"},
    {"first_layer_height", "first_layer_height"},
    {"perimeters", "wall_count"},
    {"top_solid_layers", "top_layers"},
    {"bottom_solid_layers", "bottom_layers"},
    {"fill_density", "infill_density"},
    {"fill_pattern", "infill_pattern"},
    {"support_material", "supports"},
    {"support_material_style", "supports"},
    {"brim_type", "brim_width"},
    {"brim_width", "brim_width"},
    {"skirts", "skirt_loops"},
    {"seam_position", "seam_position"},
    {"temperature", "nozzle_temperature"},
    {"first_layer_temperature", "nozzle_temperature"},
    {"bed_temperature", "bed_temperature"},
    {"first_layer_bed_temperature", "bed_temperature"},
};

// PrusaSlicer's choices and the common ones they are, per key. Supports everywhere are normal and
// tree ones: the style beside it says which. Those only where a person painted them, a snug style
// and a brim on the inside have no common word.
const std::map<std::string, std::multimap<std::string, std::string>> common_choices = {
    {"support_material", {{"none", "off"}, {"everywhere", "normal"}, {"everywhere", "tree"}}},
    {"support_material_style", {{"grid", "normal"}, {"organic", "tree"}}},
    {"brim_type", {{"no_brim", "off"}, {"outer_only", "outer"}}},
    {"fill_pattern", {{"grid", "grid"}, {"line", "lines"}, {"gyroid", "gyroid"}, {"honeycomb", "honeycomb"},
                      {"cubic", "cubic"}, {"triangles", "triangles"}, {"concentric", "concentric"}}},
    {"seam_position", {{"aligned", "aligned"}, {"nearest", "nearest"}, {"random", "random"}, {"rear", "back"}}},
};

// ---------------------------------------------------------------- one setting

const char *type_name(const bool &) { return "bool"; }
const char *type_name(const int &) { return "int"; }
const char *type_name(const double &) { return "float"; }
const char *type_name(const std::optional<int> &) { return "string"; }      // a number or "nil"
const char *type_name(const Percentage &) { return "percent"; }
const char *type_name(const FloatOrPercentage &) { return "float_or_percent"; }
const char *type_name(const std::string &) { return "string"; }
const char *type_name(const EnumWrapper &) { return "enum"; }
const char *type_name(const Vec2d &) { return "point"; }
const char *type_name(const std::vector<bool> &) { return "bools"; }
const char *type_name(const std::vector<int> &) { return "ints"; }
const char *type_name(const std::vector<double> &) { return "floats"; }
const char *type_name(const std::vector<Vec2d> &) { return "points"; }
template <typename Element>
const char *type_name(const std::vector<Element> &) { return "strings"; }
const char *type_name(const EnumVectorWrapper &) { return "strings"; }

json choices(const std::string &key, const EnumWrapper &value) {
    const auto common = common_choices.find(key);
    json choices = json::array();
    for (const EnumValueDef &choice : value.def()) {
        const std::string label = choice.str_ui.empty() ? choice.str_serialized : choice.str_ui;
        json entry = {{"value", choice.str_serialized}, {"label", label}, {"common", nullptr}};
        bool is_listed = false;
        if (common != common_choices.end()) {
            const auto [begin, end] = common->second.equal_range(choice.str_serialized);
            for (auto word = begin; word != end; ++word) {
                entry["common"] = word->second;
                choices.push_back(entry);
                is_listed = true;
            }
        }
        if (!is_listed) choices.push_back(std::move(entry));
    }
    return choices;
}

json described(const ConfigItem &item, const std::string &category) {
    const ConfigItemDef &def = item.def();
    json setting = {{"key", item.name()}, {"default", text_of(item.value())}, {"enum", nullptr}};
    item.value().visit([&](const auto &value) {
        setting["type"] = type_name(value);
        if constexpr (std::is_same_v<std::decay_t<decltype(value)>, EnumWrapper>) setting["enum"] = choices(item.name(), value);
    });
    // A setting that takes a percentage too has two units, and the first one is the number's.
    setting["unit"] = def.units.empty() || def.units.front().empty() ? json(nullptr) : json(def.units.front());
    setting["min"] = def.min ? json(*def.min) : json(nullptr);
    setting["max"] = def.max ? json(*def.max) : json(nullptr);
    setting["label"] = !def.full_label.empty() ? def.full_label : !def.label.empty() ? def.label : item.name();
    setting["tooltip"] = def.tooltip.empty() ? json(nullptr) : json(def.tooltip);
    setting["category"] = category.empty() ? json(nullptr) : json(category);
    // 3.0 has no simple, advanced and expert settings any more, only ones it doesn't show.
    const auto common = common_settings.find(item.name());
    setting["common"] = common == common_settings.end() ? json(nullptr) : json(common->second);
    setting["mode"] = common != common_settings.end() ? "simple" : def.category == ConfigItemDef::Category::Hidden ? "expert" : "advanced";
    return setting;
}

std::string group_id(const std::string &box, const std::string &category) {
    std::string id = box;
    for (const char letter : category.empty() ? "Other" : category) {
        if (std::isalnum(static_cast<unsigned char>(letter))) id += char(std::tolower(static_cast<unsigned char>(letter)));
        else if (id.back() != '_') id += '_';
    }
    return id;
}

std::string schema() {
    ConfigPackFDM config(1);
    json groups = json::array();
    std::map<std::string, size_t> places;
    for (const auto &[prefix, box] : boxes(config)) {
        // A category such as "Notes" is in several boxes; the tool's settings are the print's.
        const std::string owner = prefix == "tool." ? "print" : prefix.substr(0, prefix.size() - 1);
        for (const ConfigItem &item : box.get().items.all_items()) {
            if (item.name() == "post_process") continue;    // a phone runs no scripts
            const std::string category = ConfigItemDef::translate_category(item.def().category, PrinterTechnology::FFF);
            const std::string id = group_id(owner + "_", category);
            const auto [place, is_new] = places.try_emplace(id, groups.size());
            if (is_new) groups.push_back({{"id", id}, {"label", category.empty() ? "Other" : category}, {"settings", json::array()}});
            groups[place->second]["settings"].push_back(described(item, category));
        }
    }
    return json({{"version", std::string("prusaslicer-") + SK_PRUSA_TAG}, {"groups", std::move(groups)}}).dump();
}

} // namespace

// ---------------------------------------------------------------- the ABI's calls

sk_status settings_schema_json(sk_engine *engine, const char **out_json) {
    if (engine == nullptr || out_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "settings_schema_json: engine or out_json is NULL");
    *out_json = nullptr;
    return guarded("settings_schema_json", [&] {
        engine->out_json = schema();
        *out_json = engine->out_json.c_str();
    });
}

sk_status validate_config(sk_engine *engine, const char *config_json, const char **out_issues_json) {
    if (engine == nullptr || out_issues_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "validate_config: engine or out_issues_json is NULL");
    *out_issues_json = nullptr;
    return guarded("validate_config", [&] {
        const json document = json::parse(config_json ? config_json : "");
        if (!document.is_object()) throw Failure(SK_ERR_INVALID_ARGUMENT, "the configuration must be an object");
        json issues = json::array();
        const auto check = [&](const std::string &key, const auto &work) {
            try {
                work();
            } catch (const Failure &problem) {
                if (problem.detail.code.empty()) throw;
                issues.push_back({{"key", key}, {"severity", "error"}, {"message", problem.what()}});
            }
        };
        check(profiles_key, [&] { if (!document.contains(profiles_key)) throw missing_profiles(); });
        EditableConfig config;
        for (const auto &[key, value] : document.items()) {
            check(key, [&] {
                const FlatSettings one = flat_settings({{key, value}});
                if (key == profiles_key) selection_from(one);
                else config.set(key, one.at(key));
            });
        }
        try {
            check_together(config.config());
        } catch (const Failure &problem) {
            issues.push_back({{"key", problem.detail.setting}, {"severity", "error"}, {"message", problem.what()}});
        }
        engine->out_json = json({{"issues", std::move(issues)}}).dump();
        *out_issues_json = engine->out_json.c_str();
    });
}

} // namespace sk_prusa

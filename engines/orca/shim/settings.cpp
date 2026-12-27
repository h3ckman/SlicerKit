// SPDX-License-Identifier: AGPL-3.0-only
/*
 * settings.cpp: the settings schema and configuration checks for the OrcaSlicer ABI shim.
 *
 * settings_schema_json describes every option in libslic3r's PrintConfigDef: its type,
 * unit, default, limits, choices, label, tooltip, category, and mode, so the labels and
 * limits are Orca's own. It also says which SlicerKit common setting each Orca key means
 * (docs/engines.md › Common settings); that mapping is engine-specific, so it lives here.
 *
 * validate_config reads a flat configuration the way job_create does and reports what
 * job_create would reject, as issues rather than a failure.
 *
 * Written for SlicerKit. Part of SlicerKitOrca (AGPL-3.0-only).
 */
#include "shim.hpp"

#include <libslic3r/Config.hpp>
#include <libslic3r/PrintConfig.hpp>

#include <cctype>
#include <cfloat>
#include <map>
#include <new>
#include <string>
#include <vector>

using namespace Slic3r;

namespace sk_orca {

namespace {

// Orca keys → SlicerKit common settings. A common setting may span several keys: the
// support switch and its style, a brim's kind and its width, and a temperature for every bed
// plate and the first layer.
const std::map<std::string, std::string> &common_settings() {
    static const std::map<std::string, std::string> map = {
        {"layer_height", "layer_height"},
        {"initial_layer_print_height", "first_layer_height"},
        {"wall_loops", "wall_count"},
        {"top_shell_layers", "top_layers"},
        {"bottom_shell_layers", "bottom_layers"},
        {"sparse_infill_density", "infill_density"},
        {"sparse_infill_pattern", "infill_pattern"},
        {"enable_support", "supports"},
        {"support_type", "supports"},
        {"brim_type", "brim_width"},
        {"brim_width", "brim_width"},
        {"skirt_loops", "skirt_loops"},
        {"seam_position", "seam_position"},
        {"nozzle_temperature", "nozzle_temperature"},
        {"nozzle_temperature_initial_layer", "nozzle_temperature"},
        {"hot_plate_temp", "bed_temperature"},
        {"hot_plate_temp_initial_layer", "bed_temperature"},
        {"textured_plate_temp", "bed_temperature"},
        {"textured_plate_temp_initial_layer", "bed_temperature"},
        {"cool_plate_temp", "bed_temperature"},
        {"cool_plate_temp_initial_layer", "bed_temperature"},
        {"eng_plate_temp", "bed_temperature"},
        {"eng_plate_temp_initial_layer", "bed_temperature"},
    };
    return map;
}

// Orca choices → SlicerKit common choices, per key. A brim's other kinds have none: Orca works
// out an automatic brim's width itself, and the rest aren't just around the outside.
const char *common_choice(const std::string &key, const std::string &value) {
    static const std::map<std::string, std::map<std::string, const char *>> map = {
        {"support_type", {{"normal(auto)", "normal"}, {"tree(auto)", "tree"}}},
        {"brim_type", {{"no_brim", "off"}, {"outer_only", "outer"}}},
        {"sparse_infill_pattern", {{"grid", "grid"}, {"line", "lines"}, {"gyroid", "gyroid"},
                                   {"honeycomb", "honeycomb"}, {"cubic", "cubic"}, {"triangles", "triangles"},
                                   {"concentric", "concentric"}}},
        {"seam_position", {{"aligned", "aligned"}, {"nearest", "nearest"}, {"random", "random"}, {"back", "back"}}},
    };
    auto key_entry = map.find(key);
    if (key_entry == map.end()) return nullptr;
    auto value_entry = key_entry->second.find(value);
    return value_entry == key_entry->second.end() ? nullptr : value_entry->second;
}

const char *type_name(ConfigOptionType type) {
    switch (type) {
    case coFloat: return "float";
    case coFloats: return "floats";
    case coInt: return "int";
    case coInts: return "ints";
    case coString: return "string";
    case coStrings: return "strings";
    case coPercent: return "percent";
    case coPercents: return "floats";
    case coFloatOrPercent: return "float_or_percent";
    case coPoint: return "point";
    case coPoints: return "points";
    case coBool: return "bool";
    case coBools: return "bools";
    case coEnum: return "enum";
    default: return "strings";
    }
}

const char *mode_name(ConfigOptionMode mode) {
    switch (mode) {
    case comSimple: return "simple";
    case comAdvanced: return "advanced";
    default: return "expert";
    }
}

std::string group_id(const std::string &category) {
    std::string id;
    for (char c : category) {
        if (std::isalnum(static_cast<unsigned char>(c))) id += char(std::tolower(static_cast<unsigned char>(c)));
        else if (!id.empty() && id.back() != '_') id += '_';
    }
    while (!id.empty() && id.back() == '_') id.pop_back();
    return id.empty() ? "other" : id;
}

json setting_json(const std::string &key, const ConfigOptionDef &def) {
    json setting = {{"key", key}, {"type", type_name(def.type)}};
    setting["unit"] = def.sidetext.empty() ? json(nullptr) : json(def.sidetext);
    setting["default"] = def.default_value ? json(def.default_value->serialize()) : json(nullptr);
    const bool numeric = def.type == coFloat || def.type == coInt || def.type == coPercent ||
                         def.type == coFloatOrPercent || def.type == coFloats || def.type == coInts;
    setting["min"] = numeric && def.min > -FLT_MAX ? json(double(def.min)) : json(nullptr);
    setting["max"] = numeric && def.max < FLT_MAX ? json(double(def.max)) : json(nullptr);
    if (def.type == coEnum && !def.enum_values.empty()) {
        json choices = json::array();
        for (size_t i = 0; i < def.enum_values.size(); ++i) {
            const std::string &value = def.enum_values[i];
            const std::string label = i < def.enum_labels.size() && !def.enum_labels[i].empty() ? def.enum_labels[i] : value;
            const char *common = common_choice(key, value);
            choices.push_back({{"value", value}, {"label", label}, {"common", common ? json(common) : json(nullptr)}});
        }
        setting["enum"] = choices;
    } else {
        setting["enum"] = nullptr;
    }
    const std::string &label = !def.full_label.empty() ? def.full_label : !def.label.empty() ? def.label : key;
    setting["label"] = label;
    setting["tooltip"] = def.tooltip.empty() ? json(nullptr) : json(def.tooltip);
    setting["category"] = def.category.empty() ? json(nullptr) : json(def.category);
    setting["mode"] = mode_name(def.mode);
    auto common = common_settings().find(key);
    setting["common"] = common == common_settings().end() ? json(nullptr) : json(common->second);
    return setting;
}

} // namespace

sk_status settings_schema_json(sk_engine *engine, const char **out_json) {
    if (engine == nullptr || out_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "settings_schema_json: engine or out_json is NULL");
    *out_json = nullptr;
    try {
        // Groups follow Orca's categories, in the order they first appear in its registry.
        std::vector<std::string> order;
        std::map<std::string, json> groups;
        std::map<std::string, std::string> labels;
        for (const auto &[key, def] : print_config_def.options) {
            if (def.type == coNone) continue;
            const std::string label = def.category.empty() ? "Other" : def.category;
            const std::string id = group_id(label);
            if (!groups.count(id)) {
                order.push_back(id);
                groups[id] = json::array();
                labels[id] = label;
            }
            groups[id].push_back(setting_json(key, def));
        }
        json document = {{"version", std::string("orcaslicer-") + SK_ORCA_TAG}, {"groups", json::array()}};
        for (const std::string &id : order)
            document["groups"].push_back({{"id", id}, {"label", labels[id]}, {"settings", groups[id]}});
        engine->out_json = document.dump(-1, ' ', false, json::error_handler_t::replace);
        *out_json = engine->out_json.c_str();
        clear_error();
        return SK_OK;
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "settings_schema_json: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("settings_schema_json: ") + error.what());
    } catch (...) {
        return fail(SK_ERR_INTERNAL, "settings_schema_json: unknown error");
    }
}

sk_status validate_config(sk_engine *engine, const char *config_json, const char **out_issues_json) {
    if (engine == nullptr || out_issues_json == nullptr)
        return fail(SK_ERR_INVALID_ARGUMENT, "validate_config: engine or out_issues_json is NULL");
    *out_issues_json = nullptr;
    try {
        json document = json::parse(config_json ? config_json : "");
        if (!document.is_object())
            return fail(SK_ERR_INVALID_ARGUMENT, "validate_config: the configuration must be an object");
        json issues = json::array();
        DynamicPrintConfig config;
        reset_to_defaults(config);
        ConfigSubstitutionContext substitutions(ForwardCompatibilitySubstitutionRule::EnableSilent);
        for (const auto &[key, value] : document.items()) {
            if (!value.is_string()) {
                issues.push_back({{"key", key}, {"severity", "error"}, {"message", "The value must be a string."}});
            } else if (config.def()->get(key) == nullptr) {
                issues.push_back({{"key", key}, {"severity", "error"}, {"message", "OrcaSlicer has no setting with this name."}});
            } else {
                try {
                    config.set_deserialize(key, value.get<std::string>(), substitutions);
                } catch (const std::exception &error) {
                    issues.push_back({{"key", key}, {"severity", "error"}, {"message", error.what()}});
                }
            }
        }
        engine->out_json = json({{"issues", issues}}).dump(-1, ' ', false, json::error_handler_t::replace);
        *out_issues_json = engine->out_json.c_str();
        clear_error();
        return SK_OK;
    } catch (const json::exception &error) {
        return fail(SK_ERR_INVALID_ARGUMENT, std::string("validate_config: ") + error.what());
    } catch (const std::bad_alloc &) {
        return fail(SK_ERR_OUT_OF_MEMORY, "validate_config: out of memory");
    } catch (const std::exception &error) {
        return fail(SK_ERR_INTERNAL, std::string("validate_config: ") + error.what());
    } catch (...) {
        return fail(SK_ERR_INTERNAL, "validate_config: unknown error");
    }
}

} // namespace sk_orca

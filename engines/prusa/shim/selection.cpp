// SPDX-License-Identifier: AGPL-3.0-only
/*
 * selection.cpp: see selection.hpp.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "selection.hpp"

#include <Slic3r/Biz/Config/ConfigLoad.hpp>
#include <Slic3r/Biz/Config/SelectedPresetJson.hpp>
#include <Slic3r/Domain/Config.hpp>

#include <fast_float.h>

#include <algorithm>
#include <array>
#include <charconv>
#include <cmath>
#include <optional>
#include <string_view>

namespace sk_prusa {

using namespace Slic3r::Domain;

namespace {

// ---------------------------------------------------------------- one value

[[noreturn]] void takes(const std::string &what) {
    throw std::invalid_argument("it takes " + what);
}

std::string write(bool value) { return value ? "1" : "0"; }
std::string write(int value) { return std::to_string(value); }
// The shortest text that reads back as the same number.
std::string write(double value) {
    std::string text = json(value).dump();
    if (text.ends_with(".0")) text.resize(text.size() - 2);
    return text;
}
std::string write(const std::optional<int> &value) { return value ? write(*value) : "nil"; }
std::string write(const Vec2d &value) { return write(value.x()) + "x" + write(value.y()); }
std::string write(const Percentage &value) { return write(value.value) + "%"; }
std::string write(const FloatOrPercentage &value) {
    return value.is_percentage() ? write(value.percentage()) : write(value.float_value());
}
std::string write(const EnumWrapper &value) { return std::string(value.get_string()); }

template <typename Element>
std::string write(const std::vector<Element> &values) {
    std::string text;
    for (const Element value : values) {    // a copy: a list of bools has no bools to refer to
        if (!text.empty()) text += ",";
        text += write(value);
    }
    return text;
}
std::string write(const std::string &value) { return value; }
// A text can hold a comma. An empty list is an empty text, like every other empty list.
std::string write(const std::vector<std::string> &values) { return values.empty() ? "" : json(values).dump(); }
std::string write(const EnumVectorWrapper &value) {
    std::string text;
    for (const std::string_view name : value.get_strings()) {
        if (!text.empty()) text += ",";
        text += name;
    }
    return text;
}

template <typename Number>
Number number(std::string_view text, const char *what) {
    Number value{};
    const auto end = text.data() + text.size();
    const auto result = [&] {
        if constexpr (std::is_same_v<Number, int>) return std::from_chars(text.data(), end, value);
        else return fast_float::from_chars(text.data(), end, value);
    }();
    if (result.ec != std::errc() || result.ptr != end || !std::isfinite(double(value))) takes(what);
    return value;
}

void read(std::string_view text, bool &value) {
    if (text != "1" && text != "0") takes("1 for on or 0 for off");
    value = text == "1";
}
void read(std::string_view text, int &value) { value = number<int>(text, "a whole number"); }
void read(std::string_view text, double &value) { value = number<double>(text, "a number"); }
void read(std::string_view text, std::optional<int> &value) {
    if (text == "nil") value = std::nullopt;
    else value = number<int>(text, "a whole number, or nil for none");
}
void read(std::string_view text, Vec2d &value) {
    const char *what = "two numbers with an x between them, such as 200x210";
    const size_t middle = text.find('x');
    if (middle == std::string_view::npos) takes(what);
    value = Vec2d(number<double>(text.substr(0, middle), what), number<double>(text.substr(middle + 1), what));
}
void read(std::string_view text, Percentage &value) {
    if (text.ends_with('%')) text.remove_suffix(1);
    value.value = number<double>(text, "a percentage, such as 15%");
}
void read(std::string_view text, FloatOrPercentage &value) {
    const bool is_percentage = text.ends_with('%');
    if (is_percentage) text.remove_suffix(1);
    const double read = number<double>(text, "a number or a percentage, such as 0.4 or 90%");
    value = is_percentage ? FloatOrPercentage(Percentage{read}) : FloatOrPercentage(read);
}
void read(std::string_view text, std::string &value) { value = text; }

std::string names(const EnumValueDefs &choices) {
    std::string text;
    for (const EnumValueDef &choice : choices) text += (text.empty() ? "one of " : ", ") + choice.str_serialized;
    return text;
}
void check_choice(std::string_view text, const EnumValueDefs &choices) {
    for (const EnumValueDef &choice : choices)
        if (choice.str_serialized == text) return;
    takes(names(choices));
}
void read(std::string_view text, EnumWrapper &value) {
    check_choice(text, value.def());
    value.set_string(std::string(text));
}

std::vector<std::string_view> split(std::string_view text) {
    std::vector<std::string_view> parts;
    if (text.empty()) return parts;
    for (;;) {
        const size_t comma = text.find(',');
        parts.push_back(text.substr(0, comma));
        if (comma == std::string_view::npos) return parts;
        text.remove_prefix(comma + 1);
    }
}
template <typename Element>
void read(std::string_view text, std::vector<Element> &values) {
    std::vector<Element> all;
    for (const std::string_view part : split(text)) {
        Element element{};
        read(part, element);
        all.push_back(element);
    }
    values = std::move(all);
}
void read(std::string_view text, std::vector<std::string> &values) {
    if (text.empty()) return values.clear();
    const json list = json::parse(text, nullptr, false);
    const auto is_text = [](const json &each) { return each.is_string(); };
    if (!list.is_array() || !std::all_of(list.begin(), list.end(), is_text)) takes("a JSON list of texts, such as [\"one\", \"two\"]");
    values = list.get<std::vector<std::string>>();
}
void read(std::string_view text, EnumVectorWrapper &value) {
    std::vector<std::string> all;
    for (const std::string_view part : split(text)) {
        check_choice(part, value.def());
        all.emplace_back(part);
    }
    value.set_strings(all);
}

// ---------------------------------------------------------------- errors

Failure unknown_setting(const std::string &key) {
    return Failure(SK_ERR_INVALID_CONFIG,
                   ErrorDetail{.code = "unknown_setting", .message = "PrusaSlicer has no setting \"" + key + "\".", .setting = key});
}

void set(ConfigItem &item, const std::string &key, const std::string &text) {
    try {
        set_text(item, text);
    } catch (const std::invalid_argument &error) {
        throw Failure(SK_ERR_INVALID_CONFIG,
                      ErrorDetail{.code = "invalid_setting",
                                  .message = "\"" + text + "\" doesn't work for the setting \"" + key + "\": " + error.what() + ".",
                                  .setting = key});
    }
}

} // namespace

// ---------------------------------------------------------------- the list

std::string text_of(const ConfigValue &value) {
    return value.visit([](const auto &held) { return write(held); });
}

void set_text(ConfigItem &item, const std::string &text) {
    ConfigValue value = item.value();
    value.visit([&](auto &held) { read(text, held); });
    if (const auto outside = Slic3r::Biz::Config::find_value_range_error(item.def(), value)) throw std::invalid_argument(*outside);
    item.set(value);
}

Boxes boxes(ConfigPackFDM &config) {
    if (config.tool.size() != 1 || config.filament.size() != 1)
        throw Failure(SK_ERR_UNSUPPORTED, "a printer with several tools or filaments isn't supported");
    return {{"printer.", config.printer}, {"print.", config.print}, {"tool.", config.tool.front()}, {"filament.", config.filament.front()}};
}

FlatSettings flat_settings(const json &document) {
    FlatSettings settings;
    for (const auto &[key, value] : document.items()) {
        if (!value.is_string())
            throw Failure(SK_ERR_INVALID_CONFIG, ErrorDetail{.code = "invalid_setting", .message = "The setting \"" + key + "\" isn't a text.", .setting = key});
        settings[key] = value.get<std::string>();
    }
    return settings;
}

ConfigValue value_in_slice(const ConfigPackFDM &config, const std::string &key) {
    // The core goes through its boxes the other way around, and the last one wins.
    const std::array<const ConfigBox *, 3> exceptions = {&config.filament.at(0), &config.printer, &config.tool.at(0)};
    for (const ConfigBox *box : exceptions)
        if (box->overrides.find(key) != nullptr)
            if (const auto item = box->overrides.get(key)) return item->value();
    return config.print.items.opt(key).value();
}

double nozzle_diameter(const Preset::HwPrinterConfig &hardware) {
    const auto &features = hardware.tools.at(0).features;
    const auto found = features.find("nozzle_diameter");
    if (found != features.end())
        if (const auto *number = std::get_if<double>(&found->second)) return *number;
    throw Failure(SK_ERR_INVALID_CONFIG, "the nozzle of " + hardware.name + " has no diameter");
}

FlatSettings flattened(const Preset::SelectedPreset &selection) {
    FlatSettings settings;
    auto config = std::get<ConfigPackFDM>(selection.config());
    for (const auto &[prefix, box] : boxes(config)) {
        for (const ConfigItem &item : box.get().items.all_items()) settings[item.name()] = text_of(item.value());
        for (const ConfigItem &item : box.get().overrides.overridden_items()) settings[prefix + item.name()] = text_of(item.value());
    }
    nlohmann::ordered_json profiles;
    Preset::to_json(profiles, selection.metadata());
    settings[profiles_key] = nlohmann::ordered_json{{"version", 1}, {"selection", std::move(profiles)}}.dump();
    return settings;
}

EditableConfig::EditableConfig() {
    for (const auto &[prefix, box] : boxes(pack)) {
        for (ConfigItem &item : box.get().items.all_items()) items[item.name()] = &item;
        for (ConfigItem &item : box.get().overrides.all_items()) exceptions[prefix + item.name()] = {&box.get().overrides, &item};
    }
}

void EditableConfig::set(const std::string &key, const std::string &text) {
    if (const auto item = items.find(key); item != items.end()) {
        sk_prusa::set(*item->second, key, text);
    } else if (const auto exception = exceptions.find(key); exception != exceptions.end()) {
        const auto &[overrides, item] = exception->second;
        sk_prusa::set(*item, key, text);
        overrides->enable(item->name());
    } else {
        throw unknown_setting(key);
    }
}

Failure missing_profiles() {
    return Failure(SK_ERR_INVALID_CONFIG, ErrorDetail{.code = "missing_setting",
                   .message = "The configuration doesn't say which printer it's for (\"" + profiles_key + "\"). Start from one that the engine made from its profiles.",
                   .setting = profiles_key});
}

void check_together(const ConfigPackFDM &config) {
    const auto &print = config.print.items;
    const double distance = print.opt("fuzzy_skin_point_dist").get<double>();
    // PrusaSlicer walks along the wall in steps of this distance, and with none it never arrives.
    if (text_of(print.opt("fuzzy_skin").value()) != "none" && distance < 0.01)
        throw Failure(SK_ERR_INVALID_CONFIG, ErrorDetail{.code = "invalid_setting",
                      .message = "Fuzzy skin needs a point distance (\"fuzzy_skin_point_dist\") of at least 0.01 mm, not " + write(distance) + ".",
                      .setting = "fuzzy_skin_point_dist"});
}

Preset::SelectedPreset selection_from(const FlatSettings &settings) {
    const auto written = settings.find(profiles_key);
    if (written == settings.end()) throw missing_profiles();
    const auto profiles = nlohmann::ordered_json::parse(written->second, nullptr, false);
    const auto unreadable = [&](const std::string &why) {
        return Failure(SK_ERR_INVALID_CONFIG, ErrorDetail{.code = "invalid_setting",
                       .message = "The setting \"" + profiles_key + "\" isn't one that this engine wrote: " + why, .setting = profiles_key});
    };
    if (!profiles.is_object() || !profiles.contains("selection")) throw unreadable("it isn't the JSON it should be.");
    if (profiles.value("version", 0) != 1) throw unreadable("its version isn't 1.");
    Preset::SelectedPresetMetadata metadata;
    try {
        auto read = Slic3r::Biz::Config::load_preset_metadata(profiles["selection"]);
        if (!read) throw unreadable(read.error());
        metadata = std::move(*read);
    } catch (const nlohmann::json::exception &error) {
        throw unreadable(error.what());
    }
    if (metadata.hw_config.technology != PrinterTechnology::FFF || metadata.tools.size() != 1 || metadata.materials.size() != 1
        || metadata.hw_config.tools.size() != 1)
        throw unreadable("it isn't for a filament printer with one tool.");

    EditableConfig config;
    for (const auto &[key, text] : settings)
        if (key != profiles_key) config.set(key, text);
    check_together(config.config());
    return Preset::SelectedPreset::make(metadata, config.config());
}

void set_everywhere(FlatSettings &settings, const std::string &key, const std::string &text) {
    ConfigPackFDM config(1);
    for (const auto &[prefix, box] : boxes(config)) {
        ConfigItem *item = box.get().items.find(key);
        if (item == nullptr) continue;
        set(*item, key, text);
        settings[key] = text_of(item->value());
        for (const char *exception : {"tool.", "filament."})
            if (const auto found = settings.find(exception + key); found != settings.end()) found->second = settings[key];
        return;
    }
    throw unknown_setting(key);
}

} // namespace sk_prusa

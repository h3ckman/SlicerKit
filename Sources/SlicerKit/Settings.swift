// SPDX-License-Identifier: MPL-2.0
import Foundation

/// An engine-native setting name, such as OrcaSlicer's `"sparse_infill_density"`.
///
/// Engines name their settings differently; ``SettingsSchema`` lists an engine's keys. For
/// the everyday settings every engine has, use a ``CommonSetting`` instead, so the intent
/// survives a switch of engine.
public struct SettingKey: RawRepresentable, Hashable, Sendable, Codable, ExpressibleByStringLiteral,
                          CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// A setting that means the same thing in every engine, such as the infill density.
///
/// Each engine's ``SettingsSchema`` says which of its own keys a common setting maps to,
/// so a configuration written with common settings slices the same way whichever engine
/// runs it (docs/engines.md › Common settings).
///
/// ```swift
/// configuration.common[.layerHeight] = .millimeters(0.2)
/// configuration.common[.infillDensity] = .percent(15)
/// configuration.common[.supports] = .choice("tree")
/// ```
///
/// Choice values are SlicerKit's own words, which each engine's schema maps to its values:
/// - ``supports``: `"off"`, `"normal"`, `"tree"`
/// - ``infillPattern``: `"grid"`, `"lines"`, `"gyroid"`, `"honeycomb"`, `"cubic"`, `"triangles"`, `"concentric"`
/// - ``seamPosition``: `"aligned"`, `"nearest"`, `"random"`, `"back"`
///
/// ``brimWidth`` is a width, not a choice. An engine with several kinds of brims marks two of
/// them `"off"` and `"outer"`, and the width picks between those.
public struct CommonSetting: RawRepresentable, Hashable, Sendable, Codable, CaseIterable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    /// Layer height in millimeters.
    public static let layerHeight = CommonSetting(rawValue: "layer_height")
    /// First layer height in millimeters.
    public static let firstLayerHeight = CommonSetting(rawValue: "first_layer_height")
    /// The number of perimeters.
    public static let wallCount = CommonSetting(rawValue: "wall_count")
    /// Solid layers on top.
    public static let topLayers = CommonSetting(rawValue: "top_layers")
    /// Solid layers at the bottom.
    public static let bottomLayers = CommonSetting(rawValue: "bottom_layers")
    /// Sparse infill density, as a percentage.
    public static let infillDensity = CommonSetting(rawValue: "infill_density")
    /// Sparse infill pattern, a choice.
    public static let infillPattern = CommonSetting(rawValue: "infill_pattern")
    /// Supports: `"off"`, `"normal"`, or `"tree"`.
    public static let supports = CommonSetting(rawValue: "supports")
    /// The width of a brim around the outside of the print, in millimeters; 0 for none.
    ///
    /// Setting it decides the kind of brim too, whatever the profile says. It reads as missing
    /// (``SlicingEngine/commonSettings(for:)``) when the profile's brim is of another kind,
    /// such as one whose width the slicer works out itself.
    public static let brimWidth = CommonSetting(rawValue: "brim_width")
    /// Skirt loops; 0 for none.
    public static let skirtLoops = CommonSetting(rawValue: "skirt_loops")
    /// Where seams go, a choice.
    public static let seamPosition = CommonSetting(rawValue: "seam_position")
    /// Nozzle temperature in °C.
    public static let nozzleTemperature = CommonSetting(rawValue: "nozzle_temperature")
    /// Bed temperature in °C.
    public static let bedTemperature = CommonSetting(rawValue: "bed_temperature")

    /// Every common setting SlicerKit defines.
    public static let allCases: [CommonSetting] = [
        .layerHeight, .firstLayerHeight, .wallCount, .topLayers, .bottomLayers, .infillDensity, .infillPattern,
        .supports, .brimWidth, .skirtLoops, .seamPosition, .nozzleTemperature, .bedTemperature,
    ]

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// The value of a ``CommonSetting``, in SlicerKit's units.
public enum SettingValue: Sendable, Hashable {
    /// A plain number: millimeters, °C, or a count, as the setting says.
    case number(Double)
    /// A percentage, 0 to 100.
    case percent(Double)
    /// On or off.
    case toggle(Bool)
    /// One of the setting's choices, in SlicerKit's words (``CommonSetting`` lists them).
    case choice(String)

    /// A length in millimeters.
    public static func millimeters(_ value: Double) -> SettingValue { .number(value) }
    /// A temperature in °C.
    public static func celsius(_ value: Double) -> SettingValue { .number(value) }
    /// A count, such as walls or layers.
    public static func count(_ value: Int) -> SettingValue { .number(Double(value)) }
}

/// An engine's settings: every key with its type, limits, labels, and the common setting it
/// maps to. Generated by the engine from its own option registry, so the labels and limits
/// are the engine's.
///
/// Get it from ``SlicingEngine/settingsSchema``; build settings screens from its groups.
public struct SettingsSchema: Sendable, Hashable, Codable {
    /// Changes whenever the engine's settings change.
    public var version: String
    public var groups: [Group]

    public init(version: String, groups: [Group]) {
        self.version = version
        self.groups = groups
    }

    /// Every setting, group by group.
    public var settings: [Setting] { groups.flatMap(\.settings) }

    /// The setting with this key, if the engine has one.
    public subscript(key: SettingKey) -> Setting? {
        for group in groups {
            if let setting = group.settings.first(where: { $0.key == key }) { return setting }
        }
        return nil
    }

    /// The engine's settings that a common setting maps to: usually one. Some engines split one
    /// idea over two keys, such as a switch and a style. A brim has its kind and its width, in
    /// any order: to read a label or limits, choose by ``Setting/kind``, not the first.
    public func settings(for common: CommonSetting) -> [Setting] {
        settings.filter { $0.common == common }
    }

    /// Settings shown together.
    public struct Group: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var label: String
        public var settings: [Setting]

        public init(id: String, label: String, settings: [Setting]) {
            self.id = id
            self.label = label
            self.settings = settings
        }
    }

    /// One engine-native setting.
    public struct Setting: Sendable, Hashable, Codable, Identifiable {
        public var key: SettingKey
        public var kind: Kind
        /// Display unit, such as `"mm"` or `"%"`.
        public var unit: String?
        /// The default in the engine's own string form.
        public var defaultValue: String?
        public var minimum: Double?
        public var maximum: Double?
        /// The choices of an ``Kind/enumeration`` setting, each of the engine's values once.
        public var options: [Option]
        public var label: String
        public var tooltip: String?
        /// The engine's own category, if it has one.
        public var category: String?
        public var mode: Mode
        /// The common setting this key maps to, if any.
        public var common: CommonSetting?

        public var id: SettingKey { key }

        public init(key: SettingKey, kind: Kind, unit: String? = nil, defaultValue: String? = nil,
                    minimum: Double? = nil, maximum: Double? = nil, options: [Option] = [], label: String,
                    tooltip: String? = nil, category: String? = nil, mode: Mode = .simple,
                    common: CommonSetting? = nil) {
            self.key = key
            self.kind = kind
            self.unit = unit
            self.defaultValue = defaultValue
            self.minimum = minimum
            self.maximum = maximum
            self.options = options
            self.label = label
            self.tooltip = tooltip
            self.category = category
            self.mode = mode
            self.common = common
        }

        /// What kind of value a setting takes.
        public struct Kind: RawRepresentable, Hashable, Sendable, Codable {
            public var rawValue: String
            public init(rawValue: String) { self.rawValue = rawValue }

            public static let bool = Kind(rawValue: "bool")
            public static let int = Kind(rawValue: "int")
            public static let float = Kind(rawValue: "float")
            public static let percent = Kind(rawValue: "percent")
            /// A length, or a percentage of another setting (`"0.4"` or `"90%"`).
            public static let floatOrPercent = Kind(rawValue: "float_or_percent")
            public static let string = Kind(rawValue: "string")
            /// One of ``Setting/options``.
            public static let enumeration = Kind(rawValue: "enum")
            public static let point = Kind(rawValue: "point")
            public static let points = Kind(rawValue: "points")
            public static let bools = Kind(rawValue: "bools")
            public static let ints = Kind(rawValue: "ints")
            public static let floats = Kind(rawValue: "floats")
            public static let strings = Kind(rawValue: "strings")

            public init(from decoder: any Decoder) throws {
                rawValue = try decoder.singleValueContainer().decode(String.self)
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// One choice of an enumeration.
        public struct Option: Sendable, Hashable, Codable {
            /// The engine's value.
            public var value: String
            public var label: String
            /// The common choice it means, such as `"tree"` for supports.
            public var common: String?
            /// What else it means, when another key decides between them: an engine lists such a
            /// value once per meaning.
            package var otherCommons: [String] = []

            /// Every common choice it means.
            package var commons: [String] { (common.map { [$0] } ?? []) + otherCommons }

            enum CodingKeys: String, CodingKey {
                case value, label, common
            }

            public init(value: String, label: String, common: String? = nil) {
                self.value = value
                self.label = label
                self.common = common
            }

            /// The choices for the ones an engine lists, with each value once.
            static func joined(_ listed: [Option]) -> [Option] {
                var options: [Option] = []
                for option in listed {
                    if let index = options.firstIndex(where: { $0.value == option.value }) {
                        guard let common = option.common else { continue }
                        if options[index].common == nil {
                            options[index].common = common
                        } else {
                            options[index].otherCommons.append(common)
                        }
                    } else {
                        options.append(option)
                    }
                }
                return options
            }

            /// `joined` turned around: the option once per meaning, as the engine lists it.
            var listed: [Option] {
                [self] + otherCommons.map { Option(value: value, label: label, common: $0) }
            }
        }

        /// How deep in an app's settings the setting belongs.
        public enum Mode: String, Sendable, Hashable, Codable {
            case simple, advanced, expert
        }

        enum CodingKeys: String, CodingKey {
            case key, kind = "type", unit, defaultValue = "default", minimum = "min", maximum = "max"
            case options = "enum", label, tooltip, category, mode, common
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            key = try container.decode(SettingKey.self, forKey: .key)
            kind = try container.decode(Kind.self, forKey: .kind)
            unit = try container.decodeIfPresent(String.self, forKey: .unit)
            defaultValue = try container.decodeIfPresent(LooseString.self, forKey: .defaultValue)?.value
            minimum = try container.decodeIfPresent(Double.self, forKey: .minimum)
            maximum = try container.decodeIfPresent(Double.self, forKey: .maximum)
            options = Option.joined(try container.decodeIfPresent([Option].self, forKey: .options) ?? [])
            label = try container.decode(String.self, forKey: .label)
            tooltip = try container.decodeIfPresent(String.self, forKey: .tooltip)
            category = try container.decodeIfPresent(String.self, forKey: .category)
            mode = try container.decode(Mode.self, forKey: .mode)
            common = try container.decodeIfPresent(CommonSetting.self, forKey: .common)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(key, forKey: .key)
            try container.encode(kind, forKey: .kind)
            try container.encode(unit, forKey: .unit)
            try container.encode(defaultValue, forKey: .defaultValue)
            try container.encode(minimum, forKey: .minimum)
            try container.encode(maximum, forKey: .maximum)
            try container.encode(kind == .enumeration ? options.flatMap(\.listed) : nil, forKey: .options)
            try container.encode(label, forKey: .label)
            try container.encode(tooltip, forKey: .tooltip)
            try container.encode(category, forKey: .category)
            try container.encode(mode, forKey: .mode)
            try container.encode(common, forKey: .common)
        }
    }
}

/// A JSON scalar read as text: engines write defaults as strings, numbers, or booleans.
private struct LooseString: Decodable {
    var value: String?

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = nil
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let bool = try? container.decode(Bool.self) {
            value = bool ? "1" : "0"
        } else if let number = try? container.decode(Double.self) {
            value = SettingsSchema.Setting.format(number)
        } else {
            value = nil
        }
    }
}

// MARK: - Checking and converting values

extension SettingsSchema.Setting {
    /// A number as engines write it: no trailing `.0`.
    static func format(_ number: Double) -> String {
        if number == number.rounded(), abs(number) < 1e15 {
            return String(Int64(number))
        }
        return String(number)
    }

    /// Checks an engine-native value against the setting's kind and limits.
    package func check(_ value: String) throws(SlicingSession.Error) {
        func number(_ text: Substring) throws(SlicingSession.Error) -> Double {
            guard let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite else {
                throw .invalidSetting(key, reason: Localized.string("reason.notANumber", default: "“%@” isn’t a number.", value))
            }
            return number
        }
        func inRange(_ number: Double) throws(SlicingSession.Error) {
            if let minimum, number < minimum {
                throw .invalidSetting(key, reason: Localized.string(
                    "reason.belowMinimum", default: "%@ is below the minimum, %@.", Self.format(number), Self.format(minimum)))
            }
            if let maximum, number > maximum {
                throw .invalidSetting(key, reason: Localized.string(
                    "reason.aboveMaximum", default: "%@ is above the maximum, %@.", Self.format(number), Self.format(maximum)))
            }
        }
        switch kind {
        case .int:
            let parsed = try number(Substring(value))
            guard parsed == parsed.rounded() else {
                throw .invalidSetting(key, reason: Localized.string("reason.notWhole", default: "“%@” isn’t a whole number.", value))
            }
            try inRange(parsed)
        case .float:
            try inRange(try number(Substring(value)))
        case .percent, .floatOrPercent:
            let isPercent = value.hasSuffix("%")
            let parsed = try number(isPercent ? value.dropLast() : Substring(value))
            if kind == .percent || isPercent { try inRange(parsed) }
        case .bool:
            guard ["0", "1", "true", "false"].contains(value) else {
                throw .invalidSetting(key, reason: Localized.string("reason.notOnOff", default: "“%@” isn’t on or off.", value))
            }
        case .enumeration:
            guard options.isEmpty || options.contains(where: { $0.value == value }) else {
                throw .invalidSetting(key, reason: Localized.string("reason.notAChoice", default: "“%@” isn’t one of the choices.", value))
            }
        default:
            break
        }
    }

    /// The engine-native value for a common setting's value, or `nil` when this key doesn't
    /// take part (an enumeration with no matching choice, when another key handles it).
    package func engineValue(for value: SettingValue) throws(SlicingSession.Error) -> String? {
        let mismatch = SlicingSession.Error.invalidSetting(
            key, reason: Localized.string("reason.wrongKind", default: "The value doesn’t fit a setting of this kind (%@).", kind.rawValue))
        switch (kind, value) {
        case (.int, .number(let number)), (.float, .number(let number)), (.floatOrPercent, .number(let number)),
             (.ints, .number(let number)), (.floats, .number(let number)):
            // A vector setting (one value per extruder) takes a single value for every extruder.
            return Self.format(number)
        case (.percent, .percent(let number)), (.floatOrPercent, .percent(let number)):
            return Self.format(number) + "%"
        case (.bool, .toggle(let on)):
            return on ? "1" : "0"
        case (.bool, .choice(let choice)):
            return ["off", "none"].contains(choice) ? "0" : "1"
        case (.enumeration, .choice(let choice)):
            if let option = options.first(where: { $0.commons.contains(choice) }) ?? options.first(where: { $0.value == choice }) {
                return option.value
            }
            return nil
        case (.enumeration, .number(let width)) where common == .brimWidth:
            // The kind that prints a brim this wide around the outside, or none.
            let choice = width > 0 ? "outer" : "off"
            guard let option = options.first(where: { $0.commons.contains(choice) }) else { throw noSuchChoice(choice) }
            return option.value
        case (.string, .choice(let choice)):
            return choice
        default:
            throw mismatch
        }
    }

    /// The error for a shared choice that none of the setting's own choices means.
    func noSuchChoice(_ choice: String) -> SlicingSession.Error {
        .invalidSetting(key, reason: Localized.string(
            "reason.noSuchChoice", default: "The slicer has no choice that means “%@”.", choice))
    }
}

extension SettingsSchema.Setting {
    /// What an engine-native value can mean as a common setting's value: usually one thing,
    /// several when another key decides between them, none when SlicerKit has no word for it.
    func commonReadings(of value: String) -> Set<SettingValue> {
        switch kind {
        case .bool:
            guard let isOn = ["1": true, "true": true, "0": false, "false": false][value] else { return [] }
            guard common == .supports else { return [.toggle(isOn)] }
            return [.choice(isOn ? "normal" : "off")]
        case .enumeration:
            return Set(options.filter { $0.value == value }.flatMap(\.commons).map(SettingValue.choice))
        case .int, .float, .ints, .floats, .percent, .floatOrPercent:
            // A vector setting has one value per extruder; it's one value when they're equal.
            let parts = Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            guard parts.count == 1, let text = parts.first else { return [] }
            let isPercent = text.hasSuffix("%")
            guard let number = Double(isPercent ? String(text.dropLast()) : text), number.isFinite else { return [] }
            return [isPercent || kind == .percent ? .percent(number) : .number(number)]
        default:
            return []
        }
    }
}

extension SettingsSchema {
    /// Engine-native values for common settings: every key each one maps to.
    func engineValues(for common: [CommonSetting: SettingValue]) throws(SlicingSession.Error) -> [SettingKey: String] {
        var values: [SettingKey: String] = [:]
        for (setting, value) in common.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let targets = settings(for: setting)
            guard !targets.isEmpty else { throw .unsupportedSetting(setting) }
            // One idea may span keys of different kinds (a switch and a style); each takes
            // the value if it can, and the value fails only if none can.
            var handled = false
            var firstError: SlicingSession.Error?
            for target in targets {
                do throws(SlicingSession.Error) {
                    guard let engineValue = try target.engineValue(for: value) else { continue }
                    try target.check(engineValue)
                    values[target.key] = engineValue
                    handled = true
                } catch {
                    firstError = firstError ?? error
                }
            }
            // A brim's keys only work together: its width without its kind prints another brim.
            if let firstError, !handled || setting == .brimWidth { throw firstError }
            if !handled {
                guard case .choice(let choice) = value else { throw .unsupportedSetting(setting) }
                throw targets[0].noSuchChoice(choice)
            }
        }
        return values
    }

    /// The common settings that engine-native `values` amount to: `engineValues(for:)` turned
    /// around. A key that `values` lacks counts with its default. A setting is left out when
    /// its keys disagree, or when the engine's value has no word in SlicerKit.
    func commonValues(in values: [SettingKey: String]) -> [CommonSetting: SettingValue] {
        var result: [CommonSetting: SettingValue] = [:]
        for (common, targets) in Dictionary(grouping: settings.filter { $0.common != nil }, by: { $0.common! }) {
            let readings = targets.map { target in
                (values[target.key] ?? target.defaultValue).map(target.commonReadings(of:)) ?? []
            }
            // A part that says "off" settles it, whatever style or width is set beside it.
            let isOff = readings.contains([.choice("off")])
            switch common {
            case .supports where isOff:
                result[common] = .choice("off")
            case .brimWidth where isOff:
                result[common] = .millimeters(0)
            case .brimWidth:
                // Only an outer brim is as wide as the width beside its kind. One number can't
                // say any other kind, so those don't read as a width.
                let parts = zip(targets, readings)
                let kinds = parts.filter { $0.0.kind == .enumeration }.map(\.1)
                let widths = parts.filter { $0.0.kind != .enumeration }.map(\.1)
                if kinds.allSatisfy({ $0 == [.choice("outer")] }) { result[common] = Self.agreed(widths) }
            default:
                // A bare switch says "on" and no more, so it only decides when nothing else does.
                let styles = zip(targets, readings).filter { $0.0.kind != .bool }.map(\.1)
                if !readings.contains([]) { result[common] = Self.agreed(styles.isEmpty ? readings : styles) }
            }
        }
        return result
    }

    /// The one value that all of a setting's readings allow, if there's just one.
    private static func agreed(_ readings: [Set<SettingValue>]) -> SettingValue? {
        guard let first = readings.first else { return nil }
        let agreed = readings.dropFirst().reduce(first) { $0.intersection($1) }
        return agreed.count == 1 ? agreed.first : nil
    }

    /// Checks engine-native overrides: every key known, every value within its limits.
    func check(_ overrides: [SettingKey: String]) throws(SlicingSession.Error) {
        for (key, value) in overrides.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard let setting = self[key] else { throw .unknownSetting(key) }
            try setting.check(value)
        }
    }
}

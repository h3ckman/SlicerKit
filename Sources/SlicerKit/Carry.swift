// SPDX-License-Identifier: MPL-2.0
import Foundation

extension SlicingSession.Configuration {
    /// Moves this configuration to another library, usually another engine's: the matching
    /// printer, the nearest process and filament, and the common settings. Engine-native
    /// overrides don't carry; the report lists them with every profile that changed name.
    ///
    /// Translating whole profiles between engines is lossy by nature, so apps show the
    /// report rather than pretend otherwise (docs/engines.md › Profiles and G-code dialects).
    ///
    /// - Throws: ``ProfileLibrary/LookupError/notFound(kind:name:)`` when the library has no
    ///   printer of the same model, or no process or filament for it.
    public func carried(to library: ProfileLibrary) throws(ProfileLibrary.LookupError) -> (Self, CarryReport) {
        var carried = Self()
        carried.common = common
        carried.labelsObjects = labelsObjects
        carried.thumbnails = thumbnails
        carried.maximumThreadCount = maximumThreadCount
        var report = CarryReport(substitutions: [], droppedOverrides: overrides)

        guard let printer, let process, let filament else {
            return (carried, report)
        }
        guard let newPrinter = library.matchingPrinter(for: printer) else {
            throw .notFound(kind: .printer, name: printer.name)
        }
        let newProcess = try library.nearestProcess(to: process, for: newPrinter)
        let newFilament = try library.nearestFilament(to: filament, for: newPrinter)
        let pairs: [(CarryReport.Substitution.Kind, String, String)] = [
            (.printer, printer.name, newPrinter.name), (.process, process.name, newProcess.name),
            (.filament, filament.name, newFilament.name),
        ]
        report.substitutions = pairs.filter { $0.1 != $0.2 }.map { .init(kind: $0.0, from: $0.1, to: $0.2) }
        if library.source == printer.source {
            report.droppedOverrides = [:]
            carried.overrides = overrides
        }
        carried.printer = newPrinter
        carried.process = newProcess
        carried.filament = newFilament
        return (carried, report)
    }

    /// What ``carried(to:)`` changed.
    public struct CarryReport: Sendable, Hashable {
        /// A profile that has no same-named counterpart, and the one chosen instead.
        public struct Substitution: Sendable, Hashable {
            public enum Kind: Sendable, Hashable {
                case printer, process, filament
            }

            public var kind: Kind
            public var from: String
            public var to: String

            public init(kind: Kind, from: String, to: String) {
                self.kind = kind
                self.from = from
                self.to = to
            }
        }

        public var substitutions: [Substitution]
        /// Engine-native overrides left behind: they name the old engine's settings.
        public var droppedOverrides: [SettingKey: String]

        public init(substitutions: [Substitution], droppedOverrides: [SettingKey: String]) {
            self.substitutions = substitutions
            self.droppedOverrides = droppedOverrides
        }

        /// Whether everything carried as it was.
        public var isLossless: Bool { substitutions.isEmpty && droppedOverrides.isEmpty }
    }
}

extension ProfileLibrary {
    /// This library's printer of the same make and model as `other` (from any library),
    /// with the same nozzle when both say, or `nil`.
    public func matchingPrinter(for other: PrinterProfile) -> PrinterProfile? {
        if other.source == source, let same = printers.first(where: { $0.id == other.id }) {
            return same
        }
        guard let model = other.model else { return nil }
        let candidates = printers(vendor: other.vendor, model: model, nozzleDiameter: other.nozzleDiameter)
        return candidates.first { $0.name == other.name } ?? candidates.first
    }

    /// This library's printer for one an app saved, or `nil` when the slicer doesn't carry it.
    ///
    /// Capitals, spaces, and punctuation don't matter, nor does the make in front of the model:
    /// `"Ender-3 Pro"` finds the model that OrcaSlicer calls `"Creality Ender-3 Pro"`. The rule
    /// is the same as ``matchingPrinter(for:)``'s.
    ///
    /// - Parameters:
    ///   - vendor: The make, or `nil` when the app doesn't know it. Then a model that two makes
    ///     share has no answer.
    ///   - model: The model as people name it, such as `"Ender-3 Pro"`.
    ///   - nozzleDiameter: The nozzle in millimeters, which the profile has to have too. With
    ///     `nil`, a 0.4 mm nozzle comes first, the size nearly every printer is sold with.
    public func matchingPrinter(vendor: String?, model: String, nozzleDiameter: Double? = nil) -> PrinterProfile? {
        let candidates = printers(vendor: vendor, model: model, nozzleDiameter: nozzleDiameter)
        guard Set(candidates.map { Self.normalized($0.vendor) }).count <= 1 else { return nil }
        return candidates.first
    }

    /// The printers of a make and model that can have the nozzle, the likeliest nozzle first.
    private func printers(vendor: String?, model: String, nozzleDiameter: Double?) -> [PrinterProfile] {
        let vendor = vendor.map(Self.normalized)
        let sameModel = printers.filter { printer in
            let make = Self.normalized(printer.vendor)
            if let vendor, !Self.isSameMake(vendor, make) { return false }
            guard let printerModel = printer.model else { return false }
            let makes = [make, vendor].compactMap(\.self)
            let wanted = Self.normalizedModel(model, withoutMakes: makes)
            return !wanted.isEmpty && wanted == Self.normalizedModel(printerModel, withoutMakes: makes)
        }
        func hasNozzle(_ printer: PrinterProfile, _ diameter: Double) -> Bool {
            printer.nozzleDiameter.map { abs($0 - diameter) < 0.001 } ?? false
        }
        guard let nozzleDiameter else {
            return sameModel.filter { hasNozzle($0, 0.4) } + sameModel.filter { !hasNozzle($0, 0.4) }
        }
        return sameModel.filter { hasNozzle($0, nozzleDiameter) } + sameModel.filter { $0.nozzleDiameter == nil }
    }

    /// Whether two normalized makes are one: slicers write "Prusa" and "Prusa Research".
    private static func isSameMake(_ a: String, _ b: String) -> Bool {
        a == b || (!a.isEmpty && !b.isEmpty && (a.hasPrefix(b) || b.hasPrefix(a)))
    }

    /// A model without the make in front: "Creality Ender-3 Pro" is Creality's "Ender-3 Pro".
    /// Empty when the text is only a make.
    private static func normalizedModel(_ model: String, withoutMakes makes: [String]) -> String {
        let model = normalized(model)
        let make = makes.filter { !$0.isEmpty && model.hasPrefix($0) }.max { $0.count < $1.count }
        return make.map { String(model.dropFirst($0.count)) } ?? model
    }

    /// The process for `printer` closest to `other`: the same name, else the same layer
    /// height (read from the name, as libraries write it), else the most words in common.
    func nearestProcess(to other: ProcessProfile, for printer: PrinterProfile) throws(LookupError) -> ProcessProfile {
        let candidates = processes(for: printer)
        if let same = candidates.first(where: { $0.name == other.name }) { return same }
        let height = Self.layerHeight(in: other.name)
        let best = candidates.max { a, b in
            Self.score(a.name, against: other.name, height: height) < Self.score(b.name, against: other.name, height: height)
        }
        guard let best else { throw .notFound(kind: .process, name: other.name) }
        return best
    }

    /// The filament for `printer` closest to `other`: the same name, else the same
    /// material, preferring generic ones, else the most words in common.
    func nearestFilament(to other: FilamentProfile, for printer: PrinterProfile) throws(LookupError) -> FilamentProfile {
        let candidates = filaments(for: printer)
        if let same = candidates.first(where: { $0.name == other.name }) { return same }
        let material = Self.material(in: other.name)
        let best = candidates.max { a, b in
            Self.filamentScore(a, material: material, other: other.name)
                < Self.filamentScore(b, material: material, other: other.name)
        }
        guard let best else { throw .notFound(kind: .filament, name: other.name) }
        return best
    }

    private static func normalized(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." }.map(String.init))
    }

    /// The first decimal number in a process name, such as 0.2 in "0.20mm Standard".
    static func layerHeight(in name: String) -> Double? {
        var number = ""
        for character in name {
            if character.isNumber || (character == "." && !number.isEmpty && !number.contains(".")) {
                number.append(character)
            } else if number.contains(".") {
                break
            } else {
                number = ""
            }
        }
        return number.contains(".") ? Double(number) : nil
    }

    private static func score(_ name: String, against other: String, height: Double?) -> Double {
        var score = Double(words(name).intersection(words(other)).count)
        if let height, let candidate = layerHeight(in: name) {
            score += abs(candidate - height) < 0.001 ? 100 : -abs(candidate - height) * 100
        }
        return score
    }

    static let materials = ["PLA", "PETG", "ABS", "ASA", "TPU", "PC", "PA", "NYLON", "PVA", "HIPS", "PET", "PP"]

    static func material(in name: String) -> String? {
        let tokens = Set(name.uppercased().split { !$0.isLetter }.map(String.init))
        return materials.first { tokens.contains($0) }
    }

    /// Whether a filament's name says it's of `material`: every word of the material, and no
    /// other material or filler.
    static func isMaterial(_ material: String, _ name: String) -> Bool {
        let wanted = words(material)
        let found = words(name)
        let known = Set(materials.map { $0.lowercased() } + ["cf", "gf"])
        return !wanted.isEmpty && wanted.isSubset(of: found) && found.intersection(known).isSubset(of: wanted)
    }

    /// The filament of `material` with the fewest words besides: generic ones first, and the
    /// printer's own make among equals. What follows an "@" names printers, not the filament.
    func plainestFilament(of material: String, among candidates: [FilamentProfile],
                          for printer: PrinterProfile) -> FilamentProfile? {
        func rank(_ filament: FilamentProfile) -> (Int, Int, Int) {
            let words = Self.words(filament.name.split(separator: "@").first.map(String.init) ?? "")
            let isGeneric = words.contains("generic") || filament.vendor?.lowercased() == "generic"
            return (isGeneric ? 0 : 1, words.count, filament.vendor == printer.vendor ? 0 : 1)
        }
        return candidates.filter { Self.isMaterial(material, $0.name) }.min { rank($0) < rank($1) }
    }

    private static func filamentScore(_ filament: FilamentProfile, material: String?, other: String) -> Double {
        var score = Double(words(filament.name).intersection(words(other)).count)
        if let material, Self.material(in: filament.name) == material { score += 100 }
        if filament.name.lowercased().contains("generic") || filament.vendor?.lowercased() == "generic" { score += 1 }
        return score
    }
}

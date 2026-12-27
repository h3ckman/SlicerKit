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
    /// - Throws: ``ProfileLibrary/LookupError/notFound(kind:name:)`` when the library has no match
    ///   for the printer (``ProfileLibrary/matchingPrinter(for:)``), also when several fit
    ///   equally, or no process or filament for it.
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
    /// This library's printer for `other`, from any library: the same make and model, with the
    /// same nozzle when both say.
    ///
    /// A profile with the same name comes first. When `other` doesn't say its nozzle, it's the
    /// one with 0.4 mm, or the only one there is.
    ///
    /// - Returns: `nil` when no profile fits, or when several fit equally. What there is to choose
    ///   from is in ``printers(vendor:model:)``.
    public func matchingPrinter(for other: PrinterProfile) -> PrinterProfile? {
        if other.source == source, let same = printers.first(where: { $0.id == other.id }) {
            return same
        }
        guard let model = other.model else { return nil }
        let fitting = printersOfOneMake(vendor: other.vendor, model: model).filter { printer in
            guard let nozzle = other.nozzleDiameter, printer.nozzleDiameter != nil else { return true }
            return Self.hasNozzle(printer, nozzle)
        }
        let namesakes = fitting.filter { $0.name == other.name }
        return Self.onlyPrinter(in: namesakes.isEmpty ? fitting : namesakes,
                                preferringNozzle: other.nozzleDiameter ?? Self.usualNozzle)
    }

    /// This library's printer for one an app saved, when exactly one profile fits.
    ///
    /// Makes and models are compared as in ``printers(vendor:model:)``.
    ///
    /// - Parameters:
    ///   - vendor: The make, or `nil` when the app doesn't know it. Then a model that two makes
    ///     share has no answer.
    ///   - model: The model as people name it, such as `"Ender-3 Pro"`.
    ///   - nozzleDiameter: The nozzle in millimeters, which the profile has to have too. With
    ///     `nil`, it's the profile with 0.4 mm, the size nearly every printer is sold with, or
    ///     the only profile there is.
    /// - Returns: `nil` when no profile fits, or when several fit equally, such as one for each
    ///   firmware. It doesn't mean that the slicer lacks the printer: it may have it with other
    ///   nozzles. Offer ``printers(vendor:model:)`` then. Only when that's empty does the slicer
    ///   not carry the printer.
    public func matchingPrinter(vendor: String?, model: String, nozzleDiameter: Double? = nil) -> PrinterProfile? {
        let sameModel = printersOfOneMake(vendor: vendor, model: model)
        guard let nozzleDiameter else {
            return Self.onlyPrinter(in: sameModel, preferringNozzle: Self.usualNozzle)
        }
        return Self.onlyPrinter(in: sameModel.filter { Self.hasNozzle($0, nozzleDiameter) }, preferringNozzle: nozzleDiameter)
    }

    /// Every profile of one make and model, with any nozzle. Offer these when
    /// ``matchingPrinter(vendor:model:nozzleDiameter:)`` has no answer.
    ///
    /// Capitals, spaces, and punctuation don't matter, nor does the make in front of the model:
    /// `"Ender-3 Pro"` finds the model that OrcaSlicer calls `"Creality Ender-3 Pro"`. A plus
    /// does: a "2+" isn't a "2". A profile that names no model isn't found this way.
    ///
    /// - Parameters:
    ///   - vendor: The make, or `nil` for every make that has the model. A make that's written
    ///     shorter or longer in the profiles counts ("Prusa" and "Prusa Research") when none is
    ///     written the same.
    ///   - model: The model as people name it, such as `"Ender-3 Pro"`.
    /// - Returns: The profiles in the library's order. Empty means that this slicer doesn't carry
    ///   the printer.
    public func printers(vendor: String?, model: String) -> [PrinterProfile] {
        let vendor = vendor.map(Self.normalized)
        let sameModel = printers.filter { printer in
            let make = Self.normalized(printer.vendor)
            if let vendor, !Self.isSameMake(vendor, make) { return false }
            guard let printerModel = printer.model else { return false }
            let makes = [make, vendor].compactMap(\.self)
            let wanted = Self.normalizedModel(model, withoutMakes: makes)
            return !wanted.isEmpty && wanted == Self.normalizedModel(printerModel, withoutMakes: makes)
        }
        // The exact make comes before one that only starts the same.
        let exact = sameModel.filter { Self.normalized($0.vendor) == vendor }
        return exact.isEmpty ? sameModel : exact
    }

    /// ``printers(vendor:model:)``, or none when they're of several makes: any would be a guess.
    private func printersOfOneMake(vendor: String?, model: String) -> [PrinterProfile] {
        let sameModel = printers(vendor: vendor, model: model)
        return Set(sameModel.map { Self.normalized($0.vendor) }).count == 1 ? sameModel : []
    }

    /// The only printer with this nozzle, or, when none has it, the only printer.
    private static func onlyPrinter(in printers: [PrinterProfile], preferringNozzle diameter: Double) -> PrinterProfile? {
        let preferred = printers.filter { hasNozzle($0, diameter) }
        let best = preferred.isEmpty ? printers : preferred
        return best.count == 1 ? best[0] : nil
    }

    /// The nozzle nearly every printer is sold with, in millimeters.
    private static let usualNozzle = 0.4

    /// Whether the profile says it's for this nozzle, however either number was rounded.
    private static func hasNozzle(_ printer: PrinterProfile, _ diameter: Double) -> Bool {
        printer.nozzleDiameter.map { abs($0 - diameter) < 0.001 } ?? false
    }

    /// Whether two normalized makes are one: slicers write "Prusa" and "Prusa Research".
    private static func isSameMake(_ a: String, _ b: String) -> Bool {
        a == b || (!a.isEmpty && !b.isEmpty && (a.hasPrefix(b) || b.hasPrefix(a)))
    }

    /// A model without the make in front: "Creality Ender-3 Pro" is Creality's "Ender-3 Pro".
    /// A model that's named like its make keeps the name.
    private static func normalizedModel(_ model: String, withoutMakes makes: [String]) -> String {
        let model = normalized(model)
        let make = makes.filter { !$0.isEmpty && model.hasPrefix($0) }.max { $0.count < $1.count }
        guard let make, model != make else { return model }
        return String(model.dropFirst(make.count))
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

    /// A make or model as it's compared: small letters and numbers only, with "+" as "plus".
    private static func normalized(_ text: String) -> String {
        let text = text.lowercased().replacingOccurrences(of: "+", with: "plus")
        return String(text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func wordList(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." }.map(String.init)
    }

    private static func words(_ text: String) -> Set<String> { Set(wordList(text)) }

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
        let wanted = materialWords(material)
        let found = materialWords(name)
        let known = Set(materials.map { $0.lowercased() } + ["cf", "gf", "kevlar"])
        return !wanted.isEmpty && wanted.isSubset(of: found) && found.intersection(known).isSubset(of: wanted)
    }

    /// The words of a filament's name, with one word for each material and filler: "PET-G" is
    /// "petg"; "CF15", "rCF", and "Carbon Fiber" are "cf"; "GF10" and "Glass Fiber" are "gf".
    private static func materialWords(_ text: String) -> Set<String> {
        var words: [String] = []
        for word in wordList(text) {
            // The number behind a filler doesn't matter, nor an "r" in front of it.
            let filler: String? = switch word.trimmingCharacters(in: .decimalDigits) {
            case "cf", "rcf", "carbon": "cf"
            case "gf", "rgf", "glass": "gf"
            default: nil
            }
            if word == "g", words.last == "pet" {
                words[words.count - 1] = "petg"
            } else if word != "fiber" || !["cf", "gf"].contains(words.last) {
                words.append(filler ?? word)
            }
        }
        return Set(words)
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

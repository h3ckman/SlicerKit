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
    /// A process or filament that isn't picked yet stays open. A configuration without a printer
    /// has none to change: only what means the same in every slicer carries.
    ///
    /// - Throws: ``ProfileLibrary/LookupError/notFound(kind:name:)`` when the library has no match
    ///   for the printer (``ProfileLibrary/matchingPrinter(for:)``), also when several fit
    ///   equally, or no process or filament for it. Let the person choose from
    ///   ``ProfileLibrary/printers(vendor:model:)`` then, and carry with ``carried(to:for:)``.
    public func carried(to library: ProfileLibrary) throws(ProfileLibrary.LookupError) -> (Self, CarryReport) {
        guard let printer else { return carriedWithoutProfiles() }
        guard let newPrinter = library.matchingPrinter(for: printer) else {
            throw .notFound(kind: .printer, name: printer.name)
        }
        return try carried(to: library, for: newPrinter)
    }

    /// Moves this configuration to a printer of another library, one that the person chose:
    /// ``carried(to:)`` without the search for the printer, and with the same report.
    ///
    /// Call it on the configuration as it was, with the old slicer's printer still in it. A
    /// process or filament that isn't picked yet stays open. A configuration without a printer has
    /// none to change: only what means the same in every slicer carries.
    ///
    /// - Throws: ``ProfileLibrary/LookupError/notFound(kind:name:)`` when `newPrinter` isn't one of
    ///   the library's, or when the library has no process or filament for it.
    public func carried(to library: ProfileLibrary,
                        for newPrinter: PrinterProfile) throws(ProfileLibrary.LookupError) -> (Self, CarryReport) {
        guard library.printers.contains(newPrinter) else {
            throw .notFound(kind: .printer, name: newPrinter.name)
        }
        guard let printer else { return carriedWithoutProfiles() }
        var (carried, report) = carriedWithoutProfiles()
        let newProcess = try process.map { (old) throws(ProfileLibrary.LookupError) in try library.nearestProcess(to: old, for: newPrinter) }
        let newFilament = try filament.map { (old) throws(ProfileLibrary.LookupError) in try library.nearestFilament(to: old, for: newPrinter) }
        let pairs: [(CarryReport.Substitution.Kind, String?, String?)] = [
            (.printer, printer.name, newPrinter.name), (.process, process?.name, newProcess?.name),
            (.filament, filament?.name, newFilament?.name),
        ]
        report.substitutions = pairs.compactMap { kind, from, to in
            guard let from, let to, from != to else { return nil }
            return .init(kind: kind, from: from, to: to)
        }
        // The overrides came with the process and the filament. The printer doesn't tell whose
        // they are: an app may have set the new one already.
        let sources = [process?.source, filament?.source].compactMap(\.self)
        if !sources.isEmpty, sources.allSatisfy({ $0 == library.source }) {
            carried.overrides = overrides
            report.droppedOverrides = [:]
        }
        carried.printer = newPrinter
        carried.process = newProcess
        carried.filament = newFilament
        return (carried, report)
    }

    /// What means the same in every slicer, and the rest in the report.
    private func carriedWithoutProfiles() -> (Self, CarryReport) {
        var carried = Self()
        carried.common = common
        carried.labelsObjects = labelsObjects
        carried.thumbnails = thumbnails
        carried.maximumThreadCount = maximumThreadCount
        return (carried, CarryReport(substitutions: [], droppedOverrides: overrides))
    }

    /// What ``carried(to:)`` and ``carried(to:for:)`` changed.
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
    /// This library's printer for `other`, from any library: the same make and model, by any name
    /// that either profile has for it, with the same nozzle when both say.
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
        let fitting = printersOfOneMake(vendor: other.vendor, models: other.modelNames).filter { printer in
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
    ///   nozzles. Offer ``printers(vendor:model:)`` then, and every printer when that's empty.
    public func matchingPrinter(vendor: String?, model: String, nozzleDiameter: Double? = nil) -> PrinterProfile? {
        let sameModel = printersOfOneMake(vendor: vendor, models: [model])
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
    /// does: a "2+" isn't a "2". A profile that stands for several models is found by each of
    /// their names (``PrinterProfile/otherModelNames``); one that names no model isn't found.
    ///
    /// - Parameters:
    ///   - vendor: The make, or `nil` for every make that has the model. A make that's written
    ///     shorter or longer in the profiles counts ("Prusa" and "Prusa Research") when none is
    ///     written the same.
    ///   - model: The model as people name it, such as `"Ender-3 Pro"`.
    /// - Returns: The profiles in the library's order. Empty means that none has this name. The
    ///   slicer may still carry the printer under another: `"Ender-5 Pro"` finds nothing in
    ///   OrcaSlicer, which calls it `"Ender-5 Pro (2019)"`. So offer every printer then, rather
    ///   than say that there's none.
    public func printers(vendor: String?, model: String) -> [PrinterProfile] {
        printers(vendor: vendor, models: [model])
    }

    /// ``printers(vendor:model:)`` for a model that goes by any of these names.
    private func printers(vendor: String?, models: [String]) -> [PrinterProfile] {
        let vendor = vendor.map(Self.normalized)
        let sameModel = printers.filter { printer in
            let make = Self.normalized(printer.vendor)
            if let vendor, !Self.isSameMake(vendor, make) { return false }
            let makes = [make, vendor].compactMap(\.self)
            func names(_ models: [String]) -> Set<String> {
                Set(models.map { Self.normalizedModel($0, withoutMakes: makes) }).subtracting([""])
            }
            return !names(models).isDisjoint(with: names(printer.modelNames))
        }
        // The exact make comes before one that only starts the same.
        let exact = sameModel.filter { Self.normalized($0.vendor) == vendor }
        return exact.isEmpty ? sameModel : exact
    }

    /// ``printers(vendor:model:)``, or none when they're of several makes: any would be a guess.
    private func printersOfOneMake(vendor: String?, models: [String]) -> [PrinterProfile] {
        let sameModel = printers(vendor: vendor, models: models)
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

    /// The filament for `printer` closest to `other`: the same name, else the same material with
    /// the same filler, else the same without, else the same with another, preferring generic ones,
    /// else the most words in common.
    func nearestFilament(to other: FilamentProfile, for printer: PrinterProfile) throws(LookupError) -> FilamentProfile {
        let candidates = filaments(for: printer)
        if let same = candidates.first(where: { $0.name == other.name }) { return same }
        let best = candidates.max { a, b in
            Self.filamentScore(a, against: other) < Self.filamentScore(b, against: other)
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

    /// The materials and fillers to look for in a filament's name, as ``materialWords(_:)`` writes
    /// them.
    private static let materials: Set<String> = ["pla", "petg", "abs", "asa", "tpu", "pc", "pa", "nylon", "pva", "hips", "pet", "pp"]
    private static let fillers: Set<String> = ["cf", "gf", "kevlar"]

    /// Whether a filament is of `material`. Everything its profile lists has to be asked for, and
    /// so does a filler in the name: some filaments with carbon or glass fiber are listed as the
    /// plain material. The name can say the rest, since "PLA Silk" is mostly listed as "PLA". When
    /// the profile doesn't say, the name has to have every word of the material, and no other
    /// material or filler.
    static func isMaterial(_ material: String, _ filament: FilamentProfile) -> Bool {
        let wanted = materialWords(material)
        guard !wanted.isEmpty else { return false }
        let named = materialWords(nameWithoutPrinters(filament))
        if let listed = filament.material {
            let own = materialWords(listed).union(named.intersection(fillers))
            return own.isSubset(of: wanted) && wanted.isSubset(of: own.union(named))
        }
        return wanted.isSubset(of: named) && named.intersection(materials.union(fillers)).isSubset(of: wanted)
    }

    /// A filament's name up to an "@": what follows names printers, not the filament.
    private static func nameWithoutPrinters(_ filament: FilamentProfile) -> String {
        filament.name.split(separator: "@").first.map(String.init) ?? ""
    }

    /// The words of a material or a filament's name, with one word for each material and filler:
    /// "PET-G" is "petg"; "CF15", "rCF", and "Carbon Fiber" are "cf"; "GF10" and "Glass Fiber" are
    /// "gf"; "PPCF" is "pp" and "cf".
    private static func materialWords(_ text: String) -> Set<String> {
        var words: [String] = []
        for word in wordList(text) {
            // The number behind a filler doesn't matter, nor a letter in front of it ("rCF" is
            // recycled, "LCF" is long).
            let stem = word.trimmingCharacters(in: .decimalDigits)
            if word == "g", words.last == "pet" {
                words[words.count - 1] = "petg"
            } else if stem == "carbon" || stem == "glass" {
                words.append(stem == "carbon" ? "cf" : "gf")
            } else if stem.hasSuffix("cf") || stem.hasSuffix("gf") {
                if stem.count > 3 { words.append(String(stem.dropLast(2))) }
                words.append(String(stem.suffix(2)))
            } else if word != "fiber" || !["cf", "gf"].contains(words.last) {
                words.append(word)
            }
        }
        return Set(words)
    }

    /// The plain material a filament is of, without grades ("PA6" is "pa") and without fillers,
    /// and the fillers in it.
    private static func plainMaterial(_ filament: FilamentProfile) -> (base: Set<String>, fillers: Set<String>) {
        let named = materialWords(nameWithoutPrinters(filament)), words = filament.material.map(materialWords) ?? named
        let base = Set(words.map { $0.trimmingCharacters(in: .decimalDigits) }).intersection(materials)
        // A material that isn't among the known ones counts only when the profile lists it.
        let unknown = filament.material == nil ? [] : words.subtracting(fillers)
        return (base.isEmpty ? unknown : base, words.union(named).intersection(fillers))
    }

    /// The filament of `material` with the fewest words besides: generic ones first, and the
    /// printer's own make among equals.
    func plainestFilament(of material: String, among candidates: [FilamentProfile],
                          for printer: PrinterProfile) -> FilamentProfile? {
        func rank(_ filament: FilamentProfile) -> (Int, Int, Int) {
            let words = Self.words(Self.nameWithoutPrinters(filament))
            let isGeneric = words.contains("generic") || filament.vendor?.lowercased() == "generic"
            return (isGeneric ? 0 : 1, words.count, filament.vendor == printer.vendor ? 0 : 1)
        }
        return candidates.filter { Self.isMaterial(material, $0) }.min { rank($0) < rank($1) }
    }

    private static func filamentScore(_ filament: FilamentProfile, against other: FilamentProfile) -> Double {
        var score = Double(words(filament.name).intersection(words(other.name)).count)
        let material = plainMaterial(filament), wanted = plainMaterial(other)
        if !wanted.base.isEmpty, material.base == wanted.base {
            score += material.fillers == wanted.fillers ? 100 : material.fillers.isEmpty ? 50 : 25
        }
        if filament.name.lowercased().contains("generic") || filament.vendor?.lowercased() == "generic" { score += 1 }
        return score
    }
}

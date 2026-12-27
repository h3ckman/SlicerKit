// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
@testable import SlicerKit
import Testing

/// What a printer starts with: the process and filament the slicer's own profiles name.
@Suite("A printer's defaults")
struct PrinterDefaultsTests {
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    /// Two printers with defaults that can't be used, and one without any, beside a good one.
    static let catalogJSON = """
        {"printers":[
           {"id":"V/Good","name":"Good","vendor":"V","model":"Good","nozzle_diameter":0.4,
            "default_process":"V/Fast","default_filament":"V/PLA Silk"},
           {"id":"V/Missing","name":"Missing","vendor":"V","model":"Missing","nozzle_diameter":0.4,
            "default_process":"V/Nowhere","default_filament":"V/Nowhere"},
           {"id":"V/Unfit","name":"Unfit","vendor":"V","model":"Unfit","nozzle_diameter":0.4,
            "default_process":"V/Fast","default_filament":"V/PLA Silk"},
           {"id":"V/None","name":"None","vendor":"V","model":"None","nozzle_diameter":0.4,
            "default_process":null}],
         "processes":[
           {"id":"V/Any","name":"Any","vendor":"V","compatible_printers":null},
           {"id":"V/Fast","name":"Fast","vendor":"V","compatible_printers":["V/Good"]}],
         "filaments":[
           {"id":"V/PLA-CF","name":"PLA-CF","vendor":"V","compatible_printers":null},
           {"id":"V/PLA Silk","name":"PLA Silk","vendor":"V","compatible_printers":["V/Good"]},
           {"id":"L/Fancy PETG","name":"Fancy PETG","vendor":"L","compatible_printers":null},
           {"id":"L/Generic PETG Matte","name":"Generic PETG Matte","vendor":"L","compatible_printers":null},
           {"id":"L/Generic PETG @All","name":"Generic PETG @All","vendor":"L","compatible_printers":null},
           {"id":"V/Generic PETG @V","name":"Generic PETG @V","vendor":"V","compatible_printers":null},
           {"id":"V/Generic ABS","name":"Generic ABS","vendor":"V","compatible_printers":["V/Unfit"]},
           {"id":"L/Generic PLA","name":"Generic PLA","vendor":"L","compatible_printers":null}]}
        """

    func library() throws -> ProfileLibrary {
        ProfileLibrary(source: ProfileSource(engineID: "sktest", folder: nil),
                       catalog: try ABIJSON.decode(CatalogDocument.self, from: Self.catalogJSON))
    }

    @Test("The slicer's own defaults come back, and only when they fit the printer")
    func defaults() throws {
        let library = try library()
        let good = try library.printer(named: "Good")
        #expect(good.defaultProcessID == "V/Fast")
        #expect(good.defaultFilamentID == "V/PLA Silk")
        #expect(library.defaultProcess(for: good)?.name == "Fast")
        #expect(library.defaultFilament(for: good)?.name == "PLA Silk")
        for name in ["Missing", "Unfit", "None"] {
            let printer = try library.printer(named: name)
            #expect(library.defaultProcess(for: printer) == nil, "\(name)")
            #expect(library.defaultFilament(for: printer) == nil, "\(name)")
        }
    }

    @Test("A preferred material picks the filament of that material")
    func material() throws {
        let library = try library()
        let good = try library.printer(named: "Good")
        let none = try library.printer(named: "None")
        #expect(library.defaultFilament(for: good, material: "PLA")?.name == "PLA Silk", "the printer's own default is PLA")
        #expect(library.defaultFilament(for: none, material: "PLA")?.name == "Generic PLA")
        #expect(library.defaultFilament(for: none, material: "pla-cf")?.name == "PLA-CF")
        #expect(library.defaultFilament(for: good, material: "PETG")?.name == "Generic PETG @V", "generic, plain, then the printer's make")
        #expect(library.defaultFilament(for: good, material: "ABS") == nil, "the only ABS isn't meant for this printer")
        #expect(library.defaultFilament(for: good, material: "TPU") == nil, "never another material")
        #expect(library.defaultFilament(for: good, material: " ") == nil)
    }

    /// The filament a printer of the make V gets for `material` when only `filaments`, each
    /// "make/name", fit it and its own default is `named`.
    static func pick(_ material: String, from filaments: [String], named: String? = nil) -> String? {
        let source = ProfileSource(engineID: "sktest", folder: nil)
        let printer = PrinterProfile(id: "V/Printer", name: "Printer", vendor: "V", model: "Printer", nozzleDiameter: 0.4,
                                     defaultFilamentID: named, source: source)
        let library = ProfileLibrary(source: source, printers: [printer], processes: [], filaments: filaments.map { id in
            let parts = id.split(separator: "/").map(String.init)
            return FilamentProfile(id: id, name: parts[1], vendor: parts[0], compatiblePrinterIDs: nil, source: source)
        })
        return library.defaultFilament(for: printer, material: material)?.name
    }

    @Test("A filled material isn't the plain one, however the filler is written", arguments: [
        ("PLA", "Acme PLA-CF"), ("PET", "Acme PET-CF15"), ("PETG", "Acme PETG GF10"), ("PLA", "Acme PLA rCF"),
        ("PET", "Acme PET-rCF08"), ("PA", "Acme PA rGF30"), ("PETG", "Acme PETG Carbon"),
        ("PA", "Acme PA Carbon Fiber"), ("ABS", "Acme ABS Glass"), ("PP", "Acme PP Glass Fiber"),
        ("ASA", "Acme ASA Kevlar"),
    ])
    func fillers(material: String, filled: String) {
        #expect(Self.pick(material, from: ["V/\(filled)"]) == nil)
        #expect(Self.pick(material, from: ["V/\(filled)"], named: "V/\(filled)") == nil, "not even as the printer's own default")
        #expect(Self.pick(material, from: ["V/\(filled)", "L/Quite Another \(material) Basic"]) == "Quite Another \(material) Basic")
    }

    @Test("A filled material is found however its filler is written")
    func filledMaterial() {
        for asked in ["PLA-CF", "pla cf", "PLA Carbon", "PLA Carbon Fiber"] {
            #expect(Self.pick(asked, from: ["V/PLA", "V/PLA-GF", "V/Acme PLA-CF15"]) == "Acme PLA-CF15", "\(asked)")
        }
        #expect(Self.pick("PLA-CF", from: ["V/PLA", "V/PLA-GF10", "V/PETG-CF"]) == nil)
        #expect(Self.pick("PLA Glass Fiber", from: ["V/PLA-CF", "V/PLA-GF10"]) == "PLA-GF10")
    }

    @Test("PET-G is PETG, not PET")
    func petg() {
        #expect(Self.pick("PET", from: ["V/Acme PET-G"]) == nil)
        #expect(Self.pick("PETG", from: ["V/Acme PET", "V/Acme PET-G"]) == "Acme PET-G")
        #expect(Self.pick("PET-G", from: ["V/Acme PET", "V/Acme PETG"]) == "Acme PETG")
        #expect(Self.pick("PLA", from: ["V/Acme PLA 500 g"]) == "Acme PLA 500 g", "a G anywhere else is only a letter")
    }

    @Test("Generic filaments come first, then the fewest words, then the printer's own make")
    func plainest() {
        #expect(Self.pick("PETG", from: ["V/PETG", "L/Generic PETG Matte"]) == "Generic PETG Matte")
        #expect(Self.pick("PETG", from: ["V/PETG", "Generic/PETG Matte"]) == "PETG Matte", "the make can say generic too")
        #expect(Self.pick("PETG", from: ["V/Generic PETG Matte", "L/Generic PETG"]) == "Generic PETG")
        #expect(Self.pick("PETG", from: ["L/Generic PETG @All", "V/Generic PETG @V"]) == "Generic PETG @V")
        #expect(Self.pick("PETG", from: ["L/Generic PETG Matte", "V/Generic PETG @V 0.4 nozzle"]) == "Generic PETG @V 0.4 nozzle",
                "the printers after the @ aren't words of the filament's name")
    }

    @Test("Without a material's name in what's asked for, no filament is picked")
    func noMaterial() {
        for asked in ["", " ", "-"] {
            #expect(Self.pick(asked, from: ["V/Mystery", "V/Generic PLA"]) == nil, "\"\(asked)\"")
        }
    }

    @Test("The test engine names defaults for one printer and none for the other")
    func testEngine() async throws {
        let library = try await engine.bundledProfiles
        let cube = try library.printer(named: "Cube Printer 0.4 nozzle")
        #expect(library.defaultProcess(for: cube)?.name == "0.20mm Standard")
        #expect(library.defaultFilament(for: cube)?.name == "Generic PLA")
        #expect(library.defaultFilament(for: cube, material: "PETG")?.name == "Generic PETG")
        let big = try library.printer(named: "Big Cube Printer 0.6 nozzle")
        #expect(library.defaultProcess(for: big) == nil)
        #expect(library.defaultFilament(for: big) == nil)
    }
}

/// The slicer's printer for one an app saved, by make, model, and nozzle.
@Suite("Finding a saved printer")
struct SavedPrinterTests {
    static func printer(_ name: String, _ vendor: String, _ model: String?, _ nozzle: Double?) -> PrinterProfile {
        PrinterProfile(id: "\(vendor)/\(name)", name: name, vendor: vendor, model: model, nozzleDiameter: nozzle,
                       source: ProfileSource(engineID: "sktest", folder: nil))
    }

    let library = ProfileLibrary(source: ProfileSource(engineID: "sktest", folder: nil), printers: [
        printer("First 0.4", "Acme", "First", 0.4),
        printer("Creality Ender-3 Pro 0.2 nozzle", "Creality", "Creality Ender-3 Pro", 0.2),
        printer("Creality Ender-3 Pro 0.4 nozzle", "Creality", "Creality Ender-3 Pro", 0.4),
        printer("Creality Ender-3 0.4 nozzle", "Creality", "Creality Ender-3", 0.4),
        printer("CORE One HF 0.4", "PrusaResearch", "COREONE", 0.4),
        printer("Acme Twin", "Acme", "Twin", 0.4),
        printer("Bolt Twin", "Bolt", "Twin", 0.4),
        printer("Nameless", "Acme", nil, 0.4),
    ], processes: [], filaments: [])

    @Test("Make, model, and nozzle find the printer, however the make is written")
    func matches() {
        #expect(library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.4)?.name
            == "Creality Ender-3 Pro 0.4 nozzle")
        #expect(library.matchingPrinter(vendor: nil, model: "ender 3 pro", nozzleDiameter: 0.2)?.name
            == "Creality Ender-3 Pro 0.2 nozzle")
        #expect(library.matchingPrinter(vendor: nil, model: "Creality Ender-3", nozzleDiameter: 0.4)?.name
            == "Creality Ender-3 0.4 nozzle")
        #expect(library.matchingPrinter(vendor: "Prusa", model: "Prusa CORE One", nozzleDiameter: 0.4)?.name == "CORE One HF 0.4")
        #expect(library.matchingPrinter(vendor: nil, model: "Ender-3 Pro")?.nozzleDiameter == 0.4,
                "no nozzle given: the usual 0.4 mm, not the first in the list")
    }

    @Test("A printer nobody carries returns nothing, never the first in the list")
    func nothing() {
        #expect(library.matchingPrinter(vendor: "Voron", model: "2.4", nozzleDiameter: 0.4) == nil)
        #expect(library.matchingPrinter(vendor: nil, model: "Ender-3 V9") == nil)
        #expect(library.matchingPrinter(vendor: "Voron", model: "Ender-3 Pro") == nil, "another make's model")
        #expect(library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.8) == nil)
        #expect(library.matchingPrinter(vendor: "Creality", model: "") == nil)
        #expect(library.matchingPrinter(vendor: "Creality", model: "Creality") == nil, "a make alone isn't a model")
        #expect(library.matchingPrinter(vendor: nil, model: "Twin") == nil, "two makes have one: no guess")
        #expect(library.matchingPrinter(vendor: "Bolt", model: "Twin")?.name == "Bolt Twin")
    }

    @Test("Another slicer's printer matches by the same rule")
    func otherLibrary() {
        var other = Self.printer("Ender-3 Pro (Klipper)", "Creality", "Ender-3 Pro", 0.4)
        other.source.engineID = "other"
        #expect(library.matchingPrinter(for: other)?.name == "Creality Ender-3 Pro 0.4 nozzle")
        other.model = nil
        #expect(library.matchingPrinter(for: other) == nil)
    }

    @Test("A library's own printer is its own match, and between slicers the same name comes first")
    func sameProfile() throws {
        let nameless = try library.printer(named: "Nameless")
        #expect(library.matchingPrinter(for: nameless) == nameless, "even without a model to go by")
        var other = Self.other("Acme", "Cube", 0.4)
        let two = Self.library(Self.printer("Cube 0.4", "Acme", "Cube", 0.4), Self.printer("Cube 0.4 (Klipper)", "Acme", "Cube", 0.4))
        #expect(two.matchingPrinter(for: other) == nil, "neither has the name, and both fit")
        other.name = "Cube 0.4 (Klipper)"
        #expect(two.matchingPrinter(for: other)?.name == "Cube 0.4 (Klipper)")
        let twins = Self.library(Self.printer("Cube 0.4 (Klipper)", "Acme", "Cube", 0.4), Self.printer("Cube 0.4 (Klipper)", "Acme", "Cube", 0.4))
        #expect(twins.matchingPrinter(for: other) == nil, "a name that two have settles nothing")
    }

    @Test("A printer that's carried with other nozzles has no match, and the list shows its sizes")
    func otherNozzles() {
        let library = Self.library(Self.printer("Acme K1C 0.4", "Acme", "Acme K1C", 0.4), Self.printer("Acme K1C 0.6", "Acme", "Acme K1C", 0.6),
                                   Self.printer("Acme K1C 0.8", "Acme", "Acme K1C", 0.8), Self.printer("Acme K1 0.2", "Acme", "Acme K1", 0.2))
        #expect(library.matchingPrinter(vendor: "Acme", model: "K1C", nozzleDiameter: 0.2) == nil)
        #expect(library.matchingPrinter(for: Self.other("Acme", "K1C", 0.2)) == nil)
        for vendor in ["Acme", nil] {
            #expect(library.printers(vendor: vendor, model: "K1C").map(\.nozzleDiameter) == [0.4, 0.6, 0.8])
        }
    }

    @Test("Several profiles that fit equally have no match, and the list has them all")
    func severalFit() {
        let klipper = Self.printer("Cube (Klipper)", "Acme", "Cube", 0.4), marlin = Self.printer("Cube (Marlin)", "Acme", "Cube", 0.4)
        let library = Self.library(klipper, marlin, Self.printer("Cube 0.6", "Acme", "Cube", 0.6))
        #expect(library.matchingPrinter(vendor: "Acme", model: "Cube", nozzleDiameter: 0.4) == nil)
        #expect(library.matchingPrinter(vendor: "Acme", model: "Cube") == nil, "two have the usual nozzle")
        #expect(library.matchingPrinter(vendor: "Acme", model: "Cube", nozzleDiameter: 0.6)?.name == "Cube 0.6")
        #expect(library.matchingPrinter(for: Self.other("Acme", "Cube", 0.4)) == nil)
        #expect(library.matchingPrinter(for: Self.other("Acme", "Cube", nil)) == nil)
        #expect(library.printers(vendor: "Acme", model: "Cube").map(\.name) == ["Cube (Klipper)", "Cube (Marlin)", "Cube 0.6"])

        // Two that don't say their nozzle fit one that does equally well.
        let silent = Self.library(Self.printer("Cube A", "Acme", "Cube", nil), Self.printer("Cube B", "Acme", "Cube", nil))
        #expect(silent.matchingPrinter(for: Self.other("Acme", "Cube", 0.4)) == nil)

        var configuration = SlicingSession.Configuration()
        configuration.printer = Self.other("Acme", "Cube", 0.4)
        configuration.process = ProcessProfile(id: "p", name: "p", vendor: nil, compatiblePrinterIDs: nil, source: klipper.source)
        configuration.filament = FilamentProfile(id: "f", name: "f", vendor: nil, compatiblePrinterIDs: nil, source: klipper.source)
        #expect(throws: ProfileLibrary.LookupError.notFound(kind: .printer, name: "Another slicer's name")) {
            _ = try configuration.carried(to: library)
        }
    }

    @Test("When nobody names a nozzle it's the 0.4 mm one, or the only one there is")
    func noNozzleNamed() {
        let small = Self.printer("Cube 0.2", "Acme", "Cube", 0.2), usual = Self.printer("Cube 0.4", "Acme", "Cube", 0.4)
        let large = Self.printer("Cube 0.6", "Acme", "Cube", 0.6)
        for (library, name) in [(Self.library(small, usual, large), "Cube 0.4"), (Self.library(large), "Cube 0.6"),
                                (Self.library(small, large), nil)] {
            #expect(library.matchingPrinter(vendor: "Acme", model: "Cube")?.name == name)
            #expect(library.matchingPrinter(for: Self.other("Acme", "Cube", nil))?.name == name)
        }
    }

    @Test("A model that several makes have is listed from each of them, or from the make that's named")
    func severalMakes() {
        #expect(library.printers(vendor: nil, model: "Twin").map(\.name) == ["Acme Twin", "Bolt Twin"])
        #expect(library.printers(vendor: "Bolt", model: "Twin").map(\.name) == ["Bolt Twin"])
        #expect(library.matchingPrinter(vendor: nil, model: "Twin", nozzleDiameter: 0.4) == nil)
        // Two makes that only start like the one that's named are both offered.
        let alike = Self.library(Self.printer("BoltLabs Twin", "BoltLabs", "Twin", 0.4), Self.printer("Bolt Works Twin", "Bolt Works", "Twin", 0.4))
        #expect(alike.printers(vendor: "Bolt", model: "Twin").map(\.name) == ["BoltLabs Twin", "Bolt Works Twin"])
    }

    @Test("Only a printer nobody carries gives an empty list")
    func emptyList() {
        #expect(library.printers(vendor: "Voron", model: "2.4").isEmpty)
        #expect(library.printers(vendor: nil, model: "Ender-3 V9").isEmpty)
        #expect(library.printers(vendor: "Voron", model: "Ender-3 Pro").isEmpty, "another make's model")
        for printer in library.printers {
            guard let model = printer.model else { continue }
            #expect(library.printers(vendor: printer.vendor, model: model).contains(printer), "\(printer.name)")
            #expect(library.printers(vendor: nil, model: model).contains(printer), "\(printer.name)")
        }
    }

    static func library(_ printers: PrinterProfile...) -> ProfileLibrary {
        ProfileLibrary(source: ProfileSource(engineID: "sktest", folder: nil), printers: printers, processes: [], filaments: [])
    }

    /// Another slicer's printer, for `matchingPrinter(for:)`.
    static func other(_ vendor: String, _ model: String, _ nozzle: Double?) -> PrinterProfile {
        PrinterProfile(id: "other", name: "Another slicer's name", vendor: vendor, model: model, nozzleDiameter: nozzle,
                       source: ProfileSource(engineID: "other", folder: nil))
    }

    @Test("A profile that names no nozzle isn't one with the nozzle asked for")
    func unknownNozzle() {
        let library = Self.library(Self.printer("Cube", "Acme", "Cube", nil))
        #expect(library.matchingPrinter(vendor: "Acme", model: "Cube", nozzleDiameter: 0.4) == nil)
        #expect(library.matchingPrinter(vendor: "Acme", model: "Cube")?.name == "Cube", "no nozzle asked for")
        // Between two slicers' printers, the nozzles have to agree only when both say.
        #expect(library.matchingPrinter(for: Self.other("Acme", "Cube", 0.4))?.name == "Cube")
        let both = Self.library(Self.printer("Cube", "Acme", "Cube", nil), Self.printer("Cube 0.6", "Acme", "Cube", 0.6),
                                Self.printer("Cube 0.4", "Acme", "Cube", 0.4))
        #expect(both.matchingPrinter(for: Self.other("Acme", "Cube", 0.6))?.name == "Cube 0.6", "the same nozzle comes first")
        #expect(both.matchingPrinter(for: Self.other("Acme", "Cube", nil))?.name == "Cube 0.4", "none given: the usual one")
        #expect(both.matchingPrinter(for: Self.other("Acme", "Cube", 0.8))?.name == "Cube")
    }

    @Test("Nozzles are the same size however the number was rounded, and close sizes stay apart")
    func nozzleRounding() {
        let library = Self.library(Self.printer("Cube 0.2", "Acme", "Cube", 0.2), Self.printer("Cube 0.25", "Acme", "Cube", 0.25),
                                   Self.printer("Cube 0.4", "Acme", "Cube", 0.4))
        for (nozzle, name) in [(0.2, "Cube 0.2"), (0.25, "Cube 0.25"), (0.4, "Cube 0.4")] {
            let rounded = Double(Float(nozzle))  // 0.4 comes back as 0.4000000059604645
            #expect(library.matchingPrinter(vendor: "Acme", model: "Cube", nozzleDiameter: rounded)?.name == name)
            #expect(library.matchingPrinter(for: Self.other("Acme", "Cube", rounded))?.name == name)
        }
        #expect(library.matchingPrinter(vendor: "Acme", model: "Cube", nozzleDiameter: 0.3) == nil)
        #expect(library.matchingPrinter(for: Self.other("Acme", "Cube", 0.3)) == nil)
    }

    @Test("Two makes with one model have no answer, whichever nozzles they come with")
    func makesBeforeNozzles() {
        let library = Self.library(Self.printer("Acme Twin", "Acme", "Twin", 0.4), Self.printer("Bolt Twin", "Bolt", "Twin", 0.6))
        #expect(library.matchingPrinter(vendor: nil, model: "Twin", nozzleDiameter: 0.6) == nil)
        #expect(library.matchingPrinter(vendor: nil, model: "Twin", nozzleDiameter: 0.4) == nil)
        #expect(library.matchingPrinter(vendor: "Bolt", model: "Twin", nozzleDiameter: 0.6)?.name == "Bolt Twin")
    }

    @Test("The exact make comes before one that only starts the same")
    func exactMake() {
        let labs = Self.printer("BoltLabs Twin", "BoltLabs", "Twin", 0.4)
        let works = Self.printer("Bolt Works Twin", "Bolt Works", "Twin", 0.4)
        let library = Self.library(labs, Self.printer("Bolt Twin", "Bolt", "Twin", 0.4))
        #expect(library.matchingPrinter(vendor: "Bolt", model: "Twin", nozzleDiameter: 0.4)?.name == "Bolt Twin")
        #expect(library.matchingPrinter(for: Self.other("Bolt", "Twin", 0.4))?.name == "Bolt Twin")
        // Without it, one make that starts the same is enough, and two are a guess.
        #expect(Self.library(labs).matchingPrinter(for: Self.other("Bolt", "Twin", 0.4))?.name == "BoltLabs Twin")
        #expect(Self.library(labs, works).matchingPrinter(vendor: "Bolt", model: "Twin", nozzleDiameter: 0.4) == nil)
        #expect(Self.library(labs, works).matchingPrinter(for: Self.other("Bolt", "Twin", 0.4)) == nil)
    }

    @Test("The whole make in front of a model goes, not just the part that both write")
    func longerMake() {
        let library = Self.library(Self.printer("Twin 0.4", "Bolt Works", "Twin", 0.4))
        #expect(library.matchingPrinter(vendor: "Bolt", model: "Bolt Works Twin")?.name == "Twin 0.4")
        #expect(library.matchingPrinter(for: Self.other("Bolt", "Bolt Works Twin", 0.4))?.name == "Twin 0.4")
    }

    @Test("Nothing to go by finds nothing, not a profile that has no model either")
    func noModel() {
        let library = Self.library(Self.printer("Blank", "Acme", "", 0.4))
        for model in ["", " ", "-"] {
            #expect(library.matchingPrinter(vendor: "Acme", model: model) == nil, "\"\(model)\"")
            #expect(library.matchingPrinter(vendor: nil, model: model) == nil, "\"\(model)\"")
        }
    }

    @Test("A plus is part of a model's name, as a sign or a word")
    func plus() {
        let two = Self.printer("Cube 2", "Acme", "Cube 2", 0.4), plus = Self.printer("Cube 2+", "Acme", "Cube 2+", 0.4)
        for model in ["Cube 2+", "cube 2 plus", "Acme Cube 2 +"] {
            #expect(Self.library(two, plus).matchingPrinter(vendor: "Acme", model: model)?.name == "Cube 2+", "\(model)")
            #expect(Self.library(two).matchingPrinter(vendor: "Acme", model: model) == nil, "\(model)")
            #expect(Self.library(two).matchingPrinter(for: Self.other("Acme", model, 0.4)) == nil, "\(model)")
        }
        #expect(Self.library(plus, two).matchingPrinter(vendor: "Acme", model: "Cube 2")?.name == "Cube 2")
    }

    @Test("A model named like its make is still a model")
    func modelNamedLikeItsMake() {
        let library = Self.library(Self.printer("Acme One 0.4", "Acme", "Acme One", 0.4), Self.printer("Acme 0.4", "Acme", "Acme", 0.4))
        #expect(library.matchingPrinter(vendor: "Acme", model: "Acme", nozzleDiameter: 0.4)?.name == "Acme 0.4")
        #expect(library.matchingPrinter(vendor: nil, model: "acme")?.name == "Acme 0.4")
        #expect(library.matchingPrinter(for: Self.other("Acme", "Acme", 0.4))?.name == "Acme 0.4")
        #expect(library.matchingPrinter(vendor: "Acme", model: "One")?.name == "Acme One 0.4")
    }
}

/// The shared settings a choice of profiles comes with, with nothing on the plate.
@Suite("The settings a configuration comes with")
struct CommonSettingValuesTests {
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    typealias Setting = SettingsSchema.Setting

    static func schema(_ settings: [Setting]) -> SettingsSchema {
        SettingsSchema(version: "1", groups: [.init(id: "all", label: "All", settings: settings)])
    }

    @Test("Profiles, shared settings, and overrides all count")
    func fromProfiles() async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: "Cube Printer 0.4 nozzle")
        var configuration = SlicingSession.Configuration(
            printer: printer, process: try library.process(named: "0.12mm Fine", for: printer),
            filament: try library.filament(named: "Generic PETG", for: printer))
        let values = try await engine.commonSettings(for: configuration)
        #expect(values[.layerHeight] == .millimeters(0.12))
        #expect(values[.firstLayerHeight] == .millimeters(0.2))
        #expect(values[.wallCount] == .count(3))
        #expect(values[.nozzleTemperature] == .celsius(240))
        #expect(values[.supports] == .choice("off"))
        guard case .percent? = values[.infillDensity] else {
            Issue.record("the infill density should be a percentage, got \(String(describing: values[.infillDensity]))")
            return
        }

        configuration.common[.supports] = .choice("tree")
        configuration.overrides["wall_loops"] = "5"
        let changed = try await engine.commonSettings(for: configuration)
        #expect(changed[.supports] == .choice("tree"))
        #expect(changed[.wallCount] == .count(5))
    }

    @Test("Without profiles, the slicer's own defaults come back")
    func withoutProfiles() async throws {
        let values = try await engine.commonSettings(for: SlicingSession.Configuration())
        #expect(values[.layerHeight] == .millimeters(0.2))
        #expect(values[.supports] == .choice("off"))
    }

    @Test("Bad settings, mixed libraries, and another slicer's profiles fail as they do for a slice")
    func errors() async throws {
        var bad = SlicingSession.Configuration()
        bad.overrides["ironing_type"] = "top"
        await #expect(throws: SlicingSession.Error.unknownSetting("ironing_type")) {
            _ = try await engine.commonSettings(for: bad)
        }
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: "Cube Printer 0.4 nozzle")
        var mixed = SlicingSession.Configuration(
            printer: printer, process: try library.process(named: "0.12mm Fine", for: printer),
            filament: try library.filament(named: "Generic PETG", for: printer))
        mixed.filament?.source.folder = URL(fileURLWithPath: "/elsewhere")
        await #expect(throws: SlicingSession.Error.self) { _ = try await engine.commonSettings(for: mixed) }
        var partial = SlicingSession.Configuration()
        partial.printer = printer
        await #expect(throws: SlicingSession.Error.self) { _ = try await engine.commonSettings(for: partial) }
        let broken = NativeEngine(entryPoint: { _ in nil }, resources: .main)
        await #expect(throws: SlicingSession.Error.self) {
            _ = try await broken.commonSettings(for: SlicingSession.Configuration())
        }
    }

    /// A switch and a style, as OrcaSlicer has it.
    static let switchAndStyle = schema([
        Setting(key: "enable_support", kind: .bool, defaultValue: "0", label: "Supports", common: .supports),
        Setting(key: "support_type", kind: .enumeration, defaultValue: "normal(auto)", options: [
            .init(value: "normal(auto)", label: "Normal", common: "normal"),
            .init(value: "tree(auto)", label: "Tree", common: "tree"),
            .init(value: "normal(manual)", label: "Normal, by hand"),
        ], label: "Type", common: .supports),
    ])

    /// A three-way choice and a style, as PrusaSlicer 3.0 has it.
    static let threeWayAndStyle = schema([
        Setting(key: "support", kind: .enumeration, defaultValue: "painted", options: [
            .init(value: "none", label: "None", common: "off"),
            .init(value: "painted", label: "Painted only"),
            .init(value: "everywhere", label: "Everywhere", common: "normal"),
            .init(value: "everywhere", label: "Everywhere", common: "tree"),
        ], label: "Supports", common: .supports),
        Setting(key: "style", kind: .enumeration, defaultValue: "grid", options: [
            .init(value: "grid", label: "Grid", common: "normal"),
            .init(value: "organic", label: "Organic", common: "tree"),
        ], label: "Style", common: .supports),
    ])

    @Test("Supports read right from an on/off switch, with a style beside it or without")
    func supportsSwitch() {
        func supports(_ on: String, _ type: String) -> SettingValue? {
            Self.switchAndStyle.commonValues(in: ["enable_support": on, "support_type": type])[.supports]
        }
        #expect(supports("0", "tree(auto)") == .choice("off"))
        #expect(supports("1", "tree(auto)") == .choice("tree"))
        #expect(supports("true", "normal(auto)") == .choice("normal"))
        #expect(supports("1", "normal(manual)") == nil, "SlicerKit has no word for supports painted by hand")
        #expect(supports("0", "normal(manual)") == .choice("off"))
        #expect(Self.switchAndStyle.commonValues(in: [:])[.supports] == .choice("off"), "the schema's defaults fill gaps")

        let plain = Self.schema([Setting(key: "support", kind: .bool, label: "Supports", common: .supports)])
        #expect(plain.commonValues(in: ["support": "1"])[.supports] == .choice("normal"))
        #expect(plain.commonValues(in: ["support": "0"])[.supports] == .choice("off"))
        #expect(plain.commonValues(in: [:])[.supports] == nil)
    }

    @Test("Supports read right from a three-way choice")
    func supportsThreeWay() throws {
        func supports(_ support: String, _ style: String) -> SettingValue? {
            Self.threeWayAndStyle.commonValues(in: ["support": support, "style": style])[.supports]
        }
        #expect(supports("none", "organic") == .choice("off"))
        #expect(supports("everywhere", "grid") == .choice("normal"))
        #expect(supports("everywhere", "organic") == .choice("tree"))
        #expect(supports("painted", "organic") == nil)
        for choice in ["off", "normal", "tree"] {
            for schema in [Self.switchAndStyle, Self.threeWayAndStyle] {
                let written = try schema.engineValues(for: [.supports: .choice(choice)])
                #expect(schema.commonValues(in: written)[.supports] == .choice(choice), "what's written reads back")
            }
        }
    }

    @Test("Numbers keep their unit, and settings that disagree are left out")
    func numbers() {
        let schema = Self.schema([
            Setting(key: "height", kind: .float, label: "Height", common: .layerHeight),
            Setting(key: "density", kind: .percent, label: "Infill", common: .infillDensity),
            Setting(key: "brim", kind: .floatOrPercent, label: "Brim", common: .brimWidth),
            Setting(key: "nozzle", kind: .ints, label: "Nozzle", common: .nozzleTemperature),
            Setting(key: "smooth_plate", kind: .ints, label: "Smooth", common: .bedTemperature),
            Setting(key: "textured_plate", kind: .ints, label: "Textured", common: .bedTemperature),
            Setting(key: "pattern", kind: .enumeration, options: [
                .init(value: "grid", label: "Grid", common: "grid"), .init(value: "cross", label: "Cross"),
            ], label: "Pattern", common: .infillPattern),
            Setting(key: "flow", kind: .float, defaultValue: "1", label: "Flow"),
        ])
        let values = schema.commonValues(in: [
            "height": "0.2", "density": "15%", "brim": "5", "nozzle": "220,220",
            "smooth_plate": "60", "textured_plate": "60", "pattern": "grid",
        ])
        #expect(values == [
            .layerHeight: .millimeters(0.2), .infillDensity: .percent(15), .brimWidth: .millimeters(5),
            .nozzleTemperature: .celsius(220), .bedTemperature: .celsius(60), .infillPattern: .choice("grid"),
        ])
        let unclear = schema.commonValues(in: [
            "height": "nil", "density": "15", "brim": "50%", "nozzle": "220,200",
            "smooth_plate": "60", "textured_plate": "65", "pattern": "cross",
        ])
        #expect(unclear == [.infillDensity: .percent(15), .brimWidth: .percent(50)])
    }

    @Test("A setting is left out when one of its keys says something SlicerKit has no word for")
    func noWord() {
        func supports(_ on: String, _ type: String) -> SettingValue? {
            Self.switchAndStyle.commonValues(in: ["enable_support": on, "support_type": type])[.supports]
        }
        #expect(supports("maybe", "tree(auto)") == nil, "the style alone can't say whether there are supports")
        #expect(supports("1", "organic") == nil, "a choice the schema doesn't list")
        let pattern = Self.schema([Setting(key: "pattern", kind: .enumeration, options: [
            .init(value: "grid", label: "Grid", common: "grid"), .init(value: "cross", label: "Cross"),
        ], label: "Pattern", common: .infillPattern)])
        #expect(pattern.commonValues(in: ["pattern": "grid"]) == [.infillPattern: .choice("grid")])
        #expect(pattern.commonValues(in: ["pattern": "cross"]).isEmpty, "not the slicer's own word")
        // One value that stands for two choices, with no style beside it to say which.
        let support = Self.schema([Self.threeWayAndStyle["support"]!])
        #expect(support.commonValues(in: ["support": "everywhere"]).isEmpty)
        #expect(support.commonValues(in: ["support": "none"]) == [.supports: .choice("off")])
    }

    /// A brim's kind and the width beside it, as OrcaSlicer and PrusaSlicer have them.
    static func brimSchema(kinds: [Setting.Option] = [
        .init(value: "auto", label: "Auto"), .init(value: "inner", label: "Inner"),
        .init(value: "outer", label: "Outer", common: "outer"), .init(value: "none", label: "None", common: "off"),
    ]) -> SettingsSchema {
        schema([
            Setting(key: "kind", kind: .enumeration, defaultValue: kinds[0].value, options: kinds, label: "Brim", common: .brimWidth),
            Setting(key: "width", kind: .float, defaultValue: "5", minimum: 0, maximum: 100, label: "Width", common: .brimWidth),
        ])
    }

    @Test("A brim reads as it's printed: its kind decides, not the width beside it")
    func brimReads() {
        func brim(_ values: [SettingKey: String]) -> SettingValue? { Self.brimSchema().commonValues(in: values)[.brimWidth] }
        #expect(brim(["kind": "none", "width": "5"]) == .millimeters(0), "nothing is printed, whatever the width says")
        #expect(brim(["kind": "outer", "width": "5"]) == .millimeters(5))
        #expect(brim(["kind": "outer", "width": "0"]) == .millimeters(0))
        for kind in ["auto", "inner"] {
            #expect(brim(["kind": kind, "width": "5"]) == nil, "one number can't say it's \(kind)")
            #expect(brim(["kind": kind, "width": "0"]) == nil, "\(kind) can print a brim with a width of 0 too")
        }
        #expect(brim([:]) == nil, "the schema's default kind is auto")
        #expect(brim(["kind": "outer", "width": "wide"]) == nil)
    }

    @Test("Setting a brim's width picks its kind too, so what's set is what's printed")
    func brimWrites() throws {
        let schema = Self.brimSchema()
        #expect(try schema.engineValues(for: [.brimWidth: .millimeters(5)]) == ["kind": "outer", "width": "5"])
        #expect(try schema.engineValues(for: [.brimWidth: .millimeters(0)]) == ["kind": "none", "width": "0"])
        for width in [0, 0.4, 5, 100] {
            let written = try schema.engineValues(for: [.brimWidth: .millimeters(width)])
            #expect(schema.commonValues(in: written)[.brimWidth] == .millimeters(width))
        }
    }

    @Test("A brim that only one of its keys can take fails, naming the other")
    func brimErrors() {
        func failure(_ schema: SettingsSchema, _ value: SettingValue) -> SettingKey? {
            do throws(SlicingSession.Error) {
                _ = try schema.engineValues(for: [.brimWidth: value])
                return nil
            } catch {
                guard case .invalidSetting(let key, let reason) = error, !reason.isEmpty else { return nil }
                return key
            }
        }
        let schema = Self.brimSchema()
        #expect(failure(schema, .millimeters(500)) == "width", "wider than the slicer allows")
        #expect(failure(schema, .millimeters(-1)) == "width")
        #expect(failure(schema, .choice("outer")) == "width", "a kind alone isn't a width")
        // Slicers without the kind that a width needs: setting the width alone would print something else.
        let innerOnly = Self.brimSchema(kinds: [.init(value: "none", label: "None", common: "off"), .init(value: "inner", label: "Inner")])
        #expect(failure(innerOnly, .millimeters(5)) == "kind")
        #expect(failure(innerOnly, .millimeters(0)) == nil)
        let always = Self.brimSchema(kinds: [.init(value: "outer", label: "Outer", common: "outer")])
        #expect(failure(always, .millimeters(0)) == "kind")
        #expect(failure(always, .millimeters(5)) == nil)
    }

    @Test("Any other setting reaches the keys that can take it, and a number never picks a choice")
    func otherSettings() {
        let schema = Self.schema([
            Setting(key: "cool_plate", kind: .int, maximum: 120, label: "Cool plate", common: .bedTemperature),
            Setting(key: "hot_plate", kind: .int, maximum: 300, label: "Hot plate", common: .bedTemperature),
            Setting(key: "pattern", kind: .enumeration, options: [
                .init(value: "grid", label: "Grid", common: "grid"), .init(value: "rings", label: "Rings", common: "outer"),
            ], label: "Pattern", common: .infillPattern),
        ])
        func written(_ common: CommonSetting, _ value: SettingValue, _ schema: SettingsSchema) -> [SettingKey: String]? {
            try? schema.engineValues(for: [common: value])
        }
        #expect(written(.bedTemperature, .celsius(60), schema) == ["cool_plate": "60", "hot_plate": "60"])
        #expect(written(.bedTemperature, .celsius(130), schema) == ["hot_plate": "130"], "too hot for one plate only")
        #expect(written(.bedTemperature, .celsius(400), schema) == nil, "too hot for both")
        #expect(written(.supports, .toggle(true), Self.switchAndStyle) == ["enable_support": "1"], "the style stays as it is")
        #expect(written(.infillPattern, .number(5), schema) == nil)
    }
}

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
}

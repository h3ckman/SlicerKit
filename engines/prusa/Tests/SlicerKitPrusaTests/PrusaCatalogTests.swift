// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import SlicerKitPrusa
import Testing

/// The list of printers, what each starts with, and finding one.
@Suite("PrusaSlicer's printers")
struct PrusaCatalogTests {
    @Test("A CORE One comes with each of its nozzles, the one it's sold with first")
    func coreOneNozzles() async throws {
        let printers = try await Prusa.library.printers(vendor: "Prusa", model: "CORE One")
        #expect(printers.count == 10)
        #expect(printers.first?.name == "Prusa CORE One & One+ 0.4 HF")
        #expect(Set(printers.map(\.name)).count == 10)
        #expect(Set(printers.compactMap(\.nozzleDiameter)) == [0.25, 0.3, 0.4, 0.5, 0.6, 0.8])
        #expect(printers.filter { $0.nozzleDiameter == 0.4 }.map(\.name) ==
                ["Prusa CORE One & One+ 0.4 HF", "Prusa CORE One & One+ 0.4"])
    }

    @Test("An Ender-3 Pro comes with its one nozzle")
    func enderNozzle() async throws {
        let printers = try await Prusa.library.printers.filter { $0.vendor == "Creality" }
        #expect(printers.map(\.model) == ["Ender-3 Pro"])
        #expect(printers.first?.nozzleDiameter == 0.4)
        #expect(printers.first?.bedOutline == [[3, 3], [228, 3], [228, 228], [3, 228]])
        #expect(printers.first?.printableHeight == 250)
    }

    @Test("The first nozzle is the one Prusa sells the printer with", arguments: [
        ("CORE One", true), ("CORE One L", true), ("MK4S", true), ("MK3.9S", true), ("XL+", true),
        ("MK4", false), ("MK3.9", false), ("XL", false), ("MK3.5", false), ("MK3S", false), ("MINI", false),
        ("Signature Oak", true),
    ])
    func soldWith(model: String, isHighFlow: Bool) async throws {
        let first = try #require(try await Prusa.library.printers(vendor: "Prusa", model: model).first)
        #expect(first.nozzleDiameter == 0.4)
        #expect(first.name.hasSuffix(" HF") == isHighFlow, "\(first.name)")
    }

    @Test("The printers our G-code check can't take yet, and filament changers, aren't in the list")
    func leftOut() async throws {
        let printers = try await Prusa.library.printers
        #expect(!printers.isEmpty)
        for word in ["INDX", "MMU", "2T", "5T"] {
            #expect(!printers.contains { $0.name.contains(word) || $0.model?.contains(word) == true }, "\(word)")
        }
    }

    @Test("Every printer says its bed, its height and its pictures, and starts with profiles that fit it")
    func complete() async throws {
        let library = try await Prusa.library
        #expect(library.printers.count > 100)
        #expect(Set(library.printers.map(\.id)).count == library.printers.count)
        #expect(Set(library.printers.map(\.name)).count == library.printers.count)
        #expect(Set(library.processes.map(\.id)).count == library.processes.count)
        #expect(Set(library.filaments.map(\.id)).count == library.filaments.count)
        #expect(library.processes.allSatisfy { $0.compatiblePrinterIDs?.isEmpty == false })
        #expect(library.filaments.allSatisfy { $0.compatiblePrinterIDs?.isEmpty == false })
        for printer in library.printers {
            #expect(printer.bedOutline?.count ?? 0 >= 3, "\(printer.name)")
            #expect(printer.printableHeight ?? 0 > 100, "\(printer.name)")
            #expect(printer.thumbnails != nil, "\(printer.name)")
            #expect(!library.processes(for: printer).isEmpty, "\(printer.name)")
            #expect(!library.filaments(for: printer).isEmpty, "\(printer.name)")
        }
    }

    @Test("Every printer starts with the print setting and the filament that its own profile names, or with none")
    func startsAsItsProfileSays() async throws {
        let library = try await Prusa.library
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, printer) in library.printers.enumerated() {
                if index >= 8 { try await group.next() }
                group.addTask { try await Self.startsAsItsProfileSays(printer, in: library) }
            }
            try await group.waitForAll()
        }
    }

    private static func startsAsItsProfileSays(_ printer: PrinterProfile, in library: ProfileLibrary) async throws {
        let filament = try #require(library.filaments(for: printer).first)
        func settings(_ process: ProcessProfile) async throws -> [SettingKey: String] {
            try await Prusa.resolved(.init(printer: printer, process: process, filament: filament))
        }
        let processes = library.processes(for: printer)
        // The printer's part of the settings is the same with each print setting.
        let first = try #require(processes.first)
        let named = try #require(try await settings(first)["default_print"])
        var expected = processes.first { $0.name == named }
        if expected == nil, let height = Double(named.prefix { $0.isNumber || $0 == "." }) {
            var sameHeight: [ProcessProfile] = []
            for process in processes where try await settings(process)["layer_height"].flatMap(Double.init) == height {
                sameHeight.append(process)
            }
            if sameHeight.count == 1 { expected = sameHeight.first }
        }
        let start = library.defaultProcess(for: printer)
        #expect(start == expected, "\(printer.name) names \(named)")
        // Each print setting names a filament. Without one to start with, only what they all name is clear.
        var materials: Set<String> = []
        for process in expected.map({ [$0] }) ?? processes {
            materials.insert(try await settings(process)["default_material"] ?? "")
        }
        let filaments = library.filaments(for: printer)
        #expect(library.defaultFilament(for: printer) == (materials.count == 1 ? filaments.first { materials.contains($0.name) } : nil),
                "\(printer.name) names \(materials.sorted())")
    }

    @Test("A MINI with a 0.4 mm nozzle names a print setting that's gone, so the person picks one")
    func noGuess() async throws {
        let library = try await Prusa.library
        let printer = try #require(library.matchingPrinter(vendor: "Prusa", model: "MINI", nozzleDiameter: 0.4))
        #expect(library.defaultProcess(for: printer) == nil)
        #expect(library.processes(for: printer).count > 1)
    }

    @Test("The CORE One's screen wants three QOI pictures and a PNG")
    func pictures() async throws {
        #expect(try await Prusa.coreOne().thumbnails == [
            .init(width: 16, height: 16, format: .qoi), .init(width: 313, height: 173, format: .qoi),
            .init(width: 480, height: 240, format: .qoi), .init(width: 380, height: 285, format: .png),
        ])
    }

    @Test("A printer is found by the names people type", arguments: [
        ("CORE One", "CORE One"), ("Prusa CORE One", "CORE One"), ("CORE One+", "CORE One"), ("CORE One L+", "CORE One L"),
        ("MINI+", "MINI"), ("MK3S+", "MK3S"), ("MK3.5S", "MK3.5"), ("XL", "XL"), ("XL+", "XL+"), ("MK4", "MK4"), ("MK4S", "MK4S"),
    ])
    func names(typed: String, model: String) async throws {
        let library = try await Prusa.library
        for vendor in ["Prusa", "Prusa Research", nil] {
            let found = library.printers(vendor: vendor, model: typed)
            #expect(!found.isEmpty && Set(found.compactMap(\.model)) == [model], "\(typed) from \(vendor ?? "anyone")")
        }
    }

    @Test("A CORE One saved with 0.4 mm fits both nozzles, and starts as PrusaSlicer starts it")
    func savedCoreOne() async throws {
        let library = try await Prusa.library
        #expect(library.matchingPrinter(vendor: "Prusa", model: "CORE One", nozzleDiameter: 0.4) == nil, "two fit equally")
        let printer = try await Prusa.coreOne()
        #expect(library.defaultProcess(for: printer)?.name == "0.20mm BALANCED")
        #expect(library.defaultFilament(for: printer)?.name == "Prusament PLA")
        let settings = try await Prusa.engine.commonSettings(for: Prusa.configuration(printer))
        #expect(settings[.bedTemperature] == .number(60), "the warm sheet, not the cold one")
        #expect(settings[.nozzleTemperature] == .number(230))
        #expect(settings[.layerHeight] == .millimeters(0.2))
        #expect(settings[.supports] == nil || settings[.supports] == .choice("off"))
    }

    @Test("A saved Ender-3 Pro gets one answer, and starts as PrusaSlicer starts it")
    func savedEnder() async throws {
        let library = try await Prusa.library
        let printer = try #require(library.matchingPrinter(vendor: nil, model: "Ender-3 Pro", nozzleDiameter: 0.4))
        #expect(library.defaultProcess(for: printer)?.name == "0.16 mm OPTIMAL (0.4 mm nozzle)")
        #expect(library.defaultFilament(for: printer)?.name == "Generic PLA")
    }

    @Test("Asked for TPU, a CORE One gets PrusaSlicer's generic flexible filament")
    func flexible() async throws {
        #expect(try await Prusa.library.defaultFilament(for: Prusa.coreOne(), material: "TPU")?.name == "Generic FLEX")
    }

    @Test("Every printer's settings make a job that the engine takes")
    func everyPrintersSettings() async throws {
        let library = try await Prusa.library
        #expect(!library.printers.isEmpty)
        // A job rebuilds PrusaSlicer's settings from the text it's given; estimate() makes one.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, printer) in library.printers.enumerated() {
                if index >= 8 { try await group.next() }
                let process = try #require(library.processes(for: printer).last)
                let filament = try #require(library.filaments(for: printer).last)
                group.addTask {
                    let session = try SlicingSession(engine: Prusa.engine, plate: Plate(models: [Prusa.cube(10)]),
                                                     configuration: .init(printer: printer, process: process, filament: filament))
                    let estimate = try await session.estimate()
                    #expect(estimate.triangleCount == 12, "\(printer.name)")
                }
            }
            try await group.waitForAll()
        }
    }

    @Test("A choice is on a settings screen once, whatever it means in SlicerKit's words")
    func choicesOnce() async throws {
        let schema = try await Prusa.engine.settingsSchema
        #expect(schema.settings.count > 200)
        for setting in schema.settings {
            #expect(Set(setting.options.map(\.value)).count == setting.options.count, "\(setting.key)")
        }
        #expect(schema["support_material"]?.options.map(\.value) == ["none", "enforcers_only", "everywhere"])
        #expect(schema["post_process"] == nil, "no app on a phone runs scripts")
    }
}

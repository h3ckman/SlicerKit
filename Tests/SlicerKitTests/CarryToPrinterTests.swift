// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKit
import Testing

/// Moving a configuration to another slicer when the app says which printer it is there:
/// two of them fit equally, such as a plain and a high-flow nozzle of the same size.
@Suite("Carrying to a printer the app names")
struct CarryToPrinterTests {
    typealias Configuration = SlicingSession.Configuration

    /// One slicer's library: these printers, each with its own print settings and filament.
    static func library(_ engineID: String, printers: [String]) -> ProfileLibrary {
        let source = ProfileSource(engineID: engineID, folder: nil)
        return ProfileLibrary(
            source: source,
            printers: printers.map {
                PrinterProfile(id: $0, name: $0, vendor: "Acme", model: "Cube", nozzleDiameter: 0.4, source: source)
            },
            processes: printers.flatMap { printer in
                ["0.12mm", "0.20mm"].map {
                    ProcessProfile(id: "\(printer) \($0)", name: "\($0) for \(printer)", vendor: "Acme",
                                   compatiblePrinterIDs: [printer], source: source)
                }
            },
            filaments: printers.map {
                FilamentProfile(id: "\($0) PLA", name: "PLA for \($0)", vendor: "Acme", material: "PLA",
                                compatiblePrinterIDs: [$0], source: source)
            })
    }

    let old = Self.library("old", printers: ["Cube"])
    let new = Self.library("new", printers: ["Cube HF", "Cube plain"])

    func configuration() throws -> Configuration {
        let printer = try old.printer(named: "Cube")
        var configuration = Configuration(printer: printer,
                                          process: try old.process(named: "0.20mm for Cube", for: printer),
                                          filament: try old.filament(named: "PLA for Cube", for: printer))
        configuration.common[.infillDensity] = .percent(30)
        configuration.overrides["wall_loops"] = "4"
        configuration.labelsObjects = false
        configuration.maximumThreadCount = 2
        return configuration
    }

    @Test("It lands on the printer the app names, with the report the other call gives", arguments: ["Cube HF", "Cube plain"])
    func namedPrinter(name: String) throws {
        let configuration = try configuration()
        #expect(throws: ProfileLibrary.LookupError.notFound(kind: .printer, name: "Cube"), "two fit equally") {
            _ = try configuration.carried(to: new)
        }
        let picked = try new.printer(named: name)
        let (carried, report) = try configuration.carried(to: new, for: picked)
        #expect(carried.printer == picked)
        #expect(carried.process?.name == "0.20mm for \(name)")
        #expect(carried.filament?.name == "PLA for \(name)")
        #expect(carried.common == configuration.common)
        #expect(!carried.labelsObjects)
        #expect(carried.maximumThreadCount == 2)
        #expect(carried.overrides.isEmpty)
        #expect(report.droppedOverrides == ["wall_loops": "4"])
        #expect(report.substitutions == [
            .init(kind: .printer, from: "Cube", to: name),
            .init(kind: .process, from: "0.20mm for Cube", to: "0.20mm for \(name)"),
            .init(kind: .filament, from: "PLA for Cube", to: "PLA for \(name)"),
        ])
    }

    @Test("To another printer of the same slicer, the slicer's own settings come along")
    func sameLibrary() throws {
        let (first, _) = try configuration().carried(to: new, for: new.printer(named: "Cube HF"))
        var configuration = first
        configuration.overrides["fill_density"] = "20%"
        let (carried, report) = try configuration.carried(to: new, for: new.printer(named: "Cube plain"))
        #expect(carried.printer?.name == "Cube plain")
        #expect(carried.process?.name == "0.20mm for Cube plain")
        #expect(carried.overrides == ["fill_density": "20%"])
        #expect(report.droppedOverrides.isEmpty)
    }

    @Test("A printer that isn't in the library is refused")
    func foreignPrinter() throws {
        let configuration = try configuration()
        let foreign = try old.printer(named: "Cube")
        #expect(throws: ProfileLibrary.LookupError.notFound(kind: .printer, name: "Cube")) {
            _ = try configuration.carried(to: new, for: foreign)
        }
    }

    /// A printer whose profile names no print setting starts without one, until the person picks it.
    @Test("What isn't picked yet stays open, and the rest moves", arguments: [(true, false), (false, true), (false, false)])
    func partlyPicked(hasProcess: Bool, hasFilament: Bool) throws {
        var configuration = try configuration()
        if !hasProcess { configuration.process = nil }
        if !hasFilament { configuration.filament = nil }
        let (carried, report) = try configuration.carried(to: new, for: new.printer(named: "Cube HF"))
        #expect(carried.printer?.name == "Cube HF")
        #expect(carried.process?.name == (hasProcess ? "0.20mm for Cube HF" : nil))
        #expect(carried.filament?.name == (hasFilament ? "PLA for Cube HF" : nil))
        #expect(carried.common == configuration.common)
        #expect(report.droppedOverrides == ["wall_loops": "4"])
        #expect(report.substitutions.map(\.kind) == [.printer] + (hasProcess ? [.process] : []) + (hasFilament ? [.filament] : []))
    }

    @Test("The call that finds the printer itself does the same", arguments: [(true, false), (false, true), (false, false)])
    func partlyPickedWithoutAName(hasProcess: Bool, hasFilament: Bool) throws {
        var configuration = try configuration()
        if !hasProcess { configuration.process = nil }
        if !hasFilament { configuration.filament = nil }
        let one = Self.library("one", printers: ["Cube HF"])
        let (carried, report) = try configuration.carried(to: one)
        let (named, namedReport) = try configuration.carried(to: one, for: one.printer(named: "Cube HF"))
        #expect(carried.printer?.name == "Cube HF")
        #expect(carried == named)
        #expect(report == namedReport)
        #expect(throws: ProfileLibrary.LookupError.notFound(kind: .printer, name: "Cube"), "two fit equally") {
            _ = try configuration.carried(to: new)
        }
    }

    @Test("Without profiles there's no printer to change")
    func noProfiles() throws {
        var configuration = Configuration()
        configuration.common[.infillDensity] = .percent(30)
        for (carried, report) in [try configuration.carried(to: new, for: new.printer(named: "Cube HF")), try configuration.carried(to: new)] {
            #expect(carried == configuration)
            #expect(report.isLossless)
        }
    }
}

/// An app that sets the picked printer first, and carries what's left.
@Suite("Carrying after the printer was set")
struct CarryAfterPickingTests {
    @Test("The old slicer's own settings are dropped and listed")
    func droppedOverrides() throws {
        let new = CarryToPrinterTests.library("new", printers: ["Cube HF", "Cube plain"])
        var configuration = try CarryToPrinterTests().configuration()
        configuration.printer = try new.printer(named: "Cube plain")
        let (carried, report) = try configuration.carried(to: new)
        #expect(carried.printer?.name == "Cube plain")
        #expect(carried.process?.source == new.source)
        #expect(carried.overrides.isEmpty, "they name the old slicer's settings")
        #expect(report.droppedOverrides == ["wall_loops": "4"])
        #expect(report.substitutions.map(\.kind) == [.process, .filament])
    }
}

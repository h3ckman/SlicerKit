// SPDX-License-Identifier: AGPL-3.0-only
//
// Both slicers in one app, through the calls that every app makes. Both are on iOS and in its
// simulator; the Mac has only PrusaSlicer's.
#if os(iOS)
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitOrca
import SlicerKitPrusa
import Testing

@Suite("Two slicers in one app", .serialized)
struct EnginesTogetherTests {
    let orca: any SlicingEngine = OrcaSlicerEngine()
    let prusa: any SlicingEngine = PrusaSlicerEngine()

    private func start(_ library: ProfileLibrary, _ printer: PrinterProfile) throws -> SlicingSession.Configuration {
        SlicingSession.Configuration(printer: printer, process: try #require(library.defaultProcess(for: printer)),
                                     filament: try #require(library.defaultFilament(for: printer, material: "PLA")))
    }

    @Test("An Ender-3 Pro moved to the other slicer and back is the same printer")
    func enderThereAndBack() async throws {
        let (here, there) = try await (orca.bundledProfiles, prusa.bundledProfiles)
        let printer = try #require(here.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.4))
        var configuration = try start(here, printer)
        configuration.common[.infillDensity] = .percent(35)
        let (moved, _) = try configuration.carried(to: there)
        #expect(moved.printer?.model == "Ender-3 Pro")
        #expect(moved.printer?.source.engineID == "prusaslicer")
        let (back, _) = try moved.carried(to: here)
        #expect(back.printer == printer)
        #expect(back.common == configuration.common)
    }

    @Test("A CORE One moved to the other slicer and back is the same printer, with either nozzle")
    func coreOneThereAndBack() async throws {
        let (here, there) = try await (prusa.bundledProfiles, orca.bundledProfiles)
        let printers = here.printers(vendor: "Prusa", model: "CORE One").filter { $0.nozzleDiameter == 0.4 }
        #expect(printers.count == 2)
        for printer in printers {
            let configuration = try start(here, printer)
            // The person picks where several fit equally, as an app asks them to.
            let choices = there.printers(vendor: printer.vendor, model: try #require(printer.model)).filter { $0.nozzleDiameter == 0.4 }
            let (moved, _) = try configuration.carried(to: there, for: try #require(choices.first))
            #expect(moved.printer?.source.engineID == "orcaslicer")
            #expect(throws: ProfileLibrary.LookupError.self, "a plain and a high-flow nozzle fit") { _ = try moved.carried(to: here) }
            let (back, report) = try moved.carried(to: here, for: printer)
            #expect(back.printer == printer)
            #expect(report.substitutions.first?.to == printer.name)
        }
    }

    @Test("The same plate slices with each in turns, and the two don't mix")
    func inTurns() async throws {
        for engine in [orca, prusa, orca, prusa] {
            let library = try await engine.bundledProfiles
            let printer = try #require(library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.4))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
            let plate = Plate(models: [.init(mesh: .cube(size: 20), name: "cube")])
            let file = try await SlicingSession.slice(plate, with: engine, configuration: try start(library, printer), to: url)
            #expect(file.engine.id == engine.descriptor.id)
            let document = try await GCodeDocument(contentsOf: url)
            #expect(document.metadata.generator?.contains(engine.descriptor.name) == true)
            let report = try await GCodeGuard(configuration: .init(metadata: document.metadata)).check(contentsOf: url)
            #expect(report.isPassing, "\(engine.descriptor.name): \(report.failures)")
        }
    }
}
#endif

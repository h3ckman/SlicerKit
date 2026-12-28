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

    /// A folder of OrcaSlicer's profiles with these printers of one model, a print setting and a filament.
    private func orcaProfiles(for printers: [String], of model: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EnginesTogether-\(UUID().uuidString)")
        func list(_ kind: String, _ profiles: [[String: Any]]) throws -> [[String: String]] {
            let folder = root.appendingPathComponent("Prusa/\(kind)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try profiles.map { profile in
                let name = try #require(profile["name"] as? String)
                var profile = profile
                profile["type"] = kind
                profile["instantiation"] = "true"
                try JSONSerialization.data(withJSONObject: profile).write(to: folder.appendingPathComponent("\(name).json"))
                return ["name": name, "sub_path": "\(kind)/\(name).json"]
            }
        }
        let vendor: [String: Any] = [
            "name": "Prusa", "version": "01.00.00.00",
            "machine_list": try list("machine", printers.map {
                ["name": $0, "printer_model": model, "nozzle_diameter": ["0.4"],
                 "default_print_profile": "0.20mm Standard", "default_filament_profile": ["Generic PLA"]]
            }),
            "process_list": try list("process", [["name": "0.20mm Standard", "layer_height": "0.2", "compatible_printers": printers]]),
            "filament_list": try list("filament", [["name": "Generic PLA", "filament_type": ["PLA"], "compatible_printers": printers]]),
        ]
        try JSONSerialization.data(withJSONObject: vendor).write(to: root.appendingPathComponent("Prusa.json"))
        return root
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
        // OrcaSlicer's engine carries Creality's printers only, so its CORE One is one the person adds.
        let folder = try orcaProfiles(for: ["Prusa CORE One 0.4 nozzle", "Prusa CORE One HF 0.4 nozzle"], of: "Prusa CORE One")
        let (here, there) = try await (prusa.bundledProfiles, orca.profiles(contentsOf: folder))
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

// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
@testable import SlicerKit
import Testing

@Suite("Profile libraries")
struct ProfileLibraryTests {
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    /// A catalog shaped like the Orca engine's.
    let catalogJSON = """
        {"printers":[
           {"id":"Creality/Ender-3 Pro 0.4","name":"Ender-3 Pro 0.4","vendor":"Creality","model":"Ender-3 Pro","nozzle_diameter":0.4},
           {"id":"Creality/K1 0.4","name":"K1 0.4","vendor":"Creality","model":null,"nozzle_diameter":null}],
         "processes":[
           {"id":"Creality/0.20 Ender","name":"0.20 Ender","vendor":"Creality","compatible_printers":["Creality/Ender-3 Pro 0.4"]},
           {"id":"Creality/0.20 K1","name":"0.20 K1","vendor":"Creality","compatible_printers":["Creality/K1 0.4"]}],
         "filaments":[
           {"id":"Library/Generic PLA","name":"Generic PLA","vendor":"Library","compatible_printers":null}]}
        """

    func library() throws -> ProfileLibrary {
        let catalog = try ABIJSON.decode(CatalogDocument.self, from: catalogJSON)
        return ProfileLibrary(source: ProfileSource(engineID: "sktest", folder: nil), catalog: catalog)
    }

    @Test("A catalog decodes into printers, processes, and filaments")
    func decoding() throws {
        let library = try library()
        #expect(library.engineID == "sktest")
        #expect(library.printers.map(\.name) == ["Ender-3 Pro 0.4", "K1 0.4"])
        #expect(library.printers[0].model == "Ender-3 Pro")
        #expect(library.printers[0].nozzleDiameter == 0.4)
        #expect(library.printers[1].model == nil)
        #expect(library.filaments[0].compatiblePrinterIDs == nil)
    }

    @Test("Lookups follow compatibility; misses throw")
    func lookups() throws {
        let library = try library()
        let ender = try library.printer(named: "Ender-3 Pro 0.4")
        #expect(try library.printer(named: "Creality/K1 0.4").name == "K1 0.4", "ids work too")
        #expect(library.processes(for: ender).map(\.name) == ["0.20 Ender"])
        #expect(library.filaments(for: ender).map(\.name) == ["Generic PLA"])
        #expect(try library.process(named: "0.20 Ender", for: ender).id == "Creality/0.20 Ender")
        #expect(throws: ProfileLibrary.LookupError.notFound(kind: .process, name: "0.20 K1")) {
            _ = try library.process(named: "0.20 K1", for: ender)
        }
        #expect(throws: ProfileLibrary.LookupError.notFound(kind: .printer, name: "Prusa MK4")) {
            _ = try library.printer(named: "Prusa MK4")
        }
    }

    @Test("An engine without profile support says so")
    func unsupported() async throws {
        do {
            _ = try await engine.bundledProfiles
            Issue.record("the test engine has no profiles")
        } catch let error as SlicingSession.Error {
            guard case .engine(let message) = error else {
                Issue.record("expected an engine message, got \(error)")
                return
            }
            #expect(message.contains("load_profiles"))
        }
    }

    @Test("Sessions refuse profiles from another engine or mixed libraries")
    func mismatchedProfiles() throws {
        let fixture = try Fixture()
        let library = try library()
        let printer = try library.printer(named: "Ender-3 Pro 0.4")
        let process = try library.process(named: "0.20 Ender", for: printer)
        let filament = try library.filament(named: "Generic PLA", for: printer)

        var foreign = printer
        foreign.source = ProfileSource(engineID: "orcaslicer", folder: nil)
        for source in [foreign.source, ProfileSource(engineID: "sktest", folder: URL(fileURLWithPath: "/elsewhere"))] {
            var configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)
            configuration.printer?.source = source
            configuration.process?.source = source
            configuration.filament?.source = source == foreign.source ? source : printer.source
            #expect(throws: SlicingSession.Error.self) {
                _ = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
            }
        }
        var partial = SlicingSession.Configuration()
        partial.printer = printer
        #expect(throws: SlicingSession.Error.self) {
            _ = try SlicingSession(engine: engine, plate: fixture.plate, configuration: partial)
        }
    }
}

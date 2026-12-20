// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
@_spi(Testing) import SlicerKit
import Testing

/// Plates (files, meshes, transforms, copies), estimates, the other requests, memory
/// pressure, and error text, against the test engine.
@Suite("Plates, estimates, and requests")
struct PlateAndRequestTests {
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    @Test("An in-memory mesh slices like a file")
    func mesh() async throws {
        let fixture = try Fixture()
        let plate = Plate(models: [Plate.Model(mesh: .cube(size: 20), name: "Cube")])
        let file = try await SlicingSession.slice(plate, with: engine, configuration: .init(),
                                                  to: fixture.folder.appendingPathComponent("mesh.gcode"))
        #expect(file.layerCount == 100)
        #expect(Plate.Mesh.cube(size: 20).triangleCount == 12)
    }

    @Test("Copies become instances: twice the filament, one set of layers")
    func copies() async throws {
        let fixture = try Fixture()
        let one = try await SlicingSession.slice(fixture.plate, with: engine, configuration: .init(),
                                                 to: fixture.folder.appendingPathComponent("one.gcode"))
        let plate = Plate(models: [Plate.Model(url: fixture.model, copies: 2)])
        let two = try await SlicingSession.slice(plate, with: engine, configuration: .init(),
                                                 to: fixture.folder.appendingPathComponent("two.gcode"))
        #expect(two.layerCount == one.layerCount)
        #expect(abs(two.estimate.filamentMillimeters - 2 * one.estimate.filamentMillimeters) < 0.1)
    }

    @Test("A transform that moves a model off the bed fails with outsideBuildVolume naming it")
    func outsideBuildVolume() async throws {
        let fixture = try Fixture()
        let plate = Plate(models: [
            Plate.Model(url: fixture.model, name: "Stays"),
            Plate.Model(url: fixture.model, name: "Wanders", transform: .init(translation: [500, 0, 0])),
        ])
        await #expect(throws: SlicingSession.Error.outsideBuildVolume(object: "Wanders")) {
            _ = try await SlicingSession.slice(plate, with: engine, configuration: .init(),
                                               to: fixture.folder.appendingPathComponent("off.gcode"))
        }
    }

    /// The test engine without OBJ input or thumbnails.
    struct STLOnlyEngine: SlicingEngine {
        let nativeEngine: NativeEngine
        var descriptor: EngineDescriptor {
            var descriptor = nativeEngine.descriptor
            descriptor.capabilities.subtract([.objInput, .threeMFInput, .thumbnails])
            return descriptor
        }
        var availability: EngineAvailability { nativeEngine.availability }
    }

    @Test("A plate the engine can't read is refused up front")
    func unsupportedInput() throws {
        let fixture = try Fixture()
        let engine = STLOnlyEngine(nativeEngine: engine)
        let obj = fixture.folder.appendingPathComponent("model.obj")
        #expect(throws: SlicingSession.Error.unsupported(.objInput)) {
            _ = try SlicingSession(engine: engine, plate: Plate(modelsAt: [obj]), configuration: .init())
        }
        var configuration = SlicingSession.Configuration()
        configuration.thumbnails = [.init(width: 96, height: 96, format: .png)]
        #expect(throws: SlicingSession.Error.unsupported(.thumbnails)) {
            _ = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
        }
    }

    @Test("estimate() counts triangles and instances and predicts peak memory")
    func estimate() async throws {
        let fixture = try Fixture(triangles: 12)
        let plate = Plate(models: [
            Plate.Model(url: fixture.model, copies: 3),
            Plate.Model(mesh: .cube(size: 10), name: "Small"),
        ])
        let session = try SlicingSession(engine: engine, plate: plate, configuration: .init())
        let estimate = try await session.estimate()
        #expect(estimate.triangleCount == 24)
        #expect(estimate.objectCount == 4)
        #expect(estimate.peakMemory > 4 << 20)
        #expect(estimate.isFromEngine)
        if let available = estimate.availableMemory {
            #expect(estimate.fitsInMemory == (estimate.peakMemory <= available))
        } else {
            #expect(estimate.fitsInMemory)
        }
        #expect(!session.isProcessing)
    }

    @Test("A preview request returns the parsed G-code")
    func preview() async throws {
        let fixture = try Fixture()
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init())
        try session.process(requests: [.preview])
        var document: GCodeDocument?
        for try await output in session.outputs {
            if case .requestComplete(.preview, .preview(let result)) = output { document = result }
            if case .requestError(_, let error) = output { throw error }
            if case .processingComplete = output { break }
        }
        let parsed = try #require(document)
        #expect(parsed.layers.count == 100)
        #expect(parsed.metadata.generator?.contains("SKTestEngine") == true)
    }

    @Test("A preview after a G-code request parses that file")
    func previewAfterGCode() async throws {
        let fixture = try Fixture()
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init())
        let url = fixture.folder.appendingPathComponent("p.gcode")
        try session.process(requests: [.gcode(to: url), .preview])
        var kinds: [String] = []
        for try await output in session.outputs {
            if case .requestComplete(let request, _) = output { kinds.append("\(request)") }
            if case .processingComplete = output { break }
        }
        #expect(kinds.count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path).sorted() == ["cube_20mm.stl", "p.gcode"])
    }

    @Test("Memory pressure cancels the slice with insufficientMemory")
    func memoryPressure() async throws {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_layer_delay_ms"] = "100"  // ten seconds uncancelled, as in SlicingSessionTests.cancel()
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("m.gcode"))])
        var events: [SlicingSession.Output] = []
        for try await output in session.outputs {
            events.append(output)
            if case .requestProgress(_, let fraction) = output, fraction > 0, events.count < 5 {
                session.simulateMemoryPressure()
            }
            if case .processingCancelled = output { break }
            if case .processingComplete = output { break }
        }
        let errors = events.compactMap { if case .requestError(_, let error) = $0 { error } else { nil } }
        guard case .insufficientMemory? = errors.first as? SlicingSession.Error else {
            Issue.record("expected insufficientMemory, got \(errors)")
            return
        }
        guard case .processingCancelled? = events.last else {
            Issue.record("expected processingCancelled last")
            return
        }
    }

    @Test("Errors and stages have localized text and recovery suggestions")
    func localizedText() {
        let errors: [SlicingSession.Error] = [
            .engineUnavailable(.missingResources), .unsupported(.meshInput), .unsupportedSetting(.supports),
            .unreadableModel(URL(fileURLWithPath: "/tmp/x.stl")), .emptyPlate, .outsideBuildVolume(object: "Cube"),
            .unknownSetting("foo"), .invalidSetting("bar", reason: "too big"),
            .insufficientMemory(estimated: 3 << 30, available: 1 << 30), .pathConflict(objects: ["A", "B"], height: 2),
            .alreadyProcessing, .engine(message: "boom"),
        ]
        for error in errors {
            #expect(error.errorDescription?.isEmpty == false, "\(error)")
            #expect(error.errorDescription?.contains("%") == false, "\(error)")
        }
        #expect(SlicingSession.Error.outsideBuildVolume(object: "Cube").errorDescription == "Cube is outside the printer’s build volume.")
        #expect(SlicingSession.Error.insufficientMemory(estimated: 3 << 30, available: 1 << 30).recoverySuggestion?.isEmpty == false)
        #expect(SlicingSession.Stage.perimeters.localizedName == "Walls")
        #expect(SlicingSession.Stage(rawValue: "mystery").localizedName == "mystery")
    }

    @Test("SHA-256 matches the standard test vectors")
    func sha256() {
        #expect(SHA256Digest.hex(of: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256Digest.hex(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256Digest.hex(of: Data(String(repeating: "a", count: 1_000).utf8))
                == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }
}

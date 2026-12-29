// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKit
import SlicerKitABI
import Testing

/// SlicerKit's Swift API end to end against SKTestEngine, the way an app uses an engine.
@Suite("SlicingSession with the test engine")
struct SlicingSessionTests {
    /// What an engine package's adapter does: hand SlicerKit the binary's entry point.
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    @Test("The engine is available and describes itself")
    func descriptor() {
        #expect(engine.availability == .available)
        #expect(engine.descriptor.id == "sktest")
        #expect(engine.descriptor.name == "SlicerKit Test Engine")
        #expect(engine.descriptor.version == "1.0.0")
        #expect(engine.descriptor.revision == 1)
        #expect(engine.descriptor.capabilities.isSuperset(of: [.cancel, .progress, .stlInput]))
        #expect(engine.descriptor.capabilities.isSuperset(of: [.estimate, .meshInput]))
    }

    @Test("An entry point without a version-1 table makes the engine unavailable")
    func abiMismatch() throws {
        let missing = NativeEngine(entryPoint: { _ in nil }, resources: .main)
        #expect(missing.availability == .unavailable(.abiMismatch(engine: 0, supported: 1...1)))
        #expect(missing.descriptor.id.isEmpty)
        let plate = try Fixture().plate
        #expect(throws: SlicingSession.Error.engineUnavailable(.abiMismatch(engine: 0, supported: 1...1))) {
            _ = try SlicingSession(engine: missing, plate: plate, configuration: .init())
        }
    }

    @Test("Slicing a cube writes G-code and reports progress, then completes")
    func sliceCube() async throws {
        let fixture = try Fixture()
        let output = fixture.folder.appendingPathComponent("cube.gcode")
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init())
        try session.process(requests: [.gcode(to: output)])

        let events = try await collect(session)
        let fractions = events.compactMap { if case .requestProgress(_, let f) = $0 { f } else { nil } }
        #expect(fractions.first == 0)
        #expect(fractions.last == 1)
        #expect(fractions == fractions.sorted(), "progress is monotonic")
        let stages = events.compactMap { if case .requestProgressInfo(_, let info) = $0 { info.stage } else { nil } }
        #expect(stages == [.prepare, .gcode])

        guard case .requestComplete(.gcode(to: output), .gcode(let file))? = events.dropLast().last else {
            Issue.record("expected a completed G-code request, got \(events.suffix(2))")
            return
        }
        guard case .processingComplete? = events.last else {
            Issue.record("expected processingComplete last")
            return
        }
        #expect(!session.isProcessing)
        #expect(session.progress.completedUnitCount == session.progress.totalUnitCount)
        #expect(file.url == output)
        #expect(file.layerCount == 100)
        #expect(file.engine == engine.descriptor)
        #expect(file.warnings.isEmpty)
        #expect(file.estimate.duration > .seconds(60))
        #expect(file.estimate.filamentMillimeters > 0)
        #expect(file.estimate.filamentGrams > 0)

        // The output parses with GCodeKit (re-exported by SlicerKit) and agrees with the engine.
        let document = try await GCodeDocument(contentsOf: output)
        #expect(document.layers.count == file.layerCount)
        #expect(document.metadata.layerCount == file.layerCount)
        #expect(document.metadata.layerHeight == 0.2)
        let filament = try #require(document.metadata.filamentMillimeters)
        #expect(abs(filament - file.estimate.filamentMillimeters) < 0.01)
        let extruded = document.moves.reduce(0.0) { $0 + Double($1.extrusion) }
        #expect(abs(extruded - file.estimate.filamentMillimeters) < 0.01)
    }

    /// The test engine, repeating a report while it works, as PrusaSlicer's does. Never changed once made.
    nonisolated(unsafe) private static let repeating: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_run = { job, progress, log, context in
            for (fraction, stage) in [(0, "prepare"), (0.5, "prepare"), (0.5, "gcode"), (0.5, "gcode"), (0.9, "gcode"), (0.9, "gcode"), (1, "gcode")] {
                progress?(context, fraction, stage)
            }
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_run(job, nil, log, nil)
        }
        return OpaquePointer(table)
    }()

    @Test("An app hears of progress only when there is some, once for each request")
    func repeatedProgress() async throws {
        let fixture = try Fixture()
        let session = try SlicingSession(engine: NativeEngine(entryPoint: { _ in SlicingSessionTests.repeating }, resources: .main),
                                         plate: fixture.plate, configuration: .init())
        let requests = ["first", "second"].map { SlicingSession.Request.gcode(to: fixture.folder.appendingPathComponent("\($0).gcode")) }
        try session.process(requests: requests)
        let events = try await collect(session)
        for request in requests {
            let fractions = events.compactMap { if case .requestProgress(request, let fraction) = $0 { fraction } else { nil } }
            #expect(fractions == [0, 0.5, 0.9, 1])
        }
        let stages = events.compactMap { if case .requestProgressInfo(_, let info) = $0 { info.stage } else { nil } }
        #expect(stages == [.prepare, .gcode, .prepare, .gcode], "a stage that begins without progress is still told")
    }

    @Test("The same inputs give byte-identical G-code")
    func deterministic() async throws {
        let fixture = try Fixture()
        let first = fixture.folder.appendingPathComponent("first.gcode")
        let second = fixture.folder.appendingPathComponent("second.gcode")
        _ = try await SlicingSession.slice(fixture.plate, with: engine, configuration: .init(), to: first)
        _ = try await SlicingSession.slice(fixture.plate, with: engine, configuration: .init(), to: second)
        #expect(try Data(contentsOf: first) == Data(contentsOf: second))
    }

    @Test("Overrides reach the engine as its configuration")
    func overrides() async throws {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["layer_height"] = "0.25"
        let file = try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration,
                                                  to: fixture.folder.appendingPathComponent("coarse.gcode"))
        #expect(file.layerCount == 80)
    }

    @Test("Several requests in one call each complete, in order")
    func severalRequests() async throws {
        let fixture = try Fixture()
        let urls = (1...2).map { fixture.folder.appendingPathComponent("plate-\($0).gcode") }
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init())
        try session.process(requests: urls.map { .gcode(to: $0) })
        let completed = try await collect(session).compactMap {
            if case .requestComplete(.gcode(let url), _) = $0 { url } else { nil }
        }
        #expect(completed == urls)
    }

    @Test("A session can process again after it completes")
    func processAgain() async throws {
        let fixture = try Fixture()
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init())
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("a.gcode"))])
        var iterator = session.outputs.makeAsyncIterator()
        while let output = try await iterator.next() {
            if case .processingComplete = output { break }
        }
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("b.gcode"))])
        var completed = false
        while let output = try await iterator.next() {
            if case .requestComplete = output { completed = true }
            if case .processingComplete = output { break }
        }
        #expect(completed)
    }

    @Test("cancel() stops the engine quickly and removes the partial file")
    func cancel() async throws {
        let fixture = try Fixture()
        let output = fixture.folder.appendingPathComponent("cancelled.gcode")
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: Self.slowConfiguration)
        try session.process(requests: [.gcode(to: output)])

        var cancelledAt: ContinuousClock.Instant?
        var events: [SlicingSession.Output] = []
        for try await event in session.outputs {
            events.append(event)
            if case .requestProgress(_, let fraction) = event, fraction > 0, cancelledAt == nil {
                cancelledAt = .now
                session.cancel()
            }
            if case .processingCancelled = event { break }
            if case .processingComplete = event { break }
        }
        let latency = ContinuousClock.now - (try #require(cancelledAt))
        #expect(latency < .milliseconds(500), "engines.md: cancel returns within 500 ms")
        #expect(events.last.map { if case .processingCancelled = $0 { true } else { false } } == true)
        #expect(!events.contains { if case .requestComplete = $0 { true } else { false } })
        #expect(!session.isProcessing)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("Cancelling the task cancels the one-call slice")
    func taskCancellation() async throws {
        let fixture = try Fixture()
        let task = Task { [engine] in
            try await SlicingSession.slice(fixture.plate, with: engine, configuration: Self.slowConfiguration,
                                           to: fixture.folder.appendingPathComponent("task.gcode"))
        }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("A second process call while one runs throws alreadyProcessing")
    func alreadyProcessing() async throws {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_layer_delay_ms"] = "20"
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
        let output = fixture.folder.appendingPathComponent("busy.gcode")
        try session.process(requests: [.gcode(to: output)])
        #expect(session.isProcessing)
        #expect(throws: SlicingSession.Error.alreadyProcessing) {
            try session.process(requests: [.gcode(to: output)])
        }
        session.cancel()
        _ = try await collect(session)
    }

    @Test("An empty plate is rejected before the engine runs")
    func emptyPlate() {
        #expect(throws: SlicingSession.Error.emptyPlate) {
            _ = try SlicingSession(engine: engine, plate: Plate(models: []), configuration: .init())
        }
    }

    @Test("Engine failures arrive as request errors, mapped to SlicingSession.Error")
    func engineErrors() async throws {
        let fixture = try Fixture()
        let missing = fixture.folder.appendingPathComponent("missing.stl")
        let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [missing]), configuration: .init())
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("x.gcode"))])
        let errors = try await collect(session).compactMap { if case .requestError(_, let e) = $0 { e } else { nil } }
        #expect(errors.count == 1)
        #expect(errors.first as? SlicingSession.Error == .unreadableModel(missing))

        var configuration = SlicingSession.Configuration()
        configuration.overrides["layer_height"] = "thick"
        await #expect {
            try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration,
                                           to: fixture.folder.appendingPathComponent("y.gcode"))
        } throws: { error in
            guard case .invalidSetting(let key, let reason)? = error as? SlicingSession.Error else { return false }
            return key == "layer_height" && reason.contains("thick")
        }
    }

    @Test("An engine's error detail (ABI 1.1) arrives as unprintable: what, where, and which objects")
    func errorDetail() async throws {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_fail_layer"] = "3"
        let name = fixture.plate.models[0].name
        let problem = SlicingSession.Problem(code: "sktest_fail_layer",
                                             message: "\(name): layer 3 can't be printed (sktest_fail_layer)",
                                             objects: [name], height: 0.6, setting: "sktest_fail_layer")
        await #expect(throws: SlicingSession.Error.unprintable(problem)) {
            try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration,
                                           to: fixture.folder.appendingPathComponent("z.gcode"))
        }
        let error = SlicingSession.Error.unprintable(problem)
        #expect(error.errorDescription == problem.message)
        #expect(error.failureReason == "The problem is at 0.6 mm.")
        #expect(SlicingSession.Error.unprintable(.init(code: "empty_first_layer", message: "x")).recoverySuggestion != nil)
    }

    // MARK: Helpers

    /// A slice that takes over three minutes unless it's cancelled, so that it can't finish before
    /// the cancel lands, however long a busy machine keeps the test waiting for a thread. The test
    /// engine looks for a cancel before each of the 2,000 layers, so a cancelled one ends in 0.1 seconds.
    private static var slowConfiguration: SlicingSession.Configuration {
        var configuration = SlicingSession.Configuration()
        configuration.overrides["layer_height"] = "0.01"
        configuration.overrides["sktest_layer_delay_ms"] = "100"
        return configuration
    }

    /// Reads outputs until processing ends.
    private func collect(_ session: SlicingSession) async throws -> [SlicingSession.Output] {
        var events: [SlicingSession.Output] = []
        for try await output in session.outputs {
            events.append(output)
            switch output {
            case .processingComplete, .processingCancelled: return events
            default: continue
            }
        }
        return events
    }
}

/// A temporary folder with a model file in it. The test engine only reads the model's
/// triangle count; it always "slices" a 20 mm cube.
struct Fixture {
    let folder: URL
    let model: URL
    var plate: Plate { Plate(modelsAt: [model]) }

    init(triangles: Int = 0) throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlicerKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model = folder.appendingPathComponent("cube_20mm.stl")
        let facet = "facet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\n"
        let text = "solid cube_20mm\n" + String(repeating: facet, count: triangles) + "endsolid cube_20mm\n"
        try Data(text.utf8).write(to: model)
    }
}

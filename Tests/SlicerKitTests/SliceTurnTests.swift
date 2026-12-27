// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKit
import SlicerKitABI
import Testing

/// A phone hasn't the memory for two slices at once, whichever slicers they're for: one engine's
/// job waits until the other's is done. Two engines here are two of the test engine, which has no
/// lock of its own.
@Suite("One slice at a time, whichever slicer")
struct SliceTurnTests {
    let first = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)
    let second = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    /// A slice of 100 layers, each this many milliseconds long.
    func session(_ engine: NativeEngine, layerMilliseconds: Int) throws -> SlicingSession {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_layer_delay_ms"] = "\(layerMilliseconds)"
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("cube.gcode"))])
        return session
    }

    /// Waits until the session's job reports its first layers.
    func started(_ session: SlicingSession) async throws {
        while session.progress.completedUnitCount == 0 { try await Task.sleep(for: .milliseconds(2)) }
    }

    /// Whether the session's work ended by a cancel. `onStart` runs at its job's first layers.
    func isCancelled(_ session: SlicingSession, onStart: () -> Void = {}) async throws -> Bool {
        var hasStarted = false
        for try await output in session.outputs {
            switch output {
            case .requestProgress(_, let fraction) where fraction > 0 && !hasStarted:
                hasStarted = true
                onStart()
            case .requestError(_, let error): throw error
            case .processingComplete: return false
            case .processingCancelled: return true
            default: continue
            }
        }
        throw CancellationError()
    }

    @Test("A job for one slicer waits while the other works")
    func waits() async throws {
        let running = try session(first, layerMilliseconds: 5)
        try await started(running)
        let waiting = try session(second, layerMilliseconds: 0)
        var progressOfTheFirst = 0.0
        #expect(try await !isCancelled(waiting) { progressOfTheFirst = running.progress.fractionCompleted })
        #expect(progressOfTheFirst == 1, "how far the first was when the second began")
        #expect(try await !isCancelled(running))
    }

    /// The jobs that ``watched`` made and destroyed, in order. A C function can't hold a list of its own.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var events: [String] = []

    /// The test engine, with a `job_create` and a `job_destroy` that write down each call. Never changed once made.
    nonisolated(unsafe) private static let watched: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_create = { engine, json, job in
            SliceTurnTests.lock.withLock { SliceTurnTests.events.append("create") }
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_create(engine, json, job)
        }
        table.pointee.job_destroy = { job in
            sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_destroy(job)
            SliceTurnTests.lock.withLock { SliceTurnTests.events.append("destroy") }
        }
        return OpaquePointer(table)
    }()

    @Test("A waiting job holds no memory: it's made once the one before it is gone")
    func madeInItsTurn() async throws {
        let engines = (0..<3).map { _ in NativeEngine(entryPoint: { _ in SliceTurnTests.watched }, resources: .main) }
        let sessions = try engines.map { try session($0, layerMilliseconds: 1) }
        for session in sessions { #expect(try await !isCancelled(session)) }
        #expect(Self.lock.withLock { Self.events } == ["create", "destroy", "create", "destroy", "create", "destroy"])
    }

    @Test("A waiting job can be cancelled, and the running one goes on")
    func cancelWhileWaiting() async throws {
        let running = try session(first, layerMilliseconds: 20)
        try await started(running)
        let waiting = try session(second, layerMilliseconds: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(waiting.isProcessing, "it's waiting")
        waiting.cancel()
        #expect(try await isCancelled(waiting))
        #expect(running.isProcessing, "it ended without waiting for the running one")
        running.cancel()
        #expect(try await isCancelled(running))
    }

    @Test("An estimate doesn't wait for another slicer's job")
    func estimate() async throws {
        let running = try session(first, layerMilliseconds: 20)
        try await started(running)
        let other = try SlicingSession(engine: second, plate: Fixture(triangles: 12).plate, configuration: .init())
        #expect(try await other.estimate().triangleCount == 12)
        #expect(running.isProcessing)
        running.cancel()
        #expect(try await isCancelled(running))
    }
}

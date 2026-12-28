// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation
import SKTestEngine
@testable import SlicerKit
import SlicerKitABI
import Testing

/// A phone hasn't the memory for two slices at once, whichever slicers they're for: one engine's
/// job waits until the other's is done. Two engines here are two of the test engine, which has no
/// lock of its own. One test at a time, because C functions can't hold a list or a gate of their own.
@Suite("One slice at a time, whichever slicer", .serialized)
struct SliceTurnTests {
    let second = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    /// A slice that has begun, and lasts until ``letGo()``. Throws when it ends before it begins, or
    /// the test does, and lets it go then.
    func heldSession(entryPoint: NativeEngine.EntryPoint = { _ in SliceTurnTests.held }) async throws -> SlicingSession {
        Self.lock.withLock { Self.gate = DispatchSemaphore(value: 0) }
        let running = try session(NativeEngine(entryPoint: entryPoint, resources: .main))
        do {
            // A job that ended is all done, also when it failed.
            while running.progress.fractionCompleted == 0 || running.progress.fractionCompleted == 1 {
                guard running.isProcessing else {
                    _ = try await isCancelled(running)      // throws what it failed with
                    throw CancellationError()
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            try Task.checkCancellation()
            return running
        } catch {
            running.cancel()
            letGo()
            throw error
        }
    }

    func letGo() { _ = Self.lock.withLock { Self.gate }.signal() }

    func session(_ engine: NativeEngine) throws -> SlicingSession {
        let fixture = try Fixture()
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init())
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("cube.gcode"))])
        return session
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

    /// The test engine, with a `job_run` that fails at once. Never changed once made.
    nonisolated(unsafe) private static let failing: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_run = { _, _, _, _ in SK_ERR_INTERNAL }
        return OpaquePointer(table)
    }()

    @Test("Waiting for a slice to begin ends when it fails", .timeLimit(.minutes(1)))
    func heldSessionThatFails() async throws {
        await #expect(throws: SlicingSession.Error.self) { _ = try await heldSession { _ in SliceTurnTests.failing } }
        #expect(try await !isCancelled(session(second)))
    }

    @Test("Waiting for a slice to begin ends with the test, and the slice does too", .timeLimit(.minutes(1)))
    func heldSessionInACancelledTest() async throws {
        let test = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await heldSession()
        }
        await #expect(throws: CancellationError.self) { try await test.value }
        #expect(try await !isCancelled(session(second)), "the next slice gets its turn")
    }

    @Test("A job for one slicer waits while the other works")
    func waits() async throws {
        let running = try await heldSession()
        defer { letGo() }
        let waiting = try session(second)
        try await Task.sleep(for: .milliseconds(100))
        #expect(waiting.progress.completedUnitCount == 0, "it began beside the first")
        letGo()
        var progressOfTheFirst = 0.0
        #expect(try await !isCancelled(waiting) { progressOfTheFirst = running.progress.fractionCompleted })
        #expect(progressOfTheFirst == 1, "how far the first was when the second began")
        #expect(try await !isCancelled(running))
    }

    @Test("A slice that waits for its turn isn't cancelled for the memory of the one that runs")
    func waitsWithLittleMemory() async throws {
        let running = try await heldSession()
        defer { letGo() }
        let memory = MemoryLimitTests.Memory(MemoryLimitMonitor.floor - 1)
        let fixture = try Fixture()
        let waiting = try SlicingSession(engine: second, plate: fixture.plate, configuration: .init(),
                                         memoryReading: { memory.read() })
        try waiting.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("cube.gcode"))])
        try await Task.sleep(for: .milliseconds(200))
        #expect(waiting.isProcessing, "it waits")
        memory.available = 4 << 30      // the first slice's memory is free again
        letGo()
        #expect(try await !isCancelled(waiting))
        #expect(memory.readCount > 0, "it's watched once it runs")
        #expect(try await !isCancelled(running))
    }

    private static let lock = NSLock()
    /// What the job of ``held`` waits for.
    nonisolated(unsafe) private static var gate = DispatchSemaphore(value: 0)

    /// The test engine, with a `job_run` that reports a first step and then waits for ``gate``. Never changed once made.
    nonisolated(unsafe) private static let held: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_run = { job, progress, log, context in
            progress?(context, 0.01, "held")
            SliceTurnTests.lock.withLock { SliceTurnTests.gate }.wait()
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_run(job, progress, log, context)
        }
        return OpaquePointer(table)
    }()

    /// The jobs that ``watched`` made and destroyed, in order.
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
        let sessions = try engines.map { try session($0) }
        for session in sessions { #expect(try await !isCancelled(session)) }
        #expect(Self.lock.withLock { Self.events } == ["create", "destroy", "create", "destroy", "create", "destroy"])
    }

    @Test("A waiting job can be cancelled, and the running one goes on")
    func cancelWhileWaiting() async throws {
        let running = try await heldSession()
        defer { letGo() }
        let waiting = try session(second)
        try await Task.sleep(for: .milliseconds(100))
        #expect(waiting.isProcessing, "it's waiting")
        waiting.cancel()
        #expect(try await isCancelled(waiting))
        #expect(running.isProcessing, "it ended without waiting for the running one")
        running.cancel()
        letGo()
        #expect(try await isCancelled(running))
    }

    @Test("An estimate doesn't wait for another slicer's job")
    func estimate() async throws {
        let running = try await heldSession()
        defer { letGo() }
        let other = try SlicingSession(engine: second, plate: Fixture(triangles: 12).plate, configuration: .init())
        #expect(try await other.estimate().triangleCount == 12)
        #expect(running.isProcessing)
        running.cancel()
        letGo()
        #expect(try await isCancelled(running))
    }
}

// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation
import SKTestEngine
@testable import SlicerKit
import SlicerKitABI
import Testing

/// iOS ends an app that uses more memory than it may, also when the device has memory left. A
/// slice is cancelled before that. The readings here are made up; the Mac has none.
@Suite("The app's own memory limit", .timeLimit(.minutes(1)))
struct MemoryLimitTests {
    /// What the app may still use: a value that a test changes, and how often it was asked for.
    final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int64?
        private var reads = 0

        init(_ value: Int64?) { self.value = value }

        var available: Int64? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }

        var readCount: Int { lock.withLock { reads } }

        func read() -> Int64? {
            lock.withLock {
                reads += 1
                return value
            }
        }
    }

    private static let plenty: Int64 = 4 << 30

    /// A slice of a hundred layers, with a delay in milliseconds for each.
    private func session(_ memory: Memory, layerDelay: Int = 0, engine: NativeEngine? = nil) throws -> SlicingSession {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_layer_delay_ms"] = "\(layerDelay)"
        let engine = engine ?? NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration,
                                         memoryReading: { memory.read() })
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("limit.gcode"))])
        return session
    }

    /// How the session's work ended. `onStart` runs at the job's first layers.
    private func outcome(_ session: SlicingSession, onStart: () -> Void = {}) async throws
        -> (error: SlicingSession.Error?, isCancelled: Bool) {
        var error: SlicingSession.Error?
        var hasStarted = false
        for try await output in session.outputs {
            switch output {
            case .requestProgress(_, let fraction) where fraction > 0 && !hasStarted:
                hasStarted = true
                onStart()
            case .requestError(_, let thrown): error = thrown as? SlicingSession.Error
            case .processingComplete: return (error, false)
            case .processingCancelled: return (error, true)
            default: continue
            }
        }
        throw CancellationError()
    }

    /// Ten seconds uncancelled, as in SlicingSessionTests.cancel().
    private static let slow = 100

    @Test("A slice is cancelled when the app has almost used up its limit, or is over it", arguments: [
        MemoryLimitMonitor.floor - 1, 1, 0,
    ])
    func belowTheFloor(available: Int64) async throws {
        let memory = Memory(Self.plenty)
        let session = try session(memory, layerDelay: Self.slow)
        let outcome = try await outcome(session) { memory.available = available }
        guard case .insufficientMemory = outcome.error else {
            Issue.record("expected insufficientMemory, got \(String(describing: outcome.error))")
            return
        }
        #expect(outcome.isCancelled)
        #expect(!session.isProcessing)
    }

    @Test("A slice that has no room from the start doesn't begin")
    func belowTheFloorFromTheStart() async throws {
        let session = try session(Memory(MemoryLimitMonitor.floor - 1), layerDelay: Self.slow)
        var hasStarted = false
        let outcome = try await outcome(session) { hasStarted = true }
        guard case .insufficientMemory = outcome.error else {
            Issue.record("expected insufficientMemory, got \(String(describing: outcome.error))")
            return
        }
        #expect(!hasStarted)
    }

    @Test("At the floor or above it, a slice goes on", arguments: [MemoryLimitMonitor.floor, plenty])
    func aboveTheFloor(available: Int64) async throws {
        let memory = Memory(Self.plenty)
        let outcome = try await outcome(session(memory, layerDelay: 3)) { memory.available = available }
        #expect(outcome == (nil, false))
        #expect(memory.readCount > 2, "it's asked for again while the slice runs")
    }

    @Test("Zero from the start says nothing: the process isn't an app")
    func notAnApp() async throws {
        #expect(try await outcome(session(Memory(0), layerDelay: 2)) == (nil, false))
    }

    @Test("Where the system gives no number, a slice runs as before, and nothing asks again")
    func noReading() async throws {
        let memory = Memory(nil)
        #expect(try await outcome(session(memory, layerDelay: 3)) == (nil, false))
        #expect(memory.readCount == 1)
    }

    // MARK: When it's watched

    /// Whether anything still asks for a reading.
    private func isWatched(_ memory: Memory) async throws -> Bool {
        let before = memory.readCount
        try await Task.sleep(for: .milliseconds(300))
        return memory.readCount > before
    }

    @Test("Nothing watches once the slice is done")
    func stopsWithTheSlice() async throws {
        let memory = Memory(Self.plenty)
        let session = try session(memory, layerDelay: 2)
        #expect(try await !outcome(session).isCancelled)
        #expect(memory.readCount > 0)
        #expect(try await !isWatched(memory))
    }

    @Test("Nor after a cancel")
    func stopsWithACancel() async throws {
        let memory = Memory(Self.plenty)
        let session = try session(memory, layerDelay: Self.slow)
        let outcome = try await outcome(session) { session.cancel() }
        #expect(outcome == (nil, true))
        #expect(memory.readCount > 0)
        #expect(try await !isWatched(memory))
    }

    /// The test engine, with a `job_run` that fails at once. Never changed once made.
    nonisolated(unsafe) private static let failing: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_run = { _, _, _, _ in SK_ERR_INTERNAL }
        return OpaquePointer(table)
    }()

    @Test("Nor after an error")
    func stopsWithAnError() async throws {
        let memory = Memory(Self.plenty)
        let session = try session(memory, engine: NativeEngine(entryPoint: { _ in MemoryLimitTests.failing }, resources: .main))
        #expect(try await outcome(session).error != nil)
        #expect(memory.readCount > 0)
        #expect(try await !isWatched(memory))
    }

    @Test("Nor once a session that was let go is done")
    func stopsWithALostSession() async throws {
        let memory = Memory(Self.plenty)
        var session: SlicingSession? = try session(memory, layerDelay: 2)
        let outputs = try #require(session).outputs
        session = nil
        for try await _ in outputs {}       // ends when the session's state is gone
        #expect(memory.readCount > 0)
        #expect(try await !isWatched(memory))
    }

    // MARK: What a person reads

    @Test("The reason compares the estimate with what there was, not with what's free after the cancel")
    func reason() async throws {
        let memory = Memory(Self.plenty)
        let session = try session(memory, layerDelay: Self.slow)
        let outcome = try await outcome(session) { memory.available = 1 << 20 }
        #expect(outcome.error == .insufficientMemory(estimated: 0, available: Self.plenty))
        #expect(outcome.error?.failureReason == nil)
    }

    @Test("A slice that should have fit gives no numbers that say so")
    func reasonThatExplainsNothing() {
        #expect(SlicingSession.Error.insufficientMemory(estimated: 1 << 30, available: 2 << 30).failureReason == nil)
        #expect(SlicingSession.Error.insufficientMemory(estimated: 1 << 30, available: 1 << 30).failureReason == nil)
        #expect(SlicingSession.Error.insufficientMemory(estimated: 2 << 30, available: 1 << 30).failureReason != nil)
    }
}

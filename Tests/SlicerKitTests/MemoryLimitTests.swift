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
        MemoryOutlook.floor - 1, 1, 0,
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
        let session = try session(Memory(MemoryOutlook.floor - 1), layerDelay: Self.slow)
        var hasStarted = false
        let outcome = try await outcome(session) { hasStarted = true }
        guard case .insufficientMemory = outcome.error else {
            Issue.record("expected insufficientMemory, got \(String(describing: outcome.error))")
            return
        }
        #expect(!hasStarted)
    }

    @Test("At the floor or above it, a slice goes on", arguments: [MemoryOutlook.floor, plenty])
    func aboveTheFloor(available: Int64) async throws {
        let memory = Memory(available)
        #expect(try await outcome(session(memory, layerDelay: 3)) == (nil, false))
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

    @Test("A slice is cancelled while it writes G-code when that couldn't take as much again")
    func noRoomToDouble() async throws {
        let memory = Memory(Self.plenty)
        let session = try session(memory, layerDelay: Self.slow)
        // The test engine is in its G-code stage from the first layer on. This is far above the floor.
        let outcome = try await outcome(session) { memory.available = Self.plenty / 2 - 1 }
        guard case .insufficientMemory = outcome.error else {
            Issue.record("expected insufficientMemory, got \(String(describing: outcome.error))")
            return
        }
        #expect(outcome.isCancelled)
    }

    // MARK: A slice that finishes anyway

    /// The test engine, with a `job_cancel` that comes too late to stop anything. Never changed once made.
    nonisolated(unsafe) private static let unstoppable: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_cancel = { _ in }
        return OpaquePointer(table)
    }()

    /// A slice of about a second and its preview. Memory is low at the second reading only: the
    /// slice is told to stop then, finishes anyway, and gives its memory back.
    private func sliceThatFinishes() throws -> SlicingSession {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_layer_delay_ms"] = "10"
        let memory = Memory(Self.plenty)
        let session = try SlicingSession(
            engine: NativeEngine(entryPoint: { _ in MemoryLimitTests.unstoppable }, resources: .main),
            plate: fixture.plate, configuration: configuration,
            memoryReading: { _ = memory.read(); return memory.readCount == 2 ? 1 : Self.plenty })
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("limit.gcode")), .preview])
        return session
    }

    @Test("A slice that finishes although memory was low gets its preview")
    func finishesAnyway() async throws {
        #expect(try await outcome(sliceThatFinishes()) == (nil, false))
    }

    @Test("A person's cancel still counts then")
    func cancelledByThePersonToo() async throws {
        let session = try sliceThatFinishes()
        let outcome = try await outcome(session) {
            Thread.sleep(forTimeInterval: 0.1)      // after the second reading
            session.cancel()
        }
        #expect(outcome.isCancelled)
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

/// What the watch makes of a slice's readings. An engine's list of moves doubles in one step while it
/// writes the G-code, faster than a cancel takes effect, so it has to stop before that step.
@Suite("Whether the G-code stage will fit in memory")
struct MemoryOutlookTests {
    private static let megabyte: Int64 = 1 << 20

    /// An app that may still use `available` megabytes when the engine begins to write the G-code.
    private func outlook(_ available: Int64) -> MemoryOutlook {
        var outlook = MemoryOutlook()
        read(available, &outlook)
        outlook.gcodeProgress()
        return outlook
    }

    /// The same reading for `times` checks.
    private func read(_ available: Int64, times: Int = 5, _ outlook: inout MemoryOutlook) {
        for _ in 0..<times { outlook.read(available * Self.megabyte, at: .now) }
    }

    @Test("It stops when the stage couldn't take as much again")
    func noRoomToDouble() {
        var outlook = outlook(1000)
        read(600, &outlook)
        outlook.gcodeProgress()
        #expect(!outlook.isLow, "400 MB more leave 200")
        read(550, &outlook)
        outlook.gcodeProgress()
        #expect(outlook.isLow, "450 MB more leave 100")
    }

    @Test("What the stages before it took doesn't count: they don't double")
    func earlierStages() {
        var outlook = MemoryOutlook()
        read(2000, &outlook)
        read(500, &outlook)
        #expect(!outlook.isLow)
        outlook.gcodeProgress()
        #expect(!outlook.isLow)
    }

    @Test("The step itself doesn't count: the engine reports no progress in it")
    func theLastStep() {
        var outlook = outlook(1000)
        read(600, &outlook)
        outlook.gcodeProgress()
        read(200, &outlook)
        #expect(!outlook.isLow, "it took what was kept for it")
    }

    @Test("A list that moves to a bigger place takes twice its size for a moment, and that isn't counted twice")
    func aShortPeak() {
        var outlook = outlook(1000)
        read(700, &outlook)
        read(400, times: 3, &outlook)
        outlook.gcodeProgress()
        #expect(!outlook.isLow)
        read(400, times: 2, &outlook)
        outlook.gcodeProgress()
        #expect(outlook.isLow, "it lasts, so the stage has taken it")
    }

    @Test("Memory that the stage gives back first is there to take again")
    func memoryGivenBack() {
        var outlook = outlook(500)
        read(1000, &outlook)
        outlook.gcodeProgress()
        read(550, &outlook)
        outlook.gcodeProgress()
        #expect(outlook.isLow, "it took 450 MB since, and as much again leaves 100")
    }

    @Test("Nothing is foreseen from readings that say nothing")
    func unknown() {
        var outlook = outlook(0)
        outlook.gcodeProgress()
        #expect(!outlook.isLow)
    }
}

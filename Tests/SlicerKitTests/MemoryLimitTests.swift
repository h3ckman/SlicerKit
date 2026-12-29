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

    /// The test engine, as one that keeps a list from its first layer on.
    private static let listing = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) },
                                              resourcesDirectory: FileManager.default.temporaryDirectory, growsListFrom: 0)

    /// A slice of a hundred layers, with a delay in milliseconds for each.
    private func session(_ memory: Memory, layerDelay: Int = 0, engine: NativeEngine? = nil) throws -> SlicingSession {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["sktest_layer_delay_ms"] = "\(layerDelay)"
        let session = try SlicingSession(engine: engine ?? Self.listing, plate: fixture.plate, configuration: configuration,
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
        // This is far above the floor.
        let outcome = try await outcome(session) { memory.available = Self.plenty / 2 - 1 }
        guard case .insufficientMemory = outcome.error else {
            Issue.record("expected insufficientMemory, got \(String(describing: outcome.error))")
            return
        }
        #expect(outcome.isCancelled)
    }

    @Test("An engine that keeps no list only has to stay above the floor")
    func noList() async throws {
        let memory = Memory(Self.plenty)
        let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)
        let outcome = try await outcome(session(memory, layerDelay: 3, engine: engine)) { memory.available = Self.plenty / 4 }
        #expect(outcome == (nil, false))
    }

    /// What the app may still use while `twoWithSupports` runs.
    private static let whileSupporting = Memory(1500 << 20)

    /// The test engine, reporting as OrcaSlicer does for two objects with tree supports: 70% for each
    /// before it works out the supports, in the G-code stage, and 80% once it writes. The second
    /// object's take 700 MB. Never changed once made.
    nonisolated(unsafe) private static let twoWithSupports: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_run = { job, progress, log, context in
            progress?(context, 0.7, "gcode")
            Thread.sleep(forTimeInterval: 0.1)
            MemoryLimitTests.whileSupporting.available = 800 << 20
            Thread.sleep(forTimeInterval: 0.1)
            for fraction in [0.7, 0.71, 0.75, 0.8, 0.8] {
                progress?(context, fraction, "gcode")
                Thread.sleep(forTimeInterval: 0.03)
            }
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_run(job, nil, log, nil)
        }
        return OpaquePointer(table)
    }()

    @Test("What supports take before the G-code is written doesn't count for its list")
    func supportsBeforeTheList() async throws {
        let engine = NativeEngine(entryPoint: { _ in MemoryLimitTests.twoWithSupports },
                                  resourcesDirectory: FileManager.default.temporaryDirectory, growsListFrom: 0.8)
        #expect(try await outcome(session(Self.whileSupporting, engine: engine)) == (nil, false))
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

    @Test("A person's cancel still counts then, and is no lack of memory")
    func cancelledByThePersonToo() async throws {
        let session = try sliceThatFinishes()
        let outcome = try await outcome(session) {
            Thread.sleep(forTimeInterval: 0.1)      // after the second reading
            session.cancel()
        }
        #expect(outcome == (nil, true))
    }

    /// The test engine, with a slice that no cancel stops and that fails after a while for a reason of
    /// its own. Never changed once made.
    nonisolated(unsafe) private static let failingLate: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_run = { _, _, _, _ in
            Thread.sleep(forTimeInterval: 0.2)
            return SK_ERR_INTERNAL
        }
        return OpaquePointer(table)
    }()

    @Test("A slice that fails for another reason doesn't pass its low memory on to the next request")
    func failsAnyway() async throws {
        let fixture = try Fixture()
        let memory = Memory(Self.plenty)
        let session = try SlicingSession(
            engine: NativeEngine(entryPoint: { _ in MemoryLimitTests.failingLate }, resources: .main),
            plate: fixture.plate, configuration: .init(),
            memoryReading: { _ = memory.read(); return memory.readCount == 2 ? 1 : Self.plenty })
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("limit.gcode")), .resolvedSettings])
        let outcome = try await outcome(session)
        guard case .engine = outcome.error else {
            Issue.record("expected the engine's error, got \(String(describing: outcome.error))")
            return
        }
        #expect(!outcome.isCancelled)
    }

    /// Says that a slice has begun, and holds it until it's let go.
    private static let begun = DispatchSemaphore(value: 0), letGo = DispatchSemaphore(value: 0)

    /// The test engine, with a slice that no cancel stops and that waits to be let go. Never changed
    /// once made.
    nonisolated(unsafe) private static let held: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_cancel = { _ in }
        table.pointee.job_run = { job, progress, log, context in
            MemoryLimitTests.begun.signal()
            MemoryLimitTests.letGo.wait()
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_run(job, progress, log, context)
        }
        return OpaquePointer(table)
    }()

    @Test("A person's cancel isn't lost when memory runs low at that moment")
    func cancelledAtTheSameTime() async throws {
        let fixture = try Fixture()
        let engine = NativeEngine(entryPoint: { _ in MemoryLimitTests.held }, resources: .main)
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: .init(), memoryReading: { nil })
        var outputs = session.outputs.makeAsyncIterator()
        var lost = 0
        for _ in 0..<2000 {
            try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("limit.gcode")), .resolvedSettings])
            // Off the cooperative threads, since it blocks.
            await withCheckedContinuation { continuation in
                Thread.detachNewThread {
                    Self.begun.wait()
                    let sides = [Memory(0), Memory(0)], done = DispatchSemaphore(value: 0)
                    /// Runs `work` once the other side is there too, so both come at once.
                    @Sendable func meet(_ side: Int, _ work: () -> Void) {
                        sides[side].available = 1
                        while sides[1 - side].available == 0 { sched_yield() }
                        work()
                        done.signal()
                    }
                    Thread.detachNewThread { meet(0) { session.cancel() } }
                    meet(1) { session.state.cancel(.memoryLimit) }
                    for _ in 0..<2 { done.wait() }
                    Self.letGo.signal()
                    continuation.resume()
                }
            }
            reading: while let output = try await outputs.next() {
                switch output {
                case .processingComplete: lost += 1; break reading
                case .processingCancelled: break reading
                default: continue
                }
            }
        }
        #expect(lost == 0, "of 2000")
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

    // MARK: Previews

    /// A slice and its preview. While the preview is watched, `whilePreviewing` gives what the app may still
    /// use, in bytes, from the G-code's file. Before that there's plenty.
    private func sliceAndPreview(_ whilePreviewing: @escaping @Sendable (URL) -> Int64) throws -> SlicingSession {
        let fixture = try Fixture()
        let gcode = fixture.folder.appendingPathComponent("limit.gcode")
        nonisolated(unsafe) var progress: Progress?     // set once, before anything runs
        let session = try SlicingSession(
            engine: NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main),
            plate: fixture.plate, configuration: .init(),
            // Each request is 1,000 units, so 2,000 are done when the third begins, and never during the slice.
            memoryReading: { progress?.completedUnitCount == 2000 ? whilePreviewing(gcode) : Self.plenty })
        progress = session.progress
        try session.process(requests: [.gcode(to: gcode), .resolvedSettings, .preview])
        return session
    }

    /// How a preview ended, once its slice was done.
    private func previewOutcome(_ session: SlicingSession) async throws -> (error: (any Error)?, isCancelled: Bool) {
        var hasGCode = false, error: (any Error)?
        for try await output in session.outputs {
            switch output {
            case .requestComplete(.gcode, _): hasGCode = true
            case .requestError(.preview, let thrown): error = thrown
            case .processingComplete, .processingCancelled:
                #expect(hasGCode)
                if case .processingCancelled = output { return (error, true) }
                return (error, false)
            default: continue
            }
        }
        throw CancellationError()
    }

    @Test("A preview is watched too")
    func watchesThePreview() async throws {
        let outcome = try await previewOutcome(sliceAndPreview { _ in 1 })
        guard case SlicingSession.Error.insufficientMemory? = outcome.error else {
            Issue.record("expected insufficientMemory for the preview, got \(String(describing: outcome.error))")
            return
        }
        #expect(outcome.isCancelled)
    }

    @Test("A preview that's told to stop before it begins doesn't read the G-code")
    func neverReads() async throws {
        let outcome = try await previewOutcome(sliceAndPreview { gcode in
            try? FileManager.default.removeItem(at: gcode)      // so reading it would fail with another error
            return 1
        })
        guard case SlicingSession.Error.insufficientMemory? = outcome.error else {
            Issue.record("expected insufficientMemory for the preview, got \(String(describing: outcome.error))")
            return
        }
        #expect(outcome.isCancelled)
    }

    @Test("A preview that's cancelled while it's read stops")
    func cancelledWhileReading() async throws {
        // The preview reads from a pipe, which holds it until the cancel is through.
        let isFirstReading = LockedValue(true), pipe = LockedValue<URL?>(nil), hasPipe = DispatchSemaphore(value: 0)
        let session = try sliceAndPreview { gcode in
            if isFirstReading.exchange(false) {
                try? FileManager.default.removeItem(at: gcode)
                mkfifo(gcode.path, 0o600)
                pipe.exchange(gcode)
                hasPipe.signal()
            }
            return Self.plenty
        }
        Thread.detachNewThread {
            hasPipe.wait()
            guard let url = pipe.exchange(nil), let file = fopen(url.path, "w") else { return }     // waits for the reader
            session.cancel()
            fputs("G1 X1 Y1 E1\n", file)
            fclose(file)
        }
        let outcome = try await previewOutcome(session)
        #expect(outcome.error == nil)
        #expect(outcome.isCancelled)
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

/// What the watch makes of a slice's readings. An engine that keeps a list has it in memory twice while
/// it moves to a bigger place. A cancel can't interrupt that, so a slice has to stop before it.
@Suite("Whether the engine's list will fit in memory")
struct MemoryOutlookTests {
    /// A slice that's told what the app may still use, in megabytes, every 10 ms unless a test says otherwise.
    private struct Slice {
        var outlook = MemoryOutlook()
        private var now = ContinuousClock.now
        private(set) var available: Int64
        /// How much of what it has taken the engine's list may take once more.
        private let share: Double
        /// Whether it was told to stop at any time.
        private(set) var wasLow = false

        init(_ available: Int64, share: Double = 1) {
            (self.available, self.share) = (available, share)
            outlook.read(available << 20, at: now)
        }

        /// What's left goes evenly to `target`. The engine reports progress all the while, unless
        /// `reports` is false.
        mutating func go(to target: Int64, in milliseconds: Int64, every interval: Int64 = 10, reports: Bool = true) {
            let from = available, steps = milliseconds / interval
            for step in 1...steps {
                now += .milliseconds(interval)
                available = from + (target - from) * step / steps
                outlook.read(available << 20, at: now)
                if reports { outlook.listProgress(share: share) }
                wasLow = wasLow || outlook.isLow
            }
        }

        /// The engine takes nothing for a while.
        mutating func pause(_ milliseconds: Int64) {
            if milliseconds > 0 { go(to: available, in: milliseconds) }
        }
    }

    @Test("It stops when the list couldn't move to a place twice as big")
    func noRoomToDouble() {
        var slice = Slice(1000)
        slice.go(to: 600, in: 1000)
        #expect(!slice.wasLow, "400 MB more leave 200")
        slice.go(to: 540, in: 150)
        #expect(slice.wasLow, "460 MB more leave 80")
    }

    @Test("An engine that takes only a part of it once more needs room for that part")
    func roomForAShare() {
        var slice = Slice(1000, share: 0.6)
        slice.go(to: 500, in: 1000)
        #expect(!slice.wasLow, "300 MB more leave 200")
        slice.go(to: 430, in: 200)
        #expect(slice.wasLow, "342 MB more leave 88")
    }

    @Test("What was taken before the list began doesn't count")
    func earlierStages() {
        var slice = Slice(2000)
        slice.go(to: 500, in: 1000, reports: false)
        slice.go(to: 500, in: 100)
        #expect(!slice.wasLow)
    }

    @Test("What's taken after the last report doesn't count: the list is done")
    func theLastSteps() {
        var slice = Slice(1000)
        slice.go(to: 600, in: 1000)
        slice.go(to: 200, in: 200, reports: false)
        slice.go(to: 200, in: 1000, reports: false)
        #expect(!slice.wasLow)
    }

    @Test("A list that moves isn't counted twice, also when that takes longer than on a Mac", arguments: [60, 120, 300])
    func theListMoves(milliseconds: Int64) {
        // As the outside review of https://github.com/h3ckman/SlicerKit/pull/160 has it. A Mac takes about 115 ms.
        var slice = Slice(1900)
        slice.go(to: 1100, in: 2000)
        slice.go(to: 300, in: milliseconds)
        slice.go(to: 1100, in: 10)
        #expect(!slice.wasLow, "1600 MB of 1900 are enough")
        slice.go(to: 1100, in: 500)
        #expect(!slice.wasLow)
    }

    @Test("Nor while it gives the old place back, which a few readings see", arguments: [60, 120, 300])
    func theOldPlaceIsGivenBack(milliseconds: Int64) {
        // As the third outside review of https://github.com/h3ckman/SlicerKit/pull/160 has it.
        var slice = Slice(1900)
        slice.go(to: 1100, in: 2000)
        slice.go(to: 300, in: milliseconds)
        slice.go(to: 1100, in: 30)
        slice.go(to: 1100, in: 500)
        #expect(!slice.wasLow, "1600 MB of 1900 are enough")
    }

    @Test("Memory that's given back at once isn't taken for a list that moves", arguments: [10, 100])
    func moreThanBefore(milliseconds: Int64) {
        var slice = Slice(700)
        slice.go(to: 600, in: 500)
        slice.go(to: 1500, in: milliseconds)
        slice.go(to: 1500, in: 500)
        #expect(!slice.wasLow)
    }

    @Test("What stays after a jump counts")
    func aJumpThatStays() {
        var slice = Slice(1000)
        slice.go(to: 700, in: 1000)
        slice.go(to: 400, in: 50)
        slice.go(to: 400, in: 1000)
        #expect(slice.wasLow)
    }

    @Test("When readings come late, a list that moves isn't counted twice either")
    func lateReadings() {
        var slice = Slice(1900)
        slice.go(to: 1100, in: 2000)
        slice.go(to: 500, in: 80, every: 80)
        slice.go(to: 300, in: 30)
        slice.go(to: 1100, in: 10)
        #expect(!slice.wasLow, "1600 MB of 1900 are enough")
    }

    @Test("Steady growth counts at once, however long the list is and the engine did something else before",
          arguments: [0, 500, 5000])
    func steadyGrowth(pause: Int64) {
        // About as fast as OrcaSlicer on a Mac, which places the seams before the first layer.
        var slice = Slice(3200)
        slice.pause(pause)
        slice.go(to: 1700, in: 3000)
        #expect(!slice.wasLow, "1500 MB more leave 200")
        slice.go(to: 1600, in: 200)
        #expect(slice.wasLow, "1600 MB more leave nothing")
    }

    @Test("Growth of almost 2 GB in a second isn't taken for a list that moves", arguments: [0, 500, 5000])
    func fastGrowth(pause: Int64) {
        // As fast as PrusaSlicer at times, on a Mac: a thin panel with many small holes.
        var slice = Slice(2000)
        slice.pause(pause)
        slice.go(to: 1100, in: 500)
        #expect(!slice.wasLow, "900 MB more leave 200")
        slice.go(to: 940, in: 90)
        #expect(slice.wasLow, "1060 MB more don't fit")
    }

    @Test("A list that has no room for its next move is noticed before it's full", arguments: [0, 4000])
    func fullAt768(pause: Int64) {
        // As the second outside review of https://github.com/h3ckman/SlicerKit/pull/160 has it: OrcaSlicer's
        // list is full at 768 MB, and as much again doesn't fit in the 682 MB that are left then.
        var slice = Slice(1450)
        slice.pause(pause)
        slice.go(to: 850, in: 1200)
        #expect(!slice.wasLow, "600 MB more leave 250")
        slice.go(to: 690, in: 320)
        #expect(slice.wasLow)
    }

    @Test("Growth counts at any pace, also after a pause in the middle", arguments: [100, 500, 900])
    func changingPace(megabytesPerSecond: Int64) {
        var slice = Slice(1500)
        slice.go(to: 1300, in: 2000)
        slice.pause(3000)
        slice.go(to: 850, in: 450_000 / megabytesPerSecond)
        #expect(!slice.wasLow, "650 MB more leave 200")
        slice.go(to: 740, in: 110_000 / megabytesPerSecond)
        #expect(slice.wasLow, "760 MB more don't fit")
    }

    @Test("Memory that's given back first is there to take again")
    func memoryGivenBack() {
        var slice = Slice(500)
        slice.go(to: 1000, in: 100)
        slice.go(to: 540, in: 1000)
        #expect(slice.wasLow, "it took 460 MB since, and as much again leaves 80")
    }

    @Test("Nothing is foreseen from readings that say nothing")
    func unknown() {
        var slice = Slice(0)
        slice.go(to: 0, in: 500)
        #expect(!slice.wasLow)
    }
}

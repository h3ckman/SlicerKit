// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
@testable import SlicerKit
import SlicerKitPrusa
import Testing

/// When SlicerKit stops one of PrusaSlicer's slices for the app's memory limit. A Mac and the simulator have
/// no such limit, so what's left is made up. The time limit is only there to end a slice that hangs: it
/// counts the wait for other suites' slices too.
@Suite("The app's memory limit with PrusaSlicer", .timeLimit(.minutes(30)))
struct PrusaLimitTests {
    /// What the app may still use: as much as at the start until the slice is `from` far, then less and less,
    /// down to what it ends with.
    private final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private let start: Double, end: Double, from: Double, pace: Double
        private var began: ContinuousClock.Instant?
        private var progress: Progress?

        /// - Parameter pace: The megabytes that are taken in a millisecond.
        init(_ start: Double, to end: Double, from: Double, pace: Double) {
            (self.start, self.end, self.from, self.pace) = (start, end, from, pace)
        }

        /// Takes how far the slice is from here. The first reading comes before there's a session to ask.
        func follow(_ progress: Progress) { lock.withLock { self.progress = progress } }

        private var megabytes: Double {
            guard let began else { return start }
            return max(end, start - pace * ((ContinuousClock.now - began) / .milliseconds(1)))
        }

        func read() -> Int64? {
            lock.withLock {
                if began == nil, let progress, progress.fractionCompleted >= from { began = .now }
                return Int64(megabytes * 1_048_576)
            }
        }

        var isAtItsEnd: Bool { lock.withLock { megabytes == end } }
    }

    /// How a slice of a cube with much gyroid infill ended. Its G-code takes PrusaSlicer about a second.
    private func slice(_ memory: Memory) async throws -> (error: SlicingSession.Error?, isCancelled: Bool) {
        var configuration = try await Prusa.configuration(Prusa.coreOne())
        configuration.overrides = ["fill_pattern": "gyroid"]
        let folder = try Prusa.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try SlicingSession(engine: Prusa.engine, plate: Plate(models: [Prusa.cube(100)]), configuration: configuration,
                                         memoryReading: { memory.read() })
        memory.follow(session.progress)
        try session.process(requests: [.gcode(to: folder.appendingPathComponent("cube.gcode"))])
        var error: SlicingSession.Error?
        for try await output in session.outputs {
            switch output {
            case .requestError(_, let thrown): error = thrown as? SlicingSession.Error
            case .processingComplete: return (error, false)
            case .processingCancelled: return (error, true)
            default: continue
            }
        }
        throw CancellationError()
    }

    @Test("A slice stops while PrusaSlicer writes the G-code when that couldn't take 0.6 times as much again")
    func noRoomForMore() async throws {
        // 200 MB is above the floor, but not enough to take 120 MB more.
        let outcome = try await slice(Memory(400, to: 200, from: 0.9, pace: 0.5))
        guard case .insufficientMemory = outcome.error else {
            Issue.record("expected insufficientMemory, got \(String(describing: outcome.error))")
            return
        }
        #expect(outcome.isCancelled)
    }

    @Test("A slice goes on when there's room for 0.6 times as much again, though not for all of it")
    func roomForMore() async throws {
        // 200 MB more would leave 80 of the 280, and 120 MB more leave 160.
        let memory = Memory(480, to: 280, from: 0.9, pace: 0.5)
        let outcome = try await slice(memory)
        #expect(outcome == (nil, false))
        #expect(memory.isAtItsEnd)
    }

    @Test("What a slice takes before the G-code doesn't count for it")
    func beforeTheGCode() async throws {
        let memory = Memory(400, to: 200, from: 0.1, pace: 5)
        let outcome = try await slice(memory)
        #expect(outcome == (nil, false))
        #expect(memory.isAtItsEnd)
    }
}

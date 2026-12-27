// SPDX-License-Identifier: AGPL-3.0-only
//
// Caps on threads, each in a process of its own: an earlier slice hides what goes wrong in the
// first one after a launch. Only the Mac can start one.
#if os(macOS)
import Foundation
import SlicerKit
import SlicerKitPrusa
import Testing

@Suite("PrusaSlicer under a cap on threads", .serialized)
struct PrusaThreadTests {
    /// Slices a 20 mm cube with a cap, and ends the process when that takes too long.
    static func slice(threads: Int, size: Float = 20) async throws {
        let watchdog = DispatchWorkItem {
            FileHandle.standardError.write(Data("The slice with \(threads) threads doesn't end.\n".utf8))
            exit(3)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.maximumThreadCount = threads
        _ = try await Prusa.slice([Prusa.cube(size)], configuration)
        watchdog.cancel()
    }

    /// The processor time this process has used, in seconds.
    static func processorTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
    }

    @Test("The first slice after a launch ends under a cap of two threads")
    func firstSlice() async {
        await #expect(processExitsWith: .success) { try await PrusaThreadTests.slice(threads: 2) }
    }

    @Test("A cap of one thread after a higher one uses one thread's processor time")
    func oneThread() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            try await PrusaThreadTests.slice(threads: 8)
            let clock = ContinuousClock()
            let before = PrusaThreadTests.processorTime()
            let elapsed = try await clock.measure { try await PrusaThreadTests.slice(threads: 1, size: 60) }
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            let used = PrusaThreadTests.processorTime() - before
            print("one thread: \(used) s of processor time in \(seconds) s")
            // Reading the G-code back and Swift's own threads take a little beside it.
            precondition(used < seconds * 1.25 + 0.2, "\(used) s of processor time in \(seconds) s")
        }
        if let output = result?.standardOutputContent { print(String(decoding: output, as: UTF8.self)) }
    }
}
#endif

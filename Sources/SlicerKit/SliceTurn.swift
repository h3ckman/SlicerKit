// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Gives one job at a time its turn, whichever engine it's for: a phone hasn't the memory for two
/// slices (docs/on-device.md).
final class SliceTurn: @unchecked Sendable {
    /// The one that all engines share.
    static let shared = SliceTurn()

    /// Guards `isTaken`.
    private let condition = NSCondition()
    private var isTaken = false

    /// Runs `work` once no other job runs. Blocks the calling thread until then.
    ///
    /// - Returns: `nil`, without running `work`, when `isCancelled` says so while another job runs.
    ///   Call ``wakeWaiting()`` after a change that `isCancelled` looks at.
    func run<Outcome>(unless isCancelled: () -> Bool, _ work: () -> Outcome) -> Outcome? {
        condition.lock()
        while isTaken {
            if isCancelled() {
                condition.unlock()
                return nil
            }
            condition.wait()
        }
        isTaken = true
        condition.unlock()
        defer {
            condition.lock()
            isTaken = false
            condition.broadcast()
            condition.unlock()
        }
        return work()
    }

    /// Has every waiting job look at its `isCancelled` again.
    func wakeWaiting() {
        condition.lock()
        condition.broadcast()
        condition.unlock()
    }
}

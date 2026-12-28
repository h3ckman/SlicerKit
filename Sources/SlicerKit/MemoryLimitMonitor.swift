// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation

/// Says when a slice should stop because the app comes close to its own memory limit, from readings
/// of what the app may still use.
struct MemoryOutlook {
    /// Below this, a slice stops. It goes on allocating until the next reading (`MemoryLimitMonitor.interval`)
    /// and until the engine notices the cancel. On a Mac, OrcaSlicer took up to 31 MB in that time, on ten
    /// heavy plates. A phone may take longer to cancel: with 50 ms for it, 96 MB was too little for some
    /// of the recorded slices and 128 MB was enough (https://github.com/h3ckman/SlicerKit/issues/157).
    static let floor: Int64 = 128 << 20

    /// Whether a reading was above 0. Before that, 0 says that the process isn't an app; after it,
    /// that the app is over its limit (`os/proc.h`).
    private(set) var isKnown = false
    /// The latest readings, newest last. A list that grows is in memory twice while it moves to a
    /// bigger place. That passes within a few readings, so the highest of them is what stays.
    private var latest: [Int64] = []
    /// What was there when the engine began to write the G-code.
    private var beforeGCode: Int64?
    /// What will be left when that's done.
    private var afterGCode: Int64?

    /// Takes what the app may still use, in bytes, at each `MemoryLimitMonitor.interval`.
    mutating func read(_ available: Int64, at time: ContinuousClock.Instant) {
        if available > 0 { isKnown = true }
        latest.append(available)
        if latest.count > 5 { latest.removeFirst() }
    }

    /// The engine reported progress in the stage that writes the G-code. OrcaSlicer keeps every move in
    /// a list until then, and at the end adds about as many again in one step: up to 1.4 GB in 0.2 s,
    /// which a cancel can't interrupt. So what the stage has taken so far, it has to be able to take once
    /// more. It reports no progress in that step, so that isn't counted itself.
    mutating func gcodeProgress() {
        guard let available = latest.max() else { return }
        let before = max(beforeGCode ?? available, available)
        beforeGCode = before
        afterGCode = available - (before - available)
    }

    var isLow: Bool {
        guard isKnown, let available = latest.last else { return false }
        return min(available, afterGCode ?? available) < Self.floor
    }

    /// Forgets the last slice, but not that the readings mean something.
    mutating func startOver() {
        (latest, beforeGCode, afterGCode) = ([], nil, nil)
    }
}

/// Calls `handler` when the app has almost used up its own memory limit, while started. The system
/// ends an app at that limit also when the device has memory left, and ``MemoryPressureMonitor``
/// hears nothing of it.
///
/// It has to ask, because the system doesn't tell in time. It asks from a queue of its own, above
/// the engine's threads, so it gets its turn while they keep every core busy.
final class MemoryLimitMonitor: @unchecked Sendable {
    /// What the app may still use (``Instrumentation/memoryUntilLimit``): `nil` where the platform
    /// doesn't say.
    typealias Reading = @Sendable () -> Int64?

    /// How often it asks. One reading takes less than a microsecond, so a hundred in a second cost
    /// next to nothing, and a slice takes that much less between two of them.
    static let interval = DispatchTimeInterval.milliseconds(10)

    private let read: Reading
    private let handler: @Sendable () -> Void
    /// Held while `handler` runs, so none runs once ``stop()`` has returned.
    private let lock = NSLock()
    private var timer: (any DispatchSourceTimer)?
    private var outlook = MemoryOutlook()
    /// Whether the engine reported progress in the G-code stage since the last check. It isn't under
    /// `lock`: the engine's thread would wait for a `handler` that may wait for the engine.
    private let hasGCodeProgress = LockedValue(false)

    init(reading: @escaping Reading, handler: @escaping @Sendable () -> Void) {
        read = reading
        self.handler = handler
    }

    /// Calls `handler` at most once until the next start: before this returns when there's too
    /// little memory already, or later from the monitor's queue.
    ///
    /// - Returns: The memory the app may use now, `nil` when that isn't known.
    @discardableResult
    func start() -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil, let available = read() else { return nil }
        outlook.startOver()
        hasGCodeProgress.exchange(false)
        outlook.read(available, at: .now)
        if outlook.isLow {
            handler()
        } else {
            let timer = DispatchSource.makeTimerSource(
                flags: .strict, queue: DispatchQueue(label: "SlicerKit memory limit", qos: .userInteractive))
            timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
            self.timer = timer
        }
        return outlook.isKnown ? available : nil
    }

    /// Call it when the engine reports progress in the stage that writes the G-code. The next check
    /// takes it into account.
    func gcodeProgress() {
        hasGCodeProgress.exchange(true)
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
    }

    private func check() {
        lock.lock()
        defer { lock.unlock() }
        guard let timer, let available = read() else { return }
        outlook.read(available, at: .now)
        if hasGCodeProgress.exchange(false) { outlook.gcodeProgress() }
        guard outlook.isLow else { return }
        timer.cancel()
        self.timer = nil
        handler()
    }

    deinit {
        timer?.cancel()
    }
}

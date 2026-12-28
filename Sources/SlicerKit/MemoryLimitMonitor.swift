// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation

/// Says when a slice should stop because the app comes close to its own memory limit, from readings
/// of what the app may still use.
struct MemoryOutlook {
    /// Below this, a slice stops. It goes on allocating until the next reading (`MemoryLimitMonitor.interval`)
    /// and until the engine notices the cancel. On a Mac, OrcaSlicer took up to 31 MB in that time, on ten
    /// heavy plates. A phone may take longer to cancel: in a replay of recorded slices with 50 ms for it,
    /// 96 MB was too little for some and 128 MB was enough (https://github.com/h3ckman/SlicerKit/issues/157).
    static let floor: Int64 = 128 << 20

    /// Whether a reading was above 0. Before that, 0 says that the process isn't an app; after it,
    /// that the app is over its limit (`os/proc.h`).
    private(set) var isKnown = false
    /// The latest readings, oldest first, as far back as `span`.
    private var latest: [(available: Int64, time: ContinuousClock.Instant)] = []
    private static let span = Duration.milliseconds(50)
    private var list: List?

    /// What an engine takes for a list that grows while it reports progress. OrcaSlicer keeps every move
    /// of the G-code in one (`GCodeProcessorResult::moves`, a `std::vector`). When it's full, it moves to
    /// a place twice as big, and both are in memory until that's done: for 16 million moves, 1.5 GB more
    /// in 0.2 s on a Mac. A cancel can't interrupt it. So what the list has taken, it has to be able to
    /// take once more, or the slice stops before.
    private struct List {
        let began: ContinuousClock.Instant
        /// What was there before the list, and what's left now.
        var before, available: Int64
        /// When `available` was last brought up to date.
        var updated: ContinuousClock.Instant
        /// What's left while the list moves, as of the last progress.
        var whileMoving: Int64

        /// Takes a reading, unless it's a jump: a list that moves. That passes, and what it takes for
        /// the moment doesn't count.
        mutating func read(_ latest: [(available: Int64, time: ContinuousClock.Instant)]) {
            guard let oldest = latest.first, let newest = latest.last,
                  let highest = latest.map(\.available).max() else { return }
            before = max(before, highest)
            let taken = Double(before - available)
            // The list grows evenly. Twice as fast as so far, and 8 MB for the engine's other work, is a
            // jump: a Mac moves a list more than ten times as fast as OrcaSlicer fills it.
            let pace = updated > began ? taken / ((updated - began) / .seconds(1)) : 0
            let expected = 2 * pace * ((newest.time - oldest.time) / .seconds(1)) + Double(8 << 20)
            // A Mac moves 7 GB in a second. What stays for longer than at 2 GB in a second isn't a move.
            let longestMove = Duration.seconds(taken / 2e9)
            guard Double(highest - newest.available) <= expected || newest.time - updated > longestMove else { return }
            (available, updated) = (highest, newest.time)
        }
    }

    /// Takes what the app may still use, in bytes, at each `MemoryLimitMonitor.interval`.
    mutating func read(_ available: Int64, at time: ContinuousClock.Instant) {
        if available > 0 { isKnown = true }
        latest.append((available, time))
        while let oldest = latest.first, time - oldest.time > Self.span { latest.removeFirst() }
        list?.read(latest)
    }

    /// The engine reported progress while its list grows. What's taken after the last report isn't the
    /// list's, so it isn't expected to be taken again.
    mutating func listProgress() {
        guard let now = latest.last else { return }
        var list = self.list ?? List(began: now.time, before: now.available, available: now.available,
                                     updated: now.time, whileMoving: now.available)
        list.whileMoving = list.available - (list.before - list.available)
        self.list = list
    }

    var isLow: Bool {
        guard isKnown, let available = latest.last?.available else { return false }
        return min(available, list?.whileMoving ?? available) < Self.floor
    }

    /// Forgets the last slice, but not that the readings mean something.
    mutating func startOver() {
        (latest, list) = ([], nil)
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
    /// Whether the engine reported progress on its growing list since the last check. It isn't under
    /// `lock`: the engine's thread would wait for a `handler` that may wait for the engine.
    private let hasListProgress = LockedValue(false)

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
        hasListProgress.exchange(false)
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

    /// Call it when the engine reports progress while its list grows. The next check takes it into
    /// account.
    func listProgress() {
        hasListProgress.exchange(true)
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
        if hasListProgress.exchange(false) { outlook.listProgress() }
        guard outlook.isLow else { return }
        timer.cancel()
        self.timer = nil
        handler()
    }

    deinit {
        timer?.cancel()
    }
}

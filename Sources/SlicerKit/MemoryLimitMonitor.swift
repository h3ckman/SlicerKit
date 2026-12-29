// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation

/// Says when a slice should stop because the app comes close to its own memory limit, from readings
/// of what the app may still use.
struct MemoryOutlook {
    /// Below this, a slice stops. It goes on allocating until the next reading (`MemoryLimitMonitor.interval`)
    /// and until the engine notices the cancel. On a Mac, OrcaSlicer took up to 31 MB in that time, on ten
    /// heavy plates. A phone may take longer to cancel, so it's four times that
    /// (https://github.com/h3ckman/SlicerKit/issues/157).
    static let floor: Int64 = 128 << 20

    /// Whether a reading was above 0. Before that, 0 says that the process isn't an app; after it,
    /// that the app is over its limit (`os/proc.h`).
    private(set) var isKnown = false
    /// The latest readings, oldest first: at least `span` of them, also when one comes late.
    private var latest: [(available: Int64, time: ContinuousClock.Instant)] = []
    private static let span = Duration.milliseconds(50)
    private var list: List?

    /// What an engine takes for a list that grows while it reports progress. OrcaSlicer keeps every move
    /// of the G-code in one (`GCodeProcessorResult::moves`, a `std::vector`), and PrusaSlicer too. When
    /// it's full, it moves to a place twice as big, and both are in memory until that's done: for 16
    /// million moves, 1.5 GB more in 0.2 s on a Mac. A cancel can't interrupt it. So the list has to be
    /// able to take its share of what was taken since it began once more, or the slice stops before.
    private struct List {
        /// Bytes in a second that tell a list that grows from one that moves. On a Mac, OrcaSlicer fills
        /// its list with about 0.5 GB in a second and moves it with 7. PrusaSlicer takes up to 1.8 GB in a
        /// second for a panel with many small holes. A phone is slower at all of it. A move that's taken
        /// for growth stops the slice early, not late.
        private static let fastestGrowth = 2e9, slowestMove = 2e9

        /// What was there before the list, and what's left now.
        var before, available: Int64
        /// When `available` was last brought up to date.
        var updated: ContinuousClock.Instant
        /// What's left while the list moves, as of the last progress.
        var whileMoving: Int64

        /// Takes a reading, unless the list is moving. That passes, and what it takes for the moment
        /// doesn't count, for as long as the slowest move of such a list.
        ///
        /// The lowest reading tells, also while the list gives the old place back. More than there was
        /// before the list isn't from its move.
        mutating func read(_ latest: [(available: Int64, time: ContinuousClock.Instant)]) {
            guard let oldest = latest.first, let newest = latest.last,
                  let lowest = latest.map(\.available).min(), let highest = latest.map(\.available).max() else { return }
            let isMore = highest > before
            before = max(before, highest)
            let growth = Self.fastestGrowth * ((newest.time - oldest.time) / .seconds(1))
            let longestMove = Duration.seconds(Double(before - available) / Self.slowestMove)
            guard isMore || Double(highest - lowest) <= growth || newest.time - updated > longestMove else { return }
            (available, updated) = (highest, newest.time)
        }
    }

    /// Takes what the app may still use, in bytes, at each `MemoryLimitMonitor.interval`.
    mutating func read(_ available: Int64, at time: ContinuousClock.Instant) {
        if available > 0 { isKnown = true }
        latest.append((available, time))
        while latest.count > 1, time - latest[1].time >= Self.span { latest.removeFirst() }
        list?.read(latest)
    }

    /// The engine reported progress while its list grows. What's taken after the last report isn't
    /// expected to be taken again: most of it isn't the list's, though the last few layers may still be
    /// on their way into it.
    ///
    /// - Parameter share: How much of what was taken since the list began it may take once more, from 0
    ///   to 1 (``NativeEngine/init(entryPoint:resourcesDirectory:growsListFrom:takesAgain:)``).
    mutating func listProgress(share: Double) {
        guard let now = latest.last else { return }
        var list = self.list ?? List(before: now.available, available: now.available, updated: now.time,
                                     whileMoving: now.available)
        list.whileMoving = list.available - Int64(share * Double(list.before - list.available))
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
    /// The list's share, if the engine reported progress on its growing list since the last check. It
    /// isn't under `lock`: the engine's thread would wait for a `handler` that may wait for the engine.
    private let listShare = LockedValue<Double?>(nil)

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
        listShare.exchange(nil)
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
    /// account. For `share`, see ``MemoryOutlook/listProgress(share:)``.
    func listProgress(share: Double) {
        listShare.exchange(share)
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
        if let share = listShare.exchange(nil) { outlook.listProgress(share: share) }
        guard outlook.isLow else { return }
        timer.cancel()
        self.timer = nil
        handler()
    }

    deinit {
        timer?.cancel()
    }
}

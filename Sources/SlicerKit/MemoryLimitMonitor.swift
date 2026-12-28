// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation

/// Says when a slice should stop because the app comes close to its own memory limit, from readings
/// of what the app may still use.
struct MemoryOutlook {
    /// Below this, a slice stops. It goes on allocating until the next reading (`MemoryLimitMonitor.interval`)
    /// and until the engine notices the cancel (https://github.com/h3ckman/SlicerKit/issues/157).
    static let floor: Int64 = 128 << 20

    /// Whether a reading was above 0. Before that, 0 says that the process isn't an app; after it,
    /// that the app is over its limit (`os/proc.h`).
    private(set) var isKnown = false
    private var available: Int64 = 0

    /// Takes what the app may still use, in bytes.
    mutating func read(_ available: Int64) {
        if available > 0 { isKnown = true }
        self.available = available
    }

    /// The engine reported progress in the stage that writes the G-code.
    mutating func gcodeProgress() {}

    var isLow: Bool {
        isKnown && available < Self.floor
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
        outlook.read(available)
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
        outlook.read(available)
        guard outlook.isLow else { return }
        timer.cancel()
        self.timer = nil
        handler()
    }

    deinit {
        timer?.cancel()
    }
}

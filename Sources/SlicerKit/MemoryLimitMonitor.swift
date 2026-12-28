// SPDX-License-Identifier: MPL-2.0
import Dispatch
import Foundation

/// Calls `handler` when the app has almost used up its own memory limit, while started. The system
/// ends an app at that limit, also when the device has memory left, so ``MemoryPressureMonitor``
/// wouldn't hear of it.
final class MemoryLimitMonitor: @unchecked Sendable {
    /// What `os_proc_available_memory()` says: `nil` where the platform has no such limit.
    typealias Reading = @Sendable () -> Int64?

    static let interval = DispatchTimeInterval.milliseconds(50)
    static let floor: Int64 = 128 << 20

    private let read: Reading
    private let handler: @Sendable (_ available: Int64) -> Void
    private let lock = NSLock()
    private var timer: (any DispatchSourceTimer)?
    private var hasSeenMemory = false

    init(reading: @escaping Reading, handler: @escaping @Sendable (_ available: Int64) -> Void) {
        read = reading
        self.handler = handler
    }

    func start() {}

    func stop() {}
}

// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(os)
import os
#endif

/// Unified logging and signposts under the `SlicerKit` subsystem, so Console shows what
/// engines say and Instruments shows each request and stage on a timeline. Nothing on
/// platforms without `os` (Linux).
enum Instrumentation {
    static let subsystem = "SlicerKit"

    #if canImport(os)
    static let sessionLog = Logger(subsystem: subsystem, category: "Session")
    static let engineLog = Logger(subsystem: subsystem, category: "Engine")
    static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
    #endif

    enum Level { case debug, info, warning, error }

    /// A message from an engine's log callback.
    static func engine(_ level: Level, _ message: String, engine id: String) {
        #if canImport(os)
        switch level {
        case .debug: engineLog.debug("\(id, privacy: .public): \(message, privacy: .public)")
        case .info: engineLog.info("\(id, privacy: .public): \(message, privacy: .public)")
        case .warning: engineLog.warning("\(id, privacy: .public): \(message, privacy: .public)")
        case .error: engineLog.error("\(id, privacy: .public): \(message, privacy: .public)")
        }
        #endif
    }

    static func session(_ message: String) {
        #if canImport(os)
        sessionLog.info("\(message, privacy: .public)")
        #endif
    }

    /// An open signpost interval; `end()` closes it. Safe to end twice.
    final class Interval: @unchecked Sendable {
        #if canImport(os)
        private var state: OSSignpostIntervalState?
        private let name: StaticString
        #endif
        private let lock = NSLock()

        init(_ name: StaticString, _ detail: String) {
            #if canImport(os)
            self.name = name
            state = Instrumentation.signposter.beginInterval(name, id: Instrumentation.signposter.makeSignpostID(),
                                                             "\(detail, privacy: .public)")
            #endif
        }

        func end() {
            lock.lock()
            defer { lock.unlock() }
            #if canImport(os)
            if let state {
                Instrumentation.signposter.endInterval(name, state)
                self.state = nil
            }
            #endif
        }
    }

    /// The memory this process can still allocate before the system ends it, where the
    /// platform says (iOS, iPadOS, visionOS); `nil` elsewhere.
    static var availableMemory: Int64? {
        memoryUntilLimit.flatMap { $0 > 0 ? $0 : nil }
    }

    /// What `os_proc_available_memory()` says: 0 for a process that isn't an app, and for an app
    /// that's over its limit (`os/proc.h`). `nil` on platforms without it.
    static var memoryUntilLimit: Int64? {
        #if canImport(Darwin) && !os(macOS)
        return Int64(os_proc_available_memory())
        #else
        return nil
        #endif
    }
}

/// Calls `handler` when the system reports critical memory pressure, while started.
/// SlicingSession cancels the running slice then, before the system ends the app.
final class MemoryPressureMonitor: @unchecked Sendable {
    private let handler: @Sendable () -> Void
    #if canImport(Darwin)
    private var source: (any DispatchSourceMemoryPressure)?
    #endif
    private let lock = NSLock()

    init(handler: @escaping @Sendable () -> Void) {
        self.handler = handler
    }

    func start() {
        #if canImport(Darwin)
        lock.lock()
        defer { lock.unlock() }
        guard source == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .global(qos: .userInitiated))
        source.setEventHandler { [handler] in handler() }
        source.resume()
        self.source = source
        #endif
    }

    func stop() {
        #if canImport(Darwin)
        lock.lock()
        defer { lock.unlock() }
        source?.cancel()
        source = nil
        #endif
    }

    deinit {
        stop()
    }
}

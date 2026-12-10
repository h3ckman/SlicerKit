// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Slices a plate with an engine, reporting progress and results as an async sequence.
///
/// Shaped like RealityKit's `PhotogrammetrySession`: create a session, ask it to process
/// requests, and read ``outputs``.
///
/// ```swift
/// let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [modelURL]),
///                                  configuration: configuration)
/// try session.process(requests: [.gcode(to: outputURL)])
/// for try await output in session.outputs {
///     switch output {
///     case .requestProgress(_, let fractionComplete): progress = fractionComplete
///     case .requestComplete(_, .gcode(let file)): summary = file.estimate
///     case .requestError(_, let error): failure = error
///     case .processingComplete, .processingCancelled: return
///     default: break
///     }
/// }
/// ```
///
/// The engine's blocking `job_run` runs on a thread the session owns, never on Swift's
/// cooperative pool or the main actor. One `process(requests:)` call runs at a time.
///
/// TODO(M1): `estimate()` (job_estimate + available memory), memory-pressure cancel,
/// signposts per stage, and the `.resolvedSettings` and `.preview` requests.
public final class SlicingSession: Sendable {
    /// Everything the session reports, in order. Iterate it once.
    public let outputs: Outputs
    /// The work of the current `process(requests:)` call, for `ProgressView` or as a child
    /// of a background task's progress. 1,000 units per request.
    public let progress: Progress
    /// The engine this session slices with.
    public let engine: EngineDescriptor

    private let state: State

    /// Creates a session and starts the engine.
    ///
    /// - Throws: ``Error/engineUnavailable(_:)`` when the engine can't be used,
    ///   ``Error/emptyPlate`` for a plate without models, ``Error/engine(message:)`` when
    ///   the engine fails to start.
    public init(engine: some SlicingEngine, plate: Plate, configuration: Configuration) throws {
        if case .unavailable(let reason) = engine.availability {
            throw Error.engineUnavailable(reason)
        }
        guard !plate.models.isEmpty else {
            throw Error.emptyPlate
        }
        let profiles: [ProfileSource?] = [configuration.printer?.source, configuration.process?.source,
                                          configuration.filament?.source]
        if profiles.contains(where: { $0 != nil }) {
            guard let source = profiles[0], profiles.allSatisfy({ $0 == source }) else {
                throw Error.engine(message: "The printer, process, and filament must all come from one profile library.")
            }
            guard source.engineID == engine.descriptor.id else {
                throw Error.engine(message: "The profiles belong to another slicer (\(source.engineID)).")
            }
        }
        let instance = try EngineInstance(library: engine.nativeEngine.library,
                                          maximumThreadCount: configuration.maximumThreadCount)
        let (stream, continuation) = AsyncThrowingStream<Output, any Swift.Error>.makeStream()
        let progress = Progress(totalUnitCount: 0)
        self.outputs = Outputs(stream: stream)
        self.progress = progress
        self.engine = engine.descriptor
        self.state = State(instance: instance, plate: plate, configuration: configuration,
                           descriptor: engine.descriptor, progress: progress, continuation: continuation)
    }

    /// Whether a `process(requests:)` call is still running.
    public var isProcessing: Bool { state.isProcessing }

    /// Starts processing `requests` in order. Results arrive on ``outputs``, ending with
    /// ``Output/processingComplete`` or ``Output/processingCancelled``.
    ///
    /// - Throws: ``Error/alreadyProcessing`` if an earlier call hasn't finished.
    public func process(requests: [Request]) throws {
        try state.begin(requestCount: requests.count)
        let state = self.state
        let thread = Thread { state.run(requests) }
        thread.name = "SlicerKit engine (\(engine.id))"
        thread.stackSize = 8 << 20  // libslic3r recurses deeply; 512 KiB secondary-thread stacks are too small
        thread.start()
    }

    /// Cancels the running `process(requests:)` call, if any. Returns at once; the outputs
    /// end with ``Output/processingCancelled``.
    public func cancel() {
        state.cancel()
    }

    /// Slices `plate` into a G-code file at `url`: the common case in one call.
    ///
    /// Cancelling the calling task cancels the slice and throws `CancellationError`.
    public static func slice(_ plate: Plate, with engine: some SlicingEngine,
                             configuration: Configuration, to url: URL) async throws -> GCodeFile {
        let session = try SlicingSession(engine: engine, plate: plate, configuration: configuration)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try session.process(requests: [.gcode(to: url)])
            var file: GCodeFile?
            for try await output in session.outputs {
                switch output {
                case .requestComplete(_, .gcode(let result)):
                    file = result
                case .requestError(_, let error):
                    throw error
                case .processingCancelled:
                    throw CancellationError()
                case .processingComplete:
                    if let file { return file }
                    throw Error.engine(message: "The engine finished without a result.")
                default:
                    continue
                }
            }
            throw CancellationError()
        } onCancel: {
            session.cancel()
        }
    }
}

// MARK: - Nested types

extension SlicingSession {
    /// What to slice with: a printer, process, and filament from one engine's
    /// ``ProfileLibrary``, plus engine-native overrides.
    ///
    /// TODO(M1): `common` settings, `thumbnails`, and `carried(to:)` (design.md › Swift API).
    public struct Configuration: Sendable, Hashable {
        /// The printer, process, and filament. All three or none: without profiles (an
        /// engine with no profile format, such as the test engine) the overrides are the
        /// whole engine configuration.
        public var printer: PrinterProfile?
        public var process: ProcessProfile?
        public var filament: FilamentProfile?
        /// Engine-native settings applied after the profiles. An unknown key is an error.
        public var overrides: [SettingKey: String] = [:]
        /// Label objects for Klipper's exclude_object.
        public var labelsObjects = true
        /// Caps the engine's worker threads; lower it when the device runs hot.
        public var maximumThreadCount: Int?

        /// A configuration from profiles in one engine's library.
        public init(printer: PrinterProfile, process: ProcessProfile, filament: FilamentProfile) {
            self.printer = printer
            self.process = process
            self.filament = filament
        }

        /// A configuration without profiles: the overrides are the engine's whole configuration.
        public init() {}
    }

    /// Something to produce. TODO(M1): `.resolvedSettings` and `.preview`.
    public enum Request: Sendable, Hashable {
        /// A G-code file written to the URL.
        case gcode(to: URL)
    }

    /// What a request produced.
    public enum Result: Sendable {
        case gcode(GCodeFile)
    }

    /// Detail about the work in progress.
    public struct ProgressInfo: Sendable, Hashable {
        /// The engine's current stage, if it reports one. TODO(M1): estimated time remaining.
        public var stage: Stage?

        public init(stage: Stage?) {
            self.stage = stage
        }
    }

    /// A slicing stage. Stable identifiers from the engine, never display text; localize
    /// them for the UI.
    public struct Stage: RawRepresentable, Hashable, Sendable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let prepare = Stage(rawValue: "prepare")
        public static let slice = Stage(rawValue: "slice")
        public static let perimeters = Stage(rawValue: "perimeters")
        public static let infill = Stage(rawValue: "infill")
        public static let supports = Stage(rawValue: "supports")
        public static let gcode = Stage(rawValue: "gcode")
    }

    /// Something the engine noticed that didn't stop the slice.
    public struct Warning: Sendable, Hashable {
        /// A stable identifier from the engine.
        public var code: String
        public var message: String
        /// Names of the objects concerned, if any.
        public var objects: [String]

        public init(code: String, message: String, objects: [String]) {
            self.code = code
            self.message = message
            self.objects = objects
        }
    }

    /// One event from the session.
    public enum Output: Sendable {
        case requestProgress(Request, fractionComplete: Double)
        case requestProgressInfo(Request, ProgressInfo)
        case requestComplete(Request, Result)
        case requestError(Request, any Swift.Error)
        case warning(Warning)
        case processingComplete
        case processingCancelled
    }

    /// The session's events as an async sequence.
    public struct Outputs: AsyncSequence, Sendable {
        public typealias Element = Output

        let stream: AsyncThrowingStream<Output, any Swift.Error>

        public struct AsyncIterator: AsyncIteratorProtocol {
            var base: AsyncThrowingStream<Output, any Swift.Error>.AsyncIterator

            public mutating func next() async throws -> Output? {
                try await base.next()
            }
        }

        public func makeAsyncIterator() -> AsyncIterator {
            AsyncIterator(base: stream.makeAsyncIterator())
        }
    }

    /// Why slicing failed.
    public enum Error: Swift.Error, LocalizedError, Sendable, Equatable {
        case engineUnavailable(EngineAvailability.Reason)
        case unsupported(EngineCapability)
        case unreadableModel(URL)
        case emptyPlate
        case outsideBuildVolume(object: String)
        case unknownSetting(SettingKey)
        case invalidSetting(SettingKey, reason: String)
        case insufficientMemory(estimated: Int64, available: Int64)
        case pathConflict(objects: [String], height: Double)
        /// `process(requests:)` was called while an earlier call was still running.
        case alreadyProcessing
        case engine(message: String)

        // TODO(M1): Localizable.xcstrings and recovery suggestions.
        public var errorDescription: String? {
            switch self {
            case .engineUnavailable(let reason):
                return "The slicer can't be used (\(reason))."
            case .unsupported(let capability):
                return "The slicer doesn't support \(capability.rawValue)."
            case .unreadableModel(let url):
                return "The model \(url.lastPathComponent) can't be read."
            case .emptyPlate:
                return "The plate has no models."
            case .outsideBuildVolume(let object):
                return "\(object.isEmpty ? "An object" : object) is outside the printer's build volume."
            case .unknownSetting(let key):
                return "The slicer has no setting named \(key.rawValue)."
            case .invalidSetting(let key, let reason):
                return "The setting \(key.rawValue) is invalid: \(reason)"
            case .insufficientMemory:
                return "There isn't enough memory to slice this plate."
            case .pathConflict(let objects, let height):
                return "Objects collide at \(height) mm: \(objects.joined(separator: ", "))."
            case .alreadyProcessing:
                return "The session is already slicing."
            case .engine(let message):
                return message
            }
        }
    }
}

// MARK: - State

extension SlicingSession {
    /// Shared between the session, its engine thread, and `cancel()`. The mutable fields are
    /// guarded by `lock`; everything else is immutable.
    final class State: @unchecked Sendable {
        let instance: EngineInstance
        let plate: Plate
        let configuration: Configuration
        let descriptor: EngineDescriptor
        let progress: Progress
        let continuation: AsyncThrowingStream<Output, any Swift.Error>.Continuation

        private let lock = NSLock()
        private var processing = false
        private var cancelRequested = false
        private var currentJob: OpaquePointer?

        init(instance: EngineInstance, plate: Plate, configuration: Configuration, descriptor: EngineDescriptor,
             progress: Progress, continuation: AsyncThrowingStream<Output, any Swift.Error>.Continuation) {
            self.instance = instance
            self.plate = plate
            self.configuration = configuration
            self.descriptor = descriptor
            self.progress = progress
            self.continuation = continuation
        }

        deinit {
            continuation.finish()
        }

        private func locked<T>(_ body: () throws -> T) rethrows -> T {
            lock.lock()
            defer { lock.unlock() }
            return try body()
        }

        var isProcessing: Bool { locked { processing } }

        func begin(requestCount: Int) throws {
            try locked {
                guard !processing else { throw Error.alreadyProcessing }
                processing = true
                cancelRequested = false
            }
            progress.totalUnitCount = Int64(max(requestCount, 1)) * 1_000
            progress.completedUnitCount = 0
        }

        func cancel() {
            locked {
                guard processing else { return }
                cancelRequested = true
                if let job = currentJob {
                    instance.table.pointee.job_cancel?(job)
                }
            }
        }

        /// The engine thread's body.
        func run(_ requests: [Request]) {
            for (index, request) in requests.enumerated() {
                if locked({ cancelRequested }) {
                    return end(cancelled: true)
                }
                switch request {
                case .gcode(let url):
                    switch slice(to: url, request: request, index: index) {
                    case .finished(let file):
                        continuation.yield(.requestComplete(request, .gcode(file)))
                    case .cancelled:
                        return end(cancelled: true)
                    case .failed(let error):
                        continuation.yield(.requestError(request, error))
                    }
                }
                progress.completedUnitCount = Int64(index + 1) * 1_000
            }
            end(cancelled: false)
        }

        private func end(cancelled: Bool) {
            locked {
                processing = false
                cancelRequested = false
            }
            continuation.yield(cancelled ? .processingCancelled : .processingComplete)
        }

        private enum SliceOutcome {
            case finished(GCodeFile)
            case cancelled
            case failed(Error)
        }

        private func slice(to url: URL, request: Request, index: Int) -> SliceOutcome {
            let threads = configuration.maximumThreadCount ?? ProcessInfo.processInfo.activeProcessorCount
            let config: [String: String]
            if let printer = configuration.printer, let process = configuration.process,
               let filament = configuration.filament {
                do {
                    config = try instance.resolvedConfiguration(printer: printer, process: process, filament: filament,
                                                                overrides: configuration.overrides)
                } catch {
                    return .failed(error)
                }
            } else {
                config = Dictionary(uniqueKeysWithValues: configuration.overrides.map { ($0.key.rawValue, $0.value) })
            }
            let document = JobDocument(
                config: config,
                objects: plate.models.map { .init(name: $0.name, path: $0.url.path, copies: $0.copies) },
                outputs: .init(gcodePath: url.path),
                options: .init(labelObjects: configuration.labelsObjects, thumbnails: [], maximumThreadCount: threads))
            let json: String
            do {
                json = try ABIJSON.encode(document)
            } catch {
                return .failed(.engine(message: "Couldn't encode the job: \(error)"))
            }

            let base = Int64(index) * 1_000
            let lastStage = LockedValue<String?>(nil)
            let observer = JobObserver { [continuation, progress] fraction, stage in
                let fraction = min(max(fraction, 0), 1)
                progress.completedUnitCount = base + Int64(fraction * 1_000)
                if let stage, lastStage.exchange(stage) != stage {
                    continuation.yield(.requestProgressInfo(request, ProgressInfo(stage: Stage(rawValue: stage))))
                }
                continuation.yield(.requestProgress(request, fractionComplete: fraction))
            }
            let outcome = instance.runJob(json, plate: plate, observer: observer,
                                          register: { job in
                                              locked {
                                                  if cancelRequested { return false }
                                                  currentJob = job
                                                  return true
                                              }
                                          },
                                          unregister: { locked { currentJob = nil } })
            switch outcome {
            case .cancelled:
                return .cancelled
            case .failed(let error):
                return .failed(error)
            case .finished(let result):
                let warnings = result.warnings.map {
                    Warning(code: $0.code, message: $0.message, objects: $0.objects ?? [])
                }
                for warning in warnings {
                    continuation.yield(.warning(warning))
                }
                return .finished(GCodeFile(
                    url: url,
                    estimate: PrintEstimate(duration: .seconds(result.statistics.durationSeconds),
                                            filamentMillimeters: result.statistics.filamentMillimeters,
                                            filamentGrams: result.statistics.filamentGrams),
                    layerCount: result.statistics.layers,
                    warnings: warnings,
                    engine: descriptor,
                    kitVersion: SlicerKitInfo.version))
            }
        }
    }
}

/// A small lock-protected box for values the engine thread's callbacks share.
final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    /// Stores `newValue` and returns the old value.
    func exchange(_ newValue: Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        let old = value
        value = newValue
        return old
    }
}

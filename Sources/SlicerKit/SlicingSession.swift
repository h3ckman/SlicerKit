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
/// let estimate = try await session.estimate()
/// if !estimate.fitsInMemory { guard await confirmSlicingAnyway() else { return } }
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
/// The engine's blocking work runs on a thread the session owns, never on Swift's
/// cooperative pool or the main actor. One `process(requests:)` call runs at a time.
/// While it runs, it's cancelled with ``Error/insufficientMemory(estimated:available:)`` when the app
/// comes close to its own memory limit, when a slice's G-code may not fit under that limit, or when the
/// device is critically low on memory, rather than letting the system end the app. Each request and
/// engine stage is a signpost interval (subsystem `SlicerKit`), so Instruments shows the timeline.
public final class SlicingSession: Sendable {
    /// Everything the session reports, in order. Iterate it once.
    public let outputs: Outputs
    /// The work of the current `process(requests:)` call, for `ProgressView` or as a child
    /// of a background task's progress. 1,000 units per request.
    public let progress: Progress
    /// The engine this session slices with.
    public let engine: EngineDescriptor

    /// Not private, for tests of what happens at the same time.
    let state: State

    /// Creates a session and starts the engine.
    ///
    /// - Throws: ``Error/engineUnavailable(_:)`` when the engine can't be used,
    ///   ``Error/emptyPlate`` for a plate without models, ``Error/unsupported(_:)`` when the
    ///   plate or configuration needs something the engine lacks (a model format, in-memory
    ///   meshes, thumbnails), ``Error/engine(message:)`` when the engine fails to start.
    public convenience init(engine: some SlicingEngine, plate: Plate, configuration: Configuration) throws {
        try self.init(engine: engine, plate: plate, configuration: configuration,
                      memoryReading: { Instrumentation.memoryUntilLimit })
    }

    /// `memoryReading` says what the app may still use of its own memory limit, for tests to make up.
    init(engine: some SlicingEngine, plate: Plate, configuration: Configuration,
         memoryReading: @escaping MemoryLimitMonitor.Reading) throws {
        if case .unavailable(let reason) = engine.availability {
            throw Error.engineUnavailable(reason)
        }
        guard !plate.models.isEmpty else {
            throw Error.emptyPlate
        }
        let capabilities = engine.descriptor.capabilities
        for needed in plate.requiredCapabilities where !capabilities.contains(needed) {
            throw Error.unsupported(needed)
        }
        if !configuration.thumbnails.isEmpty, !capabilities.contains(.thumbnails) {
            throw Error.unsupported(.thumbnails)
        }
        try configuration.checkProfiles(for: engine.descriptor.id)
        let instance = try EngineInstance(library: engine.nativeEngine.library,
                                          maximumThreadCount: configuration.maximumThreadCount)
        let (stream, continuation) = AsyncThrowingStream<Output, any Swift.Error>.makeStream()
        let progress = Progress(totalUnitCount: 0)
        self.outputs = Outputs(stream: stream)
        self.progress = progress
        self.engine = engine.descriptor
        self.state = State(instance: instance, plate: plate, configuration: configuration,
                           descriptor: engine.descriptor, progress: progress, continuation: continuation,
                           memoryReading: memoryReading)
    }

    /// Whether a `process(requests:)` call is still running.
    public var isProcessing: Bool { state.isProcessing }

    /// Starts processing `requests` in order. Results arrive on ``outputs``, ending with
    /// ``Output/processingComplete`` or ``Output/processingCancelled``.
    ///
    /// One slice runs at a time in an app, whichever engine it's for: a second session's waits
    /// for its turn.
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
        state.cancel(.caller)
    }

    /// What slicing this plate will take, before committing to it: triangles, instances,
    /// and the expected peak memory against what the app can still use.
    ///
    /// Engines with the ``EngineCapability/estimate`` capability estimate it themselves;
    /// for others SlicerKit counts the triangles and applies a conservative rule of thumb.
    /// Waits while a `process(requests:)` call is running.
    public func estimate() async throws -> Estimate {
        let state = self.state
        return try await EngineThread.run(named: "SlicerKit estimate (\(engine.id))") { try state.estimate() }
    }

    /// Acts as if the system reported critical memory pressure, for tests.
    @_spi(Testing) public func simulateMemoryPressure() {
        state.cancel(.memoryPressure)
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
    /// ``ProfileLibrary``, common settings, and engine-native overrides.
    ///
    /// Settings apply in order: the profiles, then ``common``, then ``overrides``.
    public struct Configuration: Sendable, Hashable {
        /// The printer, process, and filament. All three or none: without profiles (an
        /// engine with no profile format) the settings are the whole engine configuration.
        public var printer: PrinterProfile?
        public var process: ProcessProfile?
        public var filament: FilamentProfile?
        /// Settings that mean the same in every engine; they survive ``carried(to:)``.
        public var common: [CommonSetting: SettingValue] = [:]
        /// Engine-native settings, checked against the engine's ``SettingsSchema``.
        public var overrides: [SettingKey: String] = [:]
        /// Label objects for Klipper's exclude_object.
        public var labelsObjects = true
        /// Preview images to embed in the G-code (capability ``EngineCapability/thumbnails``).
        public var thumbnails: [ThumbnailSpecification] = []
        /// Caps the engine's worker threads; lower it when the device runs hot
        /// (`ProcessInfo.thermalState`) or in Low Power Mode.
        public var maximumThreadCount: Int?

        /// A configuration from profiles in one engine's library.
        public init(printer: PrinterProfile, process: ProcessProfile, filament: FilamentProfile) {
            self.printer = printer
            self.process = process
            self.filament = filament
        }

        /// A configuration without profiles: common settings and overrides are the engine's
        /// whole configuration.
        public init() {}
    }

    /// A preview image to embed in the G-code, as printers' screens and hosts show them.
    public struct ThumbnailSpecification: Sendable, Hashable {
        public enum Format: String, Sendable, Hashable {
            case png, jpg, qoi
        }

        public var width: Int
        public var height: Int
        public var format: Format

        public init(width: Int, height: Int, format: Format = .png) {
            self.width = width
            self.height = height
            self.format = format
        }
    }

    /// Something to produce.
    public enum Request: Sendable, Hashable {
        /// A G-code file written to the URL.
        case gcode(to: URL)
        /// The flattened configuration the engine slices with, and its hash.
        case resolvedSettings
        /// The G-code parsed for previewing: the file of an earlier `.gcode` request in the
        /// same call, or a slice into the session's temporary folder.
        case preview
    }

    /// What a request produced.
    public enum Result: Sendable {
        case gcode(GCodeFile)
        case resolvedSettings(ResolvedSettings)
        case preview(GCodeDocument)
    }

    /// The flattened engine configuration: profiles resolved, common settings and
    /// overrides applied. Its hash goes into every ``GCodeFile``.
    public struct ResolvedSettings: Sendable, Hashable {
        public var values: [SettingKey: String]
        /// SHA-256 (hex) of the values as sorted JSON.
        public var sha256: String

        public init(values: [SettingKey: String], sha256: String) {
            self.values = values
            self.sha256 = sha256
        }
    }

    /// What slicing a plate will take (``SlicingSession/estimate()``).
    public struct Estimate: Sendable, Hashable {
        /// Triangles on the plate, each model counted once.
        public var triangleCount: Int
        /// Instances to print (copies included).
        public var objectCount: Int
        /// The expected peak memory of the slice, in bytes.
        public var peakMemory: Int64
        /// What the app can still allocate, where the platform says (iOS, iPadOS); `nil` elsewhere.
        public var availableMemory: Int64?
        /// Whether the engine made the estimate, rather than SlicerKit's rule of thumb.
        public var isFromEngine: Bool
        /// The engine's remarks, if any.
        public var notes: [String]

        public init(triangleCount: Int, objectCount: Int, peakMemory: Int64, availableMemory: Int64?,
                    isFromEngine: Bool, notes: [String]) {
            self.triangleCount = triangleCount
            self.objectCount = objectCount
            self.peakMemory = peakMemory
            self.availableMemory = availableMemory
            self.isFromEngine = isFromEngine
            self.notes = notes
        }

        /// Whether the slice should fit in the memory the app has now.
        public var fitsInMemory: Bool {
            availableMemory.map { peakMemory <= $0 } ?? true
        }
    }

    /// Detail about the work in progress.
    public struct ProgressInfo: Sendable, Hashable {
        /// The engine's current stage, if it reports one.
        public var stage: Stage?

        public init(stage: Stage?) {
            self.stage = stage
        }
    }

    /// A slicing stage. Stable identifiers from the engine, never display text; show
    /// ``localizedName``.
    public struct Stage: RawRepresentable, Hashable, Sendable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let prepare = Stage(rawValue: "prepare")
        public static let slice = Stage(rawValue: "slice")
        public static let perimeters = Stage(rawValue: "perimeters")
        public static let infill = Stage(rawValue: "infill")
        public static let supports = Stage(rawValue: "supports")
        public static let gcode = Stage(rawValue: "gcode")

        /// The stage's name for people; an unknown stage shows its identifier.
        public var localizedName: String {
            switch self {
            case .prepare: Localized.string("stage.prepare", default: "Preparing")
            case .slice: Localized.string("stage.slice", default: "Slicing")
            case .perimeters: Localized.string("stage.perimeters", default: "Walls")
            case .infill: Localized.string("stage.infill", default: "Infill")
            case .supports: Localized.string("stage.supports", default: "Supports")
            case .gcode: Localized.string("stage.gcode", default: "Writing G-code")
            default: rawValue
            }
        }
    }

    /// Something the engine noticed that didn't stop the slice.
    public struct Warning: Sendable, Hashable {
        /// A stable identifier from the engine; `setting:<key>` for an issue with a setting.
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

    /// Why the engine couldn't slice a plate it accepted: what it found, where, and in which
    /// objects, for an app to show next to the model.
    public struct Problem: Sendable, Hashable {
        /// A stable identifier from the engine, such as `empty_first_layer`.
        public var code: String
        /// The engine's explanation, in English.
        public var message: String
        /// Names of the plate's objects concerned, if the engine said.
        public var objects: [String]
        /// The height in millimeters where the problem is, if the engine said.
        public var height: Double?
        /// The setting at fault, if the engine said.
        public var setting: SettingKey?

        public init(code: String, message: String, objects: [String] = [], height: Double? = nil, setting: SettingKey? = nil) {
            self.code = code
            self.message = message
            self.objects = objects
            self.height = height
            self.setting = setting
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
        /// The plate or configuration needs something the engine doesn't offer.
        case unsupported(EngineCapability)
        /// The engine has no setting that a common setting maps to.
        case unsupportedSetting(CommonSetting)
        case unreadableModel(URL)
        case emptyPlate
        case outsideBuildVolume(object: String)
        case unknownSetting(SettingKey)
        case invalidSetting(SettingKey, reason: String)
        /// The slice needs, or may need, more memory than the app has: `estimated` is what it was expected to
        /// take, `available` what the app could use when it began. 0 where unknown. A slice can take
        /// more than its estimate, so `estimated` may be the lower one.
        case insufficientMemory(estimated: Int64, available: Int64)
        case pathConflict(objects: [String], height: Double)
        /// The engine accepted the plate but couldn't slice it, and said why.
        case unprintable(Problem)
        /// `process(requests:)` was called while an earlier call was still running.
        case alreadyProcessing
        case engine(message: String)

        public var errorDescription: String? {
            switch self {
            case .engineUnavailable(.abiMismatch):
                Localized.string("error.engineUnavailable.abiMismatch", default: "The slicer was built for another version of SlicerKit.")
            case .engineUnavailable(.missingResources):
                Localized.string("error.engineUnavailable.missingResources", default: "The slicer’s resources are missing.")
            case .engineUnavailable(.invalidDescriptor):
                Localized.string("error.engineUnavailable.invalidDescriptor", default: "The slicer didn’t describe itself correctly.")
            case .unsupported(let capability):
                Localized.string("error.unsupported", default: "The slicer doesn’t support %@.", capability.rawValue)
            case .unsupportedSetting(let setting):
                Localized.string("error.unsupportedSetting", default: "The slicer has no setting for %@.", setting.rawValue)
            case .unreadableModel(let url):
                Localized.string("error.unreadableModel", default: "The model %@ can’t be read.", url.lastPathComponent)
            case .emptyPlate:
                Localized.string("error.emptyPlate", default: "The plate has no models.")
            case .outsideBuildVolume(let object) where object.isEmpty:
                Localized.string("error.outsideBuildVolume.unnamed", default: "An object is outside the printer’s build volume.")
            case .outsideBuildVolume(let object):
                Localized.string("error.outsideBuildVolume", default: "%@ is outside the printer’s build volume.", object)
            case .unknownSetting(let key):
                Localized.string("error.unknownSetting", default: "The slicer has no setting named %@.", key.rawValue)
            case .invalidSetting(let key, let reason):
                Localized.string("error.invalidSetting", default: "The setting %1$@ is invalid: %2$@", key.rawValue, reason)
            case .insufficientMemory:
                Localized.string("error.insufficientMemory", default: "There isn’t enough memory to slice this plate.")
            case .pathConflict(let objects, let height):
                Localized.string("error.pathConflict", default: "Objects collide at %1$@ mm: %2$@.",
                                 SettingsSchema.Setting.format(height), objects.joined(separator: ", "))
            case .alreadyProcessing:
                Localized.string("error.alreadyProcessing", default: "The session is already slicing.")
            case .unprintable(let problem):
                problem.message
            case .engine(let message):
                message
            }
        }

        public var failureReason: String? {
            switch self {
            case .insufficientMemory(let estimated, let available) where available > 0 && estimated > available:
                Localized.string("reason.insufficientMemory", default: "The slice needs about %1$@; %2$@ is available.",
                                 Localized.bytes(estimated), Localized.bytes(available))
            case .unprintable(let problem):
                problem.height.map {
                    Localized.string("reason.unprintable.height", default: "The problem is at %@ mm.", SettingsSchema.Setting.format($0))
                }
            default:
                nil
            }
        }

        public var recoverySuggestion: String? {
            switch self {
            case .engineUnavailable:
                Localized.string("recovery.engineUnavailable", default: "Update the app, or choose another slicer.")
            case .unsupported, .unsupportedSetting:
                Localized.string("recovery.unsupported", default: "Choose another slicer, or leave this out.")
            case .unreadableModel:
                Localized.string("recovery.unreadableModel", default: "Check that the file is a complete STL, 3MF, or OBJ model.")
            case .emptyPlate:
                Localized.string("recovery.emptyPlate", default: "Add a model to the plate.")
            case .outsideBuildVolume:
                Localized.string("recovery.outsideBuildVolume", default: "Move or scale the object so it fits the printer.")
            case .unknownSetting, .invalidSetting:
                Localized.string("recovery.setting", default: "Check the setting’s value in the slicer’s settings.")
            case .insufficientMemory:
                Localized.string("recovery.insufficientMemory",
                                 default: "Try fewer objects, a simplified model, or supports off; close other apps and try again.")
            case .pathConflict:
                Localized.string("recovery.pathConflict", default: "Move the objects apart.")
            case .alreadyProcessing:
                Localized.string("recovery.alreadyProcessing", default: "Wait for the current slice to finish, or cancel it.")
            case .unprintable(let problem) where problem.code == "empty_first_layer":
                Localized.string("recovery.emptyFirstLayer",
                                 default: "Make sure the model rests flat on the bed, or turn on supports.")
            case .unprintable, .engine:
                nil
            }
        }
    }
}

// MARK: - State

extension SlicingSession {
    /// Shared between the session, its engine threads, and `cancel()`. The mutable fields are
    /// guarded by `lock`; `engineLock` keeps the engine instance to one thread at a time.
    final class State: @unchecked Sendable {
        /// Who asked for the cancel. A later case takes the place of an earlier one, never the other way.
        enum CancelRequest: Int {
            /// The app comes close to its own memory limit. That's over once the work has ended, since
            /// it gives its memory back.
            case memoryLimit
            /// The device is critically low on memory.
            case memoryPressure
            /// A person, or the app: whatever memory does, it's their cancel.
            case caller
        }

        let instance: EngineInstance
        let plate: Plate
        let configuration: Configuration
        let descriptor: EngineDescriptor
        let progress: Progress
        let continuation: AsyncThrowingStream<Output, any Swift.Error>.Continuation
        private let memoryReading: MemoryLimitMonitor.Reading
        private var pressureMonitor: MemoryPressureMonitor?
        private var limitMonitor: MemoryLimitMonitor?

        private let lock = NSLock()
        private let engineLock = NSLock()
        private var processing = false
        private var cancelRequest: CancelRequest?
        private var currentJob: OpaquePointer?
        private var currentParse: Task<Void, Never>?
        private var resolved: (settings: ResolvedSettings, warnings: [Warning])?
        private var lastEstimate: Int64?
        /// What there was when the work that's running began. Read again after a cancel, the
        /// available memory would include what the slice gave back.
        private var figuresAtStart: MemoryFigures?

        init(instance: EngineInstance, plate: Plate, configuration: Configuration, descriptor: EngineDescriptor,
             progress: Progress, continuation: AsyncThrowingStream<Output, any Swift.Error>.Continuation,
             memoryReading: @escaping MemoryLimitMonitor.Reading) {
            self.instance = instance
            self.plate = plate
            self.configuration = configuration
            self.descriptor = descriptor
            self.progress = progress
            self.continuation = continuation
            self.memoryReading = memoryReading
            pressureMonitor = MemoryPressureMonitor { [weak self] in
                self?.cancel(.memoryPressure)
            }
            limitMonitor = MemoryLimitMonitor(reading: memoryReading) { [weak self] in
                self?.cancel(.memoryLimit)
            }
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
                cancelRequest = nil
                figuresAtStart = nil
            }
            progress.totalUnitCount = Int64(max(requestCount, 1)) * 1_000
            progress.completedUnitCount = 0
            pressureMonitor?.start()
        }

        /// Cancels what's running. One locked section, so no other request comes between the parts.
        func cancel(_ request: CancelRequest) {
            let isFirst: Bool? = locked {
                guard processing else { return nil }
                let earlier = cancelRequest
                guard request.rawValue > earlier?.rawValue ?? -1 else { return nil }
                cancelRequest = request
                if let job = currentJob {
                    instance.table.pointee.job_cancel?(job)
                }
                currentParse?.cancel()
                return earlier == nil
            }
            guard let isFirst else { return }
            if isFirst {
                switch request {
                case .memoryLimit: Instrumentation.session("The app has almost used up its memory limit: cancelling the slice")
                case .memoryPressure: Instrumentation.session("Critical memory pressure: cancelling the slice")
                case .caller: break
                }
            }
            SliceTurn.shared.wakeWaiting()
        }

        /// Call it when work has ended other than by a cancel: one for the app's memory limit that came
        /// too late to stop it doesn't count for the next request.
        private func withdrawLimitCancel() {
            locked {
                if cancelRequest == .memoryLimit { cancelRequest = nil }
            }
        }

        // MARK: Settings

        /// The flattened configuration and the engine's warnings about it, worked out once.
        /// Call with `engineLock` held.
        func resolvedSettings() throws(Error) -> (settings: ResolvedSettings, warnings: [Warning]) {
            if let resolved = locked({ resolved }) { return resolved }
            let result = try instance.resolvedSettings(for: configuration)
            locked { resolved = result }
            return result
        }

        private func jobDocument(config: [SettingKey: String], gcodePath: String) -> JobDocument {
            let threads = configuration.maximumThreadCount ?? ProcessInfo.processInfo.activeProcessorCount
            let names = plate.engineNames
            let objects = plate.models.enumerated().map { index, model -> JobDocument.Object in
                let transform = model.transform == .identity ? nil : model.transform.elements.map(Double.init)
                switch model.source {
                case .file(let url):
                    return .init(name: names[index], path: url.path, mesh: nil, transform: transform, copies: model.copies)
                case .mesh:
                    return .init(name: names[index], path: nil, mesh: EngineInstance.meshName(index), transform: transform,
                                 copies: model.copies)
                }
            }
            return JobDocument(
                config: Dictionary(uniqueKeysWithValues: config.map { ($0.key.rawValue, $0.value) }),
                objects: objects,
                outputs: .init(gcodePath: gcodePath),
                options: .init(labelObjects: configuration.labelsObjects,
                               thumbnails: configuration.thumbnails.map { .init(width: $0.width, height: $0.height,
                                                                                format: $0.format.rawValue) },
                               maximumThreadCount: max(threads, 1)))
        }

        private func encode(_ document: JobDocument) throws(Error) -> String {
            do {
                return try ABIJSON.encode(document)
            } catch {
                throw .engine(message: "Couldn’t encode the job: \(error)")
            }
        }

        // MARK: Estimate

        func estimate() throws(Error) -> Estimate {
            engineLock.lock()
            defer { engineLock.unlock() }
            let settings = try resolvedSettings().settings
            let path = instance.temporaryDirectory.appendingPathComponent("estimate.gcode").path
            let json = try encode(jobDocument(config: settings.values, gcodePath: path))
            let job: OpaquePointer
            switch instance.createJob(json, plate: plate, memory: memoryFigures) {
            case .success(let created): job = created
            case .failure(let error): throw error
            }
            defer { instance.destroyJob(job) }
            let instances = plate.models.reduce(0) { $0 + $1.copies }
            let result: Estimate
            if descriptor.capabilities.contains(.estimate), let document = try instance.estimate(job) {
                result = Estimate(triangleCount: document.triangles, objectCount: document.objects,
                                  peakMemory: document.peakBytesEstimate, availableMemory: availableMemory,
                                  isFromEngine: true, notes: document.notes)
            } else {
                // libslic3r-class engines: a fixed working set plus about 1 KiB per triangle.
                let triangles = plate.triangleCount()
                result = Estimate(triangleCount: triangles, objectCount: instances,
                                  peakMemory: 64 << 20 + Int64(triangles) * 1024,
                                  availableMemory: availableMemory, isFromEngine: false, notes: [])
            }
            locked { lastEstimate = result.peakMemory }
            return result
        }

        private var availableMemory: Int64? {
            memoryReading().flatMap { $0 > 0 ? $0 : nil }
        }

        private var memoryFigures: MemoryFigures {
            MemoryFigures(estimated: locked { lastEstimate } ?? 0, available: availableMemory ?? 0)
        }

        /// Runs `work`, and cancels it when the app comes close to its memory limit. Work that waits
        /// for its turn isn't watched: the memory that's low then is another slice's.
        private func watchingMemoryLimit<T>(estimate: Int64?, _ work: (MemoryFigures) -> T) -> T {
            defer { limitMonitor?.stop() }
            let figures = MemoryFigures(estimated: estimate ?? 0, available: limitMonitor?.start() ?? 0)
            locked { figuresAtStart = figures }
            return work(figures)
        }

        // MARK: Running

        /// The engine thread's body.
        func run(_ requests: [Request]) {
            engineLock.lock()
            defer { engineLock.unlock() }
            var lastGCode: URL?
            for (index, request) in requests.enumerated() {
                if locked({ cancelRequest != nil }) {
                    return end(cancelled: true, request: request)
                }
                let interval = Instrumentation.Interval("Request", "\(request)")
                defer { interval.end() }
                switch request {
                case .gcode(let url):
                    switch slice(to: url, request: request, index: index) {
                    case .finished(let file):
                        lastGCode = url
                        continuation.yield(.requestComplete(request, .gcode(file)))
                    case .cancelled:
                        return end(cancelled: true, request: request)
                    case .failed(let error):
                        continuation.yield(.requestError(request, error))
                    }
                case .resolvedSettings:
                    do throws(Error) {
                        continuation.yield(.requestComplete(request, .resolvedSettings(try resolvedSettings().settings)))
                    } catch {
                        continuation.yield(.requestError(request, error))
                    }
                case .preview:
                    var source = lastGCode
                    var temporary: URL?
                    if source == nil {
                        let url = instance.temporaryDirectory.appendingPathComponent("preview-\(UUID().uuidString).gcode")
                        switch slice(to: url, request: request, index: index) {
                        case .finished:
                            source = url
                            temporary = url
                        case .cancelled:
                            return end(cancelled: true, request: request)
                        case .failed(let error):
                            continuation.yield(.requestError(request, error))
                        }
                    }
                    if let source {
                        let parsed = watchingMemoryLimit(estimate: nil) { _ in parse(source) }
                        if let temporary { try? FileManager.default.removeItem(at: temporary) }
                        switch parsed {
                        case .success(let document):
                            withdrawLimitCancel()
                            continuation.yield(.requestComplete(request, .preview(document)))
                        case .failure(let error as CancellationError):
                            _ = error
                            return end(cancelled: true, request: request)
                        case .failure(let error):
                            withdrawLimitCancel()
                            continuation.yield(.requestError(request, error))
                        }
                    }
                }
                progress.completedUnitCount = Int64(index + 1) * 1_000
            }
            end(cancelled: false, request: nil)
        }

        private func end(cancelled: Bool, request: Request?) {
            pressureMonitor?.stop()
            let forMemory = locked {
                defer { (processing, cancelRequest) = (false, nil) }
                return cancelRequest == .memoryLimit || cancelRequest == .memoryPressure
            }
            if cancelled, forMemory, let request {
                let figures = locked { figuresAtStart } ?? memoryFigures
                continuation.yield(.requestError(request, Error.insufficientMemory(estimated: figures.estimated,
                                                                                   available: figures.available)))
            }
            continuation.yield(cancelled ? .processingCancelled : .processingComplete)
        }

        /// Parses G-code on this thread (GCodeKit's reader is async), cancellable with the session. After a
        /// cancel it doesn't begin: the reader looks for one only once in a megabyte.
        private func parse(_ url: URL) -> Swift.Result<GCodeDocument, any Swift.Error> {
            let box = LockedValue<Swift.Result<GCodeDocument, any Swift.Error>?>(nil)
            let done = DispatchSemaphore(value: 0)
            let begins = locked {
                guard cancelRequest == nil else { return false }
                currentParse = Task.detached {
                    do {
                        _ = box.exchange(.success(try await GCodeDocument(contentsOf: url)))
                    } catch {
                        _ = box.exchange(.failure(error))
                    }
                    done.signal()
                }
                return true
            }
            guard begins else { return .failure(CancellationError()) }
            done.wait()
            locked { currentParse = nil }
            return box.exchange(nil) ?? .failure(CancellationError())
        }

        private enum SliceOutcome {
            case finished(GCodeFile)
            case cancelled
            case failed(Error)
        }

        private func slice(to url: URL, request: Request, index: Int) -> SliceOutcome {
            let resolved: (settings: ResolvedSettings, warnings: [Warning])
            let json: String
            do throws(Error) {
                resolved = try resolvedSettings()
                json = try encode(jobDocument(config: resolved.settings.values, gcodePath: url.path))
            } catch {
                return .failed(error)
            }
            let base = Int64(index) * 1_000
            let lastStage = LockedValue<String?>(nil)
            let lastFraction = LockedValue<Double?>(nil)
            let stageInterval = LockedValue<Instrumentation.Interval?>(nil)
            let observer = JobObserver(engineID: descriptor.id) { [continuation, progress, limitMonitor, library = instance.library] fraction, stage in
                let fraction = min(max(fraction, 0), 1)
                progress.completedUnitCount = base + Int64(fraction * 1_000)
                if let stage, lastStage.exchange(stage) != stage {
                    stageInterval.exchange(Instrumentation.Interval("Stage", stage))?.end()
                    continuation.yield(.requestProgressInfo(request, ProgressInfo(stage: Stage(rawValue: stage))))
                }
                // An engine may repeat a report for the memory watch alone. An app has nothing new to show then.
                if let share = library.listShare(at: fraction) { limitMonitor?.listProgress(share: share) }
                if lastFraction.exchange(fraction) != fraction {
                    continuation.yield(.requestProgress(request, fractionComplete: fraction))
                }
            }
            // A job holds its models from the start, so it's made, run and destroyed in its turn.
            let outcome = SliceTurn.shared.run(unless: { locked { cancelRequest != nil } }) { () -> JobOutcome in
                watchingMemoryLimit(estimate: locked { lastEstimate }) { memory in
                    if locked({ cancelRequest != nil }) { return .cancelled }
                    let job: OpaquePointer
                    switch instance.createJob(json, plate: plate, memory: memory) {
                    case .success(let created): job = created
                    case .failure(let error): return .failed(error)
                    }
                    defer { instance.destroyJob(job) }
                    return instance.runJob(job, plate: plate, observer: observer, memory: memory,
                                           register: { job in
                                               locked {
                                                   if cancelRequest != nil { return false }
                                                   currentJob = job
                                                   return true
                                               }
                                           },
                                           unregister: { locked { currentJob = nil } })
                }
            } ?? .cancelled
            stageInterval.exchange(nil)?.end()
            switch outcome {
            case .cancelled:
                return .cancelled
            case .failed(let error):
                withdrawLimitCancel()
                return .failed(error)
            case .finished(let result):
                withdrawLimitCancel()
                let warnings = resolved.warnings + result.warnings.map {
                    Warning(code: $0.code, message: $0.message, objects: ($0.objects ?? []).map(plate.appName))
                }
                for warning in warnings {
                    continuation.yield(.warning(warning))
                }
                let thumbnails = configuration.thumbnails.isEmpty
                    ? [] : ((try? GCodeDocument.metadata(contentsOf: url))?.thumbnails ?? [])
                return .finished(GCodeFile(
                    url: url,
                    estimate: PrintEstimate(duration: .seconds(result.statistics.durationSeconds),
                                            filamentMillimeters: result.statistics.filamentMillimeters,
                                            filamentGrams: result.statistics.filamentGrams),
                    layerCount: result.statistics.layers,
                    thumbnails: thumbnails,
                    warnings: warnings,
                    engine: descriptor,
                    kitVersion: SlicerKitInfo.version,
                    settingsHash: resolved.settings.sha256))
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
    @discardableResult
    func exchange(_ newValue: Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        let old = value
        value = newValue
        return old
    }
}

// SPDX-License-Identifier: MPL-2.0
import Foundation
internal import SlicerKitABI

/// An engine that implements SlicerKit's C ABI (`abi/sk_engine.h`).
///
/// Engine packages build their engine from one: the entry point their binary exports and
/// the bundle with their resources.
///
/// ```swift
/// public struct OrcaSlicerEngine: SlicingEngine {
///     private let native = NativeEngine(entryPoint: { OpaquePointer(sk_orca_engine($0)) },
///                                       resources: .module)
///     public var descriptor: EngineDescriptor { native.descriptor }
///     public var availability: EngineAvailability { native.availability }
///     public var nativeEngine: NativeEngine { native }
/// }
/// ```
///
/// Creating one asks the entry point for ABI major version 1, checks the table it returns,
/// and reads `info_json`. Problems show up in ``availability``, never as a crash.
public struct NativeEngine: SlicingEngine {
    /// An engine binary's exported entry: `const struct sk_engine_vtable *sk_<id>_engine(uint32_t)`.
    ///
    /// Wrap the entry in a closure, `{ OpaquePointer(sk_orca_engine($0)) }`, rather than passing
    /// it directly: Swift imports the result as `OpaquePointer?` only when the table's
    /// definition isn't visible to the importing module, and as `UnsafePointer<sk_engine_vtable>?`
    /// when it is. The closure captures nothing, so it is still a C function pointer.
    public typealias EntryPoint = @convention(c) (UInt32) -> OpaquePointer?

    let library: NativeLibrary

    public init(entryPoint: EntryPoint, resources: Bundle) {
        // A flat bundle (a plain executable on Linux) may have no resourceURL; its folder is it.
        library = NativeLibrary(entryPoint: entryPoint, resourcesDirectory: resources.resourceURL ?? resources.bundleURL)
    }

    /// The engine's identity. When the engine is unavailable this is a placeholder whose
    /// `id` is empty, because the engine's own `info_json` can't be trusted.
    public var descriptor: EngineDescriptor { library.descriptor }
    public var availability: EngineAvailability { library.availability }
    public var nativeEngine: NativeEngine { self }
}

/// What SlicerKit knows about one engine binary: its checked table and descriptor.
/// Immutable after init; the table is static data in the engine binary.
final class NativeLibrary: @unchecked Sendable {
    static let supportedMajorVersions: ClosedRange<UInt32> = SK_ABI_VERSION_MAJOR...SK_ABI_VERSION_MAJOR

    let table: UnsafePointer<sk_engine_vtable>?
    let descriptor: EngineDescriptor
    let availability: EngineAvailability
    let resourcesDirectory: URL?
    /// The raw `info_json`, kept for tests and the conformance kit.
    let infoJSON: String?

    init(entryPoint: NativeEngine.EntryPoint, resourcesDirectory: URL?) {
        self.resourcesDirectory = resourcesDirectory
        let placeholder = EngineDescriptor(id: "", name: "Unavailable engine", version: "", revision: 0,
                                           license: "", capabilities: [])
        switch Self.checkedTable(entryPoint(SK_ABI_VERSION_MAJOR)) {
        case .failure(let reason):
            (table, descriptor, availability, infoJSON) = (nil, placeholder, .unavailable(reason), nil)
        case .success(let table):
            let info = table.pointee.info_json?().map { String(cString: $0) }
            let decoded = info.flatMap { try? ABIJSON.decode(EngineDescriptor.self, from: $0) }
            self.table = table
            self.infoJSON = info
            self.descriptor = decoded ?? placeholder
            if decoded == nil {
                availability = .unavailable(.invalidDescriptor)
            } else if !Self.isDirectory(resourcesDirectory) {
                availability = .unavailable(.missingResources)
            } else {
                availability = .available
            }
        }
    }

    /// Checks the version fields before touching anything else in the table: a table from
    /// another major version may have a different layout.
    enum TableCheck {
        case success(UnsafePointer<sk_engine_vtable>)
        case failure(EngineAvailability.Reason)
    }

    static func checkedTable(_ pointer: OpaquePointer?) -> TableCheck {
        guard let pointer else {
            return .failure(.abiMismatch(engine: 0, supported: supportedMajorVersions))
        }
        let base = UnsafeRawPointer(pointer)
        let major = base.load(as: UInt32.self)  // offset 0, checked in abi/sk_engine_check.c
        guard supportedMajorVersions.contains(major) else {
            return .failure(.abiMismatch(engine: major, supported: supportedMajorVersions))
        }
        // Minor versions only append fields, so a table at least as large as the 1.0 table
        // has every field SlicerKit calls. TODO: when 1.1 appends fields, freeze this at the
        // 1.0 size and check each new field's offset against struct_size before using it.
        let sizeOffset = MemoryLayout<sk_engine_vtable>.offset(of: \.struct_size)!
        let size = base.load(fromByteOffset: sizeOffset, as: Int.self)
        guard size >= MemoryLayout<sk_engine_vtable>.size else {
            return .failure(.abiMismatch(engine: major, supported: supportedMajorVersions))
        }
        return .success(base.assumingMemoryBound(to: sk_engine_vtable.self))
    }

    private static func isDirectory(_ url: URL?) -> Bool {
        var isDirectory: ObjCBool = false
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The engine's message for the last failure on the calling thread.
    func lastError() -> String? {
        table?.pointee.last_error?().map { String(cString: $0) }
    }
}

/// One `sk_engine`: created per session, used by one thread at a time, destroyed with it.
///
/// TODO(M1): share one instance per NativeEngine (profiles and caches live in it), on a
/// serial engine thread, once profile loading exists.
final class EngineInstance: @unchecked Sendable {
    let library: NativeLibrary
    let table: UnsafePointer<sk_engine_vtable>
    let handle: OpaquePointer
    let temporaryDirectory: URL

    init(library: NativeLibrary, maximumThreadCount: Int?) throws(SlicingSession.Error) {
        guard let table = library.table, let create = table.pointee.create else {
            throw .engine(message: "The engine has no ABI table.")
        }
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlicerKit", isDirectory: true)
            .appendingPathComponent("\(library.descriptor.id)-\(UUID().uuidString)", isDirectory: true)
        let options: String
        do {
            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
            options = try ABIJSON.encode(CreateOptionsDocument(
                resourcesDirectory: library.resourcesDirectory?.path ?? "",
                temporaryDirectory: temporaryDirectory.path,
                maximumThreadCount: maximumThreadCount ?? ProcessInfo.processInfo.activeProcessorCount,
                logLevel: "info"))
        } catch {
            throw .engine(message: "Couldn't prepare the engine's temporary folder: \(error.localizedDescription)")
        }
        var handle: OpaquePointer?
        let status = create(options, &handle)
        guard status == SK_OK, let handle else {
            try? FileManager.default.removeItem(at: temporaryDirectory)
            throw .engine(message: library.lastError() ?? "The engine failed to start (status \(status.rawValue)).")
        }
        self.library = library
        self.table = table
        self.handle = handle
        self.temporaryDirectory = temporaryDirectory
    }

    deinit {
        table.pointee.destroy?(handle)
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }
}

/// The C callbacks for `job_run`. `context` is an unretained `JobObserver`, kept alive by
/// the thread that calls `job_run` for as long as the call lasts.
final class JobObserver: Sendable {
    let onProgress: @Sendable (Double, String?) -> Void

    init(onProgress: @escaping @Sendable (Double, String?) -> Void) {
        self.onProgress = onProgress
    }

    static let progressCallback: sk_progress_fn = { context, fraction, stage in
        guard let context else { return }
        let observer = Unmanaged<JobObserver>.fromOpaque(context).takeUnretainedValue()
        observer.onProgress(fraction, stage.map { String(cString: $0) })
    }

    // TODO(M1): route engine logs to Logger (subsystem "SlicerKit") where available.
    static let logCallback: sk_log_fn = { _, _, _ in }
}

/// How a job ended, from the engine thread's point of view.
enum JobOutcome {
    case finished(JobResultDocument)
    case cancelled
    case failed(SlicingSession.Error)
}

extension EngineInstance {
    /// Creates, runs, and destroys one job. Blocks: call it on the session's engine thread.
    /// `register` hands the live job to the session so `cancel()` can reach it; it returns
    /// false if a cancel arrived first. `unregister` runs before the job is destroyed.
    func runJob(_ json: String, plate: Plate, observer: JobObserver,
                register: (OpaquePointer) -> Bool, unregister: () -> Void) -> JobOutcome {
        let functions = table.pointee
        guard let jobCreate = functions.job_create, let jobRun = functions.job_run,
              let jobResult = functions.job_result_json, let jobDestroy = functions.job_destroy else {
            return .failed(.engine(message: "The engine's ABI table is missing job functions."))
        }
        var job: OpaquePointer?
        let created = jobCreate(handle, json, &job)
        guard created == SK_OK, let job else {
            return .failed(mapFailure(created, plate: plate))
        }
        defer { jobDestroy(job) }
        guard register(job) else {
            unregister()
            return .cancelled
        }
        let context = Unmanaged.passUnretained(observer).toOpaque()
        let status = withExtendedLifetime(observer) {
            jobRun(job, JobObserver.progressCallback, JobObserver.logCallback, context)
        }
        unregister()
        if status == SK_ERR_CANCELLED {
            return .cancelled
        }
        guard status == SK_OK else {
            return .failed(mapFailure(status, plate: plate))
        }
        var result: UnsafePointer<CChar>?
        let fetched = jobResult(job, &result)
        guard fetched == SK_OK, let result else {
            return .failed(mapFailure(fetched, plate: plate))
        }
        do {
            return .finished(try ABIJSON.decode(JobResultDocument.self, from: String(cString: result)))
        } catch {
            return .failed(.engine(message: "The engine returned an invalid result document: \(error)"))
        }
    }

    /// Maps an engine status to SlicerKit's error, with the engine's message where the
    /// error has room for one. Call on the thread that made the failing call.
    func mapFailure(_ status: sk_status, plate: Plate) -> SlicingSession.Error {
        let message = library.lastError()
        switch status {
        case SK_ERR_EMPTY_PLATE:
            return .emptyPlate
        case SK_ERR_UNREADABLE_MODEL:
            // The ABI doesn't say which object failed (docs gap); prefer one we can't read.
            let unreadable = plate.models.first { !FileManager.default.isReadableFile(atPath: $0.url.path) }
            return .unreadableModel((unreadable ?? plate.models[0]).url)
        case SK_ERR_OUTSIDE_BUILD_VOLUME:
            return .outsideBuildVolume(object: message ?? "")
        case SK_ERR_OUT_OF_MEMORY:
            // TODO(M1): fill in from job_estimate and os_proc_available_memory().
            return .insufficientMemory(estimated: 0, available: 0)
        default:
            return .engine(message: message ?? "The engine failed (status \(status.rawValue)).")
        }
    }
}

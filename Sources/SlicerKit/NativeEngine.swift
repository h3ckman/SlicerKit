// SPDX-License-Identifier: MPL-2.0
import Foundation
package import SlicerKitABI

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

    package let library: NativeLibrary

    public init(entryPoint: EntryPoint, resources: Bundle) {
        // A flat bundle (a plain executable on Linux) may have no resourceURL; its folder is it.
        library = NativeLibrary(entryPoint: entryPoint, resourcesDirectory: resources.resourceURL ?? resources.bundleURL)
    }

    /// Creates an engine whose resources (profiles and data files) are in `resourcesDirectory`.
    ///
    /// Use this when the resources are a folder inside a bundle, as with a SwiftPM resource
    /// copied with `.copy(_:)`.
    public init(entryPoint: EntryPoint, resourcesDirectory: URL?) {
        self.init(entryPoint: entryPoint, resourcesDirectory: resourcesDirectory, growsListFrom: nil)
    }

    /// Creates an engine that keeps what it writes in one list, which grows until the G-code is done.
    ///
    /// - Parameters:
    ///   - growsListFrom: How far a slice is, from 0 to 1, when the list begins. The engine reports
    ///     progress while it grows. See `MemoryOutlook`.
    ///   - takesAgain: How much of what a slice has taken since then the list may take once more, all
    ///     at once, from 0 to 1.
    package init(entryPoint: EntryPoint, resourcesDirectory: URL?, growsListFrom: Double?, takesAgain: Double = 1) {
        library = NativeLibrary(entryPoint: entryPoint, resourcesDirectory: resourcesDirectory, growsListFrom: growsListFrom,
                                takesAgain: takesAgain)
    }

    /// The engine's identity. When the engine is unavailable this is a placeholder whose
    /// `id` is empty, because the engine's own `info_json` can't be trusted.
    public var descriptor: EngineDescriptor { library.descriptor }
    public var availability: EngineAvailability { library.availability }
    public var nativeEngine: NativeEngine { self }

    /// The engine's settings, read once per engine binary and kept.
    public var settingsSchema: SettingsSchema {
        get async throws {
            if case .unavailable(let reason) = availability {
                throw SlicingSession.Error.engineUnavailable(reason)
            }
            let library = self.library
            if let schema = library.cachedSchema { return schema }
            return try await EngineThread.run(named: "SlicerKit settings (\(library.descriptor.id))") {
                let instance = try EngineInstance(library: library)
                return try instance.settingsSchema()
            }
        }
    }

    /// Asks the engine to read the profiles in `folder` (`nil`: its bundled profiles).
    /// Runs on an engine thread; indexing a large library can take seconds.
    func loadProfiles(folder: URL?) async throws -> ProfileLibrary {
        if case .unavailable(let reason) = availability {
            throw SlicingSession.Error.engineUnavailable(reason)
        }
        let library = self.library
        return try await EngineThread.run(named: "SlicerKit profiles (\(library.descriptor.id))") {
            let instance = try EngineInstance(library: library)
            let catalog = try instance.catalog(folder: folder)
            return ProfileLibrary(source: ProfileSource(engineID: library.descriptor.id, folder: folder),
                                  catalog: catalog)
        }
    }
}

/// Runs blocking engine calls on a thread of their own, never Swift's cooperative pool.
enum EngineThread {
    static func run<T: Sendable>(named name: String,
                                 _ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try body() })
            }
            thread.name = name
            thread.stackSize = 8 << 20
            thread.start()
        }
    }
}

/// What SlicerKit knows about one engine binary: its checked table and descriptor.
/// Immutable after init; the table is static data in the engine binary.
package final class NativeLibrary: @unchecked Sendable {
    static let supportedMajorVersions: ClosedRange<UInt32> = SK_ABI_VERSION_MAJOR...SK_ABI_VERSION_MAJOR

    /// SlicerKit's copy of the engine's table (`copy(of:)`), or nil when unavailable.
    let table: UnsafePointer<sk_engine_vtable>?
    let descriptor: EngineDescriptor
    let availability: EngineAvailability
    package let resourcesDirectory: URL?
    /// How far a slice is when the engine begins a list that grows until the G-code is written.
    private let growsListFrom: Double?
    /// How much of what a slice has taken since then the list may take once more.
    private let takesAgain: Double
    /// The binary's entry point, for the conformance kit's ABI checks.
    package let entryPoint: NativeEngine.EntryPoint
    /// The raw `info_json`, kept for tests and the conformance kit.
    package let infoJSON: String?

    private let schemaLock = NSLock()
    private var schema: SettingsSchema?
    private var schemaUnsupported = false

    /// How much of what was taken since the engine's list began it may take once more, `nil` when no list
    /// grows at `fraction`. At 1, the list is done.
    func listShare(at fraction: Double) -> Double? {
        growsListFrom.flatMap { $0 <= fraction && fraction < 1 ? takesAgain : nil }
    }

    /// The schema, once an instance has read it.
    var cachedSchema: SettingsSchema? {
        schemaLock.lock()
        defer { schemaLock.unlock() }
        return schema
    }

    /// Whether the engine said it has no schema (SK_ERR_UNSUPPORTED).
    var hasNoSchema: Bool {
        schemaLock.lock()
        defer { schemaLock.unlock() }
        return schemaUnsupported
    }

    func remember(schema: SettingsSchema?) {
        schemaLock.lock()
        defer { schemaLock.unlock() }
        if let schema { self.schema = schema } else { schemaUnsupported = true }
    }

    init(entryPoint: NativeEngine.EntryPoint, resourcesDirectory: URL?, growsListFrom: Double? = nil, takesAgain: Double = 1) {
        precondition((0...1).contains(takesAgain), "takesAgain is \(takesAgain), but it has to be from 0 to 1")
        self.resourcesDirectory = resourcesDirectory
        self.growsListFrom = growsListFrom
        self.takesAgain = takesAgain
        self.entryPoint = entryPoint
        let placeholder = EngineDescriptor(id: "", name: "Unavailable engine", version: "", revision: 0,
                                           license: "", capabilities: [])
        switch Self.checkedTable(entryPoint(SK_ABI_VERSION_MAJOR)) {
        case .failure(let reason):
            (table, descriptor, availability, infoJSON) = (nil, placeholder, .unavailable(reason), nil)
        case .success(let engineTable):
            let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
            table.initialize(to: Self.copy(of: engineTable))
            let info = table.pointee.info_json?().map { String(cString: $0) }
            let decoded = info.flatMap { try? ABIJSON.decode(EngineDescriptor.self, from: $0) }
            self.table = UnsafePointer(table)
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

    deinit {
        table.map { UnsafeMutablePointer(mutating: $0).deallocate() }
    }

    /// The size of the 1.0 table: every engine's table has at least these fields.
    package static let baseTableSize = MemoryLayout<sk_engine_vtable>.offset(of: \.last_error_json)!

    /// The engine's table in SlicerKit's layout: the fields the engine's `struct_size`
    /// covers, and nil for any a later minor version appends that the engine doesn't have.
    /// Never reads past the engine's table. Call after `checkedTable` succeeds.
    package static func copy(of engineTable: UnsafeRawPointer) -> sk_engine_vtable {
        let size = engineTable.load(fromByteOffset: MemoryLayout<sk_engine_vtable>.offset(of: \.struct_size)!, as: Int.self)
        var table = sk_engine_vtable()
        withUnsafeMutableBytes(of: &table) { bytes in
            bytes.copyMemory(from: UnsafeRawBufferPointer(start: engineTable, count: min(size, bytes.count)))
        }
        return table
    }

    /// Checks the version fields before touching anything else in the table: a table from
    /// another major version may have a different layout.
    enum TableCheck {
        case success(UnsafeRawPointer)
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
        // has every field SlicerKit needs; copy(of:) leaves later fields it lacks nil.
        let sizeOffset = MemoryLayout<sk_engine_vtable>.offset(of: \.struct_size)!
        let size = base.load(fromByteOffset: sizeOffset, as: Int.self)
        guard size >= baseTableSize else {
            return .failure(.abiMismatch(engine: major, supported: supportedMajorVersions))
        }
        return .success(base)
    }

    private static func isDirectory(_ url: URL?) -> Bool {
        var isDirectory: ObjCBool = false
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The ABI minor version the engine implements (0 when unavailable), for checks that
    /// apply from a minor version on.
    package var abiMinor: UInt32 { table?.pointee.abi_minor ?? 0 }

    /// The engine's message for the last failure on the calling thread.
    func lastError() -> String? {
        table?.pointee.last_error?().map { String(cString: $0) }
    }

    /// The engine's detail for the last failure on the calling thread (ABI 1.1), if it gave any.
    func lastErrorDetail() -> ErrorDocument? {
        guard let text = table?.pointee.last_error_json?().map({ String(cString: $0) }) else { return nil }
        return try? ABIJSON.decode(ErrorDocument.self, from: text)
    }
}

/// One `sk_engine`: created per session (and for one-off calls such as reading profiles),
/// used by one thread at a time, destroyed with it.
final class EngineInstance: @unchecked Sendable {
    let library: NativeLibrary
    let table: UnsafePointer<sk_engine_vtable>
    let handle: OpaquePointer
    let temporaryDirectory: URL

    /// `maximumThreadCount` is the most threads the engine may use; `nil` gives it every processor.
    init(library: NativeLibrary, maximumThreadCount: Int? = nil) throws(SlicingSession.Error) {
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

    /// The folder whose profiles this instance last loaded (`.some(nil)`: the bundled ones).
    /// Touched only on the thread using the instance.
    private var loadedProfiles: URL??

    /// Loads the profiles in `folder` (`nil`: the bundled ones) and returns the catalog.
    func catalog(folder: URL?) throws(SlicingSession.Error) -> CatalogDocument {
        guard let load = table.pointee.load_profiles else {
            throw .engine(message: "The engine's ABI table has no load_profiles.")
        }
        var output: UnsafePointer<CChar>?
        let status = load(handle, folder?.path, &output)
        guard status == SK_OK, let output else {
            throw .engine(message: library.lastError() ?? "The engine couldn't read the profiles (status \(status.rawValue)).")
        }
        loadedProfiles = .some(folder)
        do {
            return try ABIJSON.decode(CatalogDocument.self, from: String(cString: output))
        } catch {
            throw .engine(message: "The engine returned an invalid profile catalog: \(error)")
        }
    }

    /// The flat engine configuration for a printer, process, and filament plus overrides.
    func resolvedConfiguration(printer: PrinterProfile, process: ProcessProfile, filament: FilamentProfile,
                               overrides: [SettingKey: String]) throws(SlicingSession.Error) -> [String: String] {
        guard let resolve = table.pointee.resolve_profiles else {
            throw .engine(message: "The engine's ABI table has no resolve_profiles.")
        }
        if loadedProfiles != .some(printer.source.folder) {
            _ = try catalog(folder: printer.source.folder)
        }
        let selection = ProfileSelectionDocument(
            printer: printer.id, process: process.id, filaments: [filament.id],
            overrides: Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value) }))
        let json: String
        do {
            json = try ABIJSON.encode(selection)
        } catch {
            throw .engine(message: "Couldn't encode the profile selection: \(error)")
        }
        var output: UnsafePointer<CChar>?
        let status = resolve(handle, json, &output)
        guard status == SK_OK, let output else {
            // TODO(ABI): say which key was unknown or invalid, for unknownSetting/invalidSetting.
            throw .engine(message: library.lastError() ?? "The engine couldn't resolve the profiles (status \(status.rawValue)).")
        }
        do {
            return try ABIJSON.decode([String: String].self, from: String(cString: output))
        } catch {
            throw .engine(message: "The engine returned an invalid configuration: \(error)")
        }
    }
}

extension EngineInstance {
    /// The engine's settings schema (cached per binary), or `nil` when the engine has none.
    func settingsSchemaIfAvailable() throws(SlicingSession.Error) -> SettingsSchema? {
        if let schema = library.cachedSchema { return schema }
        if library.hasNoSchema { return nil }
        guard let function = table.pointee.settings_schema_json else { return nil }
        var output: UnsafePointer<CChar>?
        let status = function(handle, &output)
        if status == SK_ERR_UNSUPPORTED {
            library.remember(schema: nil)
            return nil
        }
        guard status == SK_OK, let output else {
            throw .engine(message: library.lastError() ?? "The engine couldn’t describe its settings (status \(status.rawValue)).")
        }
        do {
            let schema = try ABIJSON.decode(SettingsSchema.self, from: String(cString: output))
            library.remember(schema: schema)
            return schema
        } catch {
            throw .engine(message: "The engine returned an invalid settings schema: \(error)")
        }
    }

    func settingsSchema() throws(SlicingSession.Error) -> SettingsSchema {
        guard let schema = try settingsSchemaIfAvailable() else {
            throw .engine(message: library.lastError() ?? "The engine doesn’t describe its settings.")
        }
        return schema
    }

    /// The engine's issues with a flat configuration, or `nil` when it doesn't validate.
    func validate(_ config: [String: String]) throws(SlicingSession.Error) -> [ConfigIssuesDocument.Issue]? {
        guard let function = table.pointee.validate_config else { return nil }
        let json: String
        do {
            json = try ABIJSON.encode(config)
        } catch {
            throw .engine(message: "Couldn’t encode the configuration: \(error)")
        }
        var output: UnsafePointer<CChar>?
        let status = function(handle, json, &output)
        if status == SK_ERR_UNSUPPORTED { return nil }
        guard status == SK_OK, let output else {
            throw .engine(message: library.lastError() ?? "The engine couldn’t check the configuration (status \(status.rawValue)).")
        }
        do {
            return try ABIJSON.decode(ConfigIssuesDocument.self, from: String(cString: output)).issues
        } catch {
            throw .engine(message: "The engine returned invalid configuration issues: \(error)")
        }
    }
}

/// The C callbacks for `job_run`. `context` is an unretained `JobObserver`, kept alive by
/// the thread that calls `job_run` for as long as the call lasts.
final class JobObserver: Sendable {
    let engineID: String
    let onProgress: @Sendable (Double, String?) -> Void

    init(engineID: String, onProgress: @escaping @Sendable (Double, String?) -> Void) {
        self.engineID = engineID
        self.onProgress = onProgress
    }

    static let progressCallback: sk_progress_fn = { context, fraction, stage in
        guard let context else { return }
        let observer = Unmanaged<JobObserver>.fromOpaque(context).takeUnretainedValue()
        observer.onProgress(fraction, stage.map { String(cString: $0) })
    }

    /// Engine messages go to the unified log (subsystem `SlicerKit`, category `Engine`).
    static let logCallback: sk_log_fn = { context, level, message in
        guard let context, let message else { return }
        let observer = Unmanaged<JobObserver>.fromOpaque(context).takeUnretainedValue()
        let mapped: Instrumentation.Level = switch level {
        case SK_LOG_DEBUG: .debug
        case SK_LOG_WARNING: .warning
        case SK_LOG_ERROR: .error
        default: .info
        }
        Instrumentation.engine(mapped, String(cString: message), engine: observer.engineID)
    }
}

/// How a job ended, from the engine thread's point of view.
enum JobOutcome {
    case finished(JobResultDocument)
    case cancelled
    case failed(SlicingSession.Error)
}

/// What memory a failure may report: the estimate SlicerKit made and what was free.
struct MemoryFigures: Sendable {
    var estimated: Int64
    var available: Int64
}

extension EngineInstance {
    /// Creates a job and hands it the plate's in-memory meshes. The caller destroys it.
    func createJob(_ json: String, plate: Plate, memory: MemoryFigures) -> Result<OpaquePointer, SlicingSession.Error> {
        let functions = table.pointee
        guard let jobCreate = functions.job_create, let jobDestroy = functions.job_destroy else {
            return .failure(.engine(message: "The engine’s ABI table is missing job functions."))
        }
        var job: OpaquePointer?
        let created = jobCreate(handle, json, &job)
        guard created == SK_OK, let job else {
            return .failure(mapFailure(created, plate: plate, memory: memory))
        }
        for (index, model) in plate.models.enumerated() {
            guard case .mesh(let mesh) = model.source else { continue }
            guard let addMesh = functions.job_add_mesh else {
                jobDestroy(job)
                return .failure(.unsupported(.meshInput))
            }
            // SIMD3<Float> is padded to 16 bytes; the ABI takes packed xyz triples.
            let packed = mesh.vertices.flatMap { [$0.x, $0.y, $0.z] }
            let status = packed.withUnsafeBufferPointer { floats in
                mesh.indices.withUnsafeBufferPointer { indices in
                    addMesh(job, Self.meshName(index), floats.baseAddress, mesh.vertices.count,
                            indices.baseAddress, mesh.indices.count)
                }
            }
            guard status == SK_OK else {
                let error = mapFailure(status, plate: plate, memory: memory)
                jobDestroy(job)
                return .failure(error)
            }
        }
        return .success(job)
    }

    /// The name a model's mesh goes by in the job document.
    static func meshName(_ index: Int) -> String { "mesh-\(index)" }

    /// The engine's estimate for a job, or `nil` when it doesn't estimate.
    func estimate(_ job: OpaquePointer) throws(SlicingSession.Error) -> JobEstimateDocument? {
        guard let function = table.pointee.job_estimate else { return nil }
        var output: UnsafePointer<CChar>?
        let status = function(job, &output)
        if status == SK_ERR_UNSUPPORTED { return nil }
        guard status == SK_OK, let output else {
            throw .engine(message: library.lastError() ?? "The engine couldn’t estimate the job (status \(status.rawValue)).")
        }
        do {
            return try ABIJSON.decode(JobEstimateDocument.self, from: String(cString: output))
        } catch {
            throw .engine(message: "The engine returned an invalid estimate: \(error)")
        }
    }

    /// Runs a created job and fetches its result. Blocks: call it on the session's engine
    /// thread. `register` hands the live job to the session so `cancel()` can reach it; it
    /// returns false if a cancel arrived first. `unregister` runs when the job is done.
    func runJob(_ job: OpaquePointer, plate: Plate, observer: JobObserver, memory: MemoryFigures,
                register: (OpaquePointer) -> Bool, unregister: () -> Void) -> JobOutcome {
        let functions = table.pointee
        guard let jobRun = functions.job_run, let jobResult = functions.job_result_json else {
            return .failed(.engine(message: "The engine’s ABI table is missing job functions."))
        }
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
            return .failed(mapFailure(status, plate: plate, memory: memory))
        }
        var result: UnsafePointer<CChar>?
        let fetched = jobResult(job, &result)
        guard fetched == SK_OK, let result else {
            return .failed(mapFailure(fetched, plate: plate, memory: memory))
        }
        do {
            return .finished(try ABIJSON.decode(JobResultDocument.self, from: String(cString: result)))
        } catch {
            return .failed(.engine(message: "The engine returned an invalid result document: \(error)"))
        }
    }

    func destroyJob(_ job: OpaquePointer) {
        table.pointee.job_destroy?(job)
    }

    /// Maps an engine status to SlicerKit's error, with the engine's message where the
    /// error has room for one. Call on the thread that made the failing call.
    func mapFailure(_ status: sk_status, plate: Plate, memory: MemoryFigures) -> SlicingSession.Error {
        let message = library.lastError()

        // The model a message is about, by name (the ABI's messages name objects, not indices).
        let named = message.flatMap(plate.model(in:))
        switch status {
        case SK_ERR_EMPTY_PLATE:
            return .emptyPlate
        case SK_ERR_UNREADABLE_MODEL:
            // Engines name the file. If one doesn't, it's a file that can't be opened, or the only one.
            let files = plate.models.compactMap(\.url)
            guard let url = message.flatMap(plate.file(in:))
                    ?? files.first(where: { !FileManager.default.isReadableFile(atPath: $0.path) })
                    ?? (files.count == 1 ? files.first : nil) else {
                return .engine(message: message ?? "The engine couldn’t read a model.")
            }
            return .unreadableModel(url)
        case SK_ERR_OUTSIDE_BUILD_VOLUME:
            return .outsideBuildVolume(object: named?.name ?? message ?? "")
        case SK_ERR_OUT_OF_MEMORY:
            return .insufficientMemory(estimated: memory.estimated, available: memory.available)
        default:
            // ABI 1.1 engines say what went wrong, where, and in which objects.
            if let detail = library.lastErrorDetail() {
                let problem = SlicingSession.Problem(code: detail.code, message: detail.message,
                                                     objects: (detail.objects ?? []).map(plate.appName),
                                                     height: detail.heightMillimeters, setting: detail.setting.map { SettingKey(rawValue: $0) })
                if let setting = problem.setting, problem.objects.isEmpty {
                    return .invalidSetting(setting, reason: problem.message)
                }
                return .unprintable(problem)
            }
            return .engine(message: message ?? "The engine failed (status \(status.rawValue)).")
        }
    }
}

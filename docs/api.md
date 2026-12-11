# SlicerKit Swift API (public surface for 0.1)

_Status: implemented for 0.1 (revision 4, 2026-12-10; the code and its DocC are the reference, this page is the overview). The products, layers, testing and releases are in [`design.md`](design.md); how engines plug in, in [`engines.md`](engines.md); decisions as SK-xx in [`decisions.md`](decisions.md)._

Shaped after `PhotogrammetrySession` (SK-06, `kit-conventions.md`). Names may still shift during M1; the shape stays.
```swift
import SlicerKit
import SlicerKitOrca                                   // or SlicerKitPrusa, or both

let engine = OrcaSlicerEngine()
guard case .available = engine.availability else { return }

let library = try await engine.bundledProfiles         // the engine's own format, as a catalog
let printer = try library.printer(named: printerName)
var configuration = SlicingSession.Configuration(
    printer: printer,
    process: try library.process(named: processName, for: printer),
    filament: try library.filament(named: filamentName, for: printer))
configuration.common[.infillDensity] = .percent(15)    // portable: survives a switch of engine
configuration.overrides["ironing_type"] = "top"        // engine-native key, checked against the schema

let session = try SlicingSession(engine: engine, plate: plate, configuration: configuration)
let estimate = try await session.estimate()
try session.process(requests: [.gcode(to: outputURL)])
for try await output in session.outputs { /* progress, results, warnings */ }

// The common case in one call:
let file = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: outputURL)
```

```swift
public protocol SlicingEngine: Sendable {
    var descriptor: EngineDescriptor { get }                  // id, name, version, license, capabilities
    var availability: EngineAvailability { get }               // like SystemLanguageModel.availability
    var nativeEngine: NativeEngine { get }                     // the ABI engine that does the work
    var settingsSchema: SettingsSchema { get async throws }    // from the engine's own option registry
    var bundledProfiles: ProfileLibrary { get async throws }   // the curated subset in the engine package
    func profiles(contentsOf folder: URL) async throws -> ProfileLibrary
}

/// Native engines (everything that implements sk_engine.h) are built from this.
/// An engine package's whole adapter is a type that wraps one:
///     public struct OrcaSlicerEngine: SlicingEngine {
///         private let native = NativeEngine(entryPoint: sk_orca_engine, resources: Bundle.module)
///         ...forwarding...
///     }
public struct NativeEngine: SlicingEngine {
    public init(entryPoint: @convention(c) (UInt32) -> OpaquePointer?, resources: Bundle)
}

public struct EngineDescriptor: Sendable, Hashable, Codable {
    public var id: String                                     // "orcaslicer"
    public var name: String                                   // "OrcaSlicer"
    public var version: String                                // "2.5.3"
    public var revision: Int                                  // engine binary revision
    public var license: String                                // SPDX: "AGPL-3.0-only"
    public var capabilities: Set<EngineCapability>            // .treeSupports, .objectLabels, …
}

public enum EngineAvailability: Sendable, Equatable {
    case available
    case unavailable(Reason)
    public enum Reason: Sendable, Equatable {
        case abiMismatch(engine: UInt32, supported: ClosedRange<UInt32>)
        case missingResources
    }
}

public final class SlicingSession: Sendable {
    public init(engine: some SlicingEngine, plate: Plate, configuration: Configuration) throws
    public func process(requests: [Request]) throws            // results arrive on `outputs`
    public var outputs: Outputs { get }                        // AsyncSequence<Output>
    public var progress: Progress { get }                      // for ProgressView and background tasks
    public var isProcessing: Bool { get }
    public func estimate() async throws -> Estimate            // before a big slice: memory, triangles
    public func cancel()

    public static func slice(_ plate: Plate, with engine: some SlicingEngine,
                             configuration: Configuration, to url: URL) async throws -> GCodeFile

    public struct Configuration: Sendable {
        public var printer: PrinterProfile                     // profiles belong to one engine's library
                                                               // (M0: optional, so engines without profiles,
                                                               // like the test engine, take overrides alone)
        public var process: ProcessProfile
        public var filament: FilamentProfile
        public var common: [CommonSetting: SettingValue]       // portable intents (engines.md)
        public var overrides: [SettingKey: String]             // engine-native keys and values
        public var labelsObjects: Bool = true                  // Klipper's exclude_object
        public var thumbnails: [ThumbnailSpecification] = []
        public var maximumThreadCount: Int? = nil              // lower it when the device runs hot
        public init(printer: PrinterProfile, process: ProcessProfile, filament: FilamentProfile)
        /// Moves the common settings to another engine's library: matching printer,
        /// nearest process and filament; the report lists what didn't carry.
        public func carried(to library: ProfileLibrary) throws -> (Configuration, CarryReport)
    }

    public enum Request: Sendable, Hashable {
        case gcode(to: URL)
        case resolvedSettings                                  // the flattened config and its SHA-256
        case preview                                           // a GCodeDocument, parsed in process
    }
    public enum Result: Sendable {
        case gcode(GCodeFile)
        case resolvedSettings(ResolvedSettings)
        case preview(GCodeDocument)
    }
    public struct Estimate: Sendable {                         // estimate(): before committing
        public var triangleCount: Int, objectCount: Int, peakMemory: Int64, availableMemory: Int64?
        public var isFromEngine: Bool, notes: [String]
        public var fitsInMemory: Bool { get }
    }
    public enum Output: Sendable {
        case requestProgress(Request, fractionComplete: Double)
        case requestProgressInfo(Request, ProgressInfo)        // stage, estimated time remaining
        case requestComplete(Request, Result)
        case requestError(Request, any Swift.Error)
        case warning(Warning)                                  // e.g. overhangs with supports off
        case processingComplete
        case processingCancelled
    }
    public enum Error: Swift.Error, LocalizedError, Sendable {
        case engineUnavailable(EngineAvailability.Reason)
        case unsupported(EngineCapability)                     // a model format, meshes, thumbnails
        case unsupportedSetting(CommonSetting)                 // the engine maps no key to it
        case unreadableModel(URL)
        case emptyPlate
        case outsideBuildVolume(object: String)
        case unknownSetting(SettingKey)
        case invalidSetting(SettingKey, reason: String)
        case insufficientMemory(estimated: Int64, available: Int64)
        case pathConflict(objects: [String], height: Double)
        case alreadyProcessing
        case engine(message: String)
    }
}

public struct Plate: Sendable {
    public var models: [Model]                                 // Model(url:…) or Model(mesh:name:…), transform, copies
    public init(modelsAt urls: [URL])
    public struct Mesh, Transform                              // packed xyz + indices; 4×4 column-major
}

public struct GCodeFile: Sendable, Transferable {
    public var url: URL
    public var estimate: PrintEstimate                         // duration, filament length and grams
    public var layerCount: Int
    public var thumbnails: [Thumbnail]
    public var warnings: [SlicingSession.Warning]
    public var engine: EngineDescriptor                        // which engine and binary revision
    public var kitVersion: String                              // SlicerKit version or commit
    public var settingsHash: String                            // SHA-256 of the resolved configuration
}

public final class ProfileLibrary: Sendable {                  // one engine's catalog
    public var engineID: String { get }
    public var printers: [PrinterProfile] { get }
    public func processes(for printer: PrinterProfile) -> [ProcessProfile]
    public func filaments(for printer: PrinterProfile) -> [FilamentProfile]
    public func printer(named name: String) throws -> PrinterProfile
    public func process(named name: String, for printer: PrinterProfile) throws -> ProcessProfile
    public func filament(named name: String, for printer: PrinterProfile) throws -> FilamentProfile
    public func matchingPrinter(for other: PrinterProfile) -> PrinterProfile?   // across engines, by vendor and model
}

public struct CommonSetting: RawRepresentable, Hashable, Sendable {  // engines.md › Common settings
    public static let layerHeight, wallCount, infillDensity, supports, brimWidth, nozzleTemperature: CommonSetting
    // … 13 in all (CommonSetting.allCases)
}
public enum SettingValue { case number(Double), percent(Double), toggle(Bool), choice(String) }  // .millimeters(_:), .count(_:)
public struct SettingKey: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {}  // engine-native
public struct SettingsSchema: Sendable { public var groups: [Group] }   // labels, limits, modes, common mapping

// GCodeKit (MPL-2.0, portable):
public struct GCodeDocument: Sendable, Hashable {
    public init(contentsOf url: URL) async throws             // streams in 1 MB chunks, cancellable; Orca, Bambu, Prusa, Cura
    public var layers: [Layer]                                // z, height, moves (from the slicer's layer markers)
    public var moves: Moves                                   // every move in compact columns, ~40 bytes each
    public var metadata: Metadata                             // time, filament, generator, bed shape, filament colors
}
// Move: kind, start, end (SIMD3<Float>), extrusion, feedRate, feature, width, height, fanSpeed, tool, line
// Feature: .outerWall, .innerWall, .sparseInfill, .support, … (slicer names mapped onto one set)

// GCodeKitUI (MPL-2.0, Apple platforms; Metal, SK-31):
public struct GCodePreview: View {
    public init(document: GCodeDocument, layers: Binding<ClosedRange<Int>>? = nil, move: Binding<Int?>? = nil,
                options: Binding<Options>? = nil, camera: Binding<Camera?>? = nil)
    public typealias Camera = ViewportCamera                  // the shared viewport's camera
}
// .gcodePreviewPalette(_:)  (apps' feature-color tokens), .gcodePreviewControls(.hidden)

// Viewport (MPL-2.0, portable; SK-32): one camera and one set of gesture rules for every 3D view
public struct ViewportCamera: Hashable, Codable, Sendable {  // target, yaw, pitch, distance, verticalFieldOfView
    public static func home(fitting: ViewportBounds, focus: SIMD3<Float>? = nil, in size: CGSize,
                            obscured: ViewportInsets = .zero, yaw: Float = 0, pitch: Float = defaultPitch) -> ViewportCamera
    public func project(_ point: SIMD3<Float>, in size: CGSize) -> (point: CGPoint, depth: Float)?
    public func ray(through point: CGPoint, in size: CGSize) -> ViewportRay
    public mutating func orbit(by: CGSize); pan(by:viewHeight:); zoom(by:limits:); func facing(_ view: View) -> ViewportCamera
}
@MainActor public final class ViewportInput {               // the gesture rules, as calls: dragBegan(_:at:location:), pinchBegan(), keyPressed(_:), …
    public var camera: ViewportCamera? { get }               // nil at the home view, which refits until moved
}
@MainActor public protocol ViewportRenderer: AnyObject { var bounds: ViewportBounds? { get }; func draw(from: ViewportCamera) }
@MainActor public protocol ViewportHitTesting: AnyObject { func hitTest(_:camera:in:) -> ViewportHit<Handle, Object> }
@MainActor public protocol ViewportManipulating: ViewportHitTesting { beginDrag, continueDrag, endDrag, cancelDrag, tap, undo, redo }

// ViewportUI (MPL-2.0, Apple platforms): the gesture layer on screen, and overlays
public struct ViewportView<Content: View, Overlay: View>: View {
    public init(camera: Binding<ViewportCamera?>, renderer: some ViewportRenderer, [interaction: some ViewportManipulating,]
                onKeyPress: ((ViewportInput.KeyPress) -> Bool)? = nil,
                content: (ViewportProxy) -> Content, overlay: (ViewportProxy) -> Overlay)
}
// ViewportProxy: camera, size, project(_:), reset(), face(_:); .viewportObscuredInsets(_:)
```

**Concurrency:** the ABI's `job_run` blocks, so the session runs it on its own thread (never Swift's cooperative pool or the main actor) and feeds `outputs` from there. `cancel()` and task cancellation both call `job_cancel`. One request runs at a time per session. Two engines never slice at the same time in one app: each has its own thread pool, and memory is the limit.

**Settings order:** the profiles, then `common` (mapped through the engine's schema, choices included), then `overrides`. Overrides are checked against the schema before the engine sees them; the engine's `validate_config` errors fail the request and its warnings arrive as `.warning` outputs.

**Limits:** `estimate()` combines the engine's `job_estimate` with the memory the app can use (`os_proc_available_memory()` on iOS) and the triangle budget; thread count follows `maximumThreadCount`. Background slicing is the app's job, made easy by `progress` (`on-device.md`).

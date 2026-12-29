# SlicerKit Swift API (public surface for 0.1)

_Status: implemented for 0.1 (revision 4, 2026-12-10; the code and its DocC are the reference, this page is the overview). The products, layers, testing and releases are in [`overview.md`](overview.md); how engines plug in, in [`../engines.md`](../engines.md); decisions as SK-xx in [`../decisions/README.md`](../decisions/README.md)._

Shaped after `PhotogrammetrySession` (SK-06, `../conventions/kit.md`). Names may still shift during M1; the shape stays.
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
extension SlicingEngine {
    /// The shared settings a configuration comes with, no plate needed.
    public func commonSettings(for configuration: SlicingSession.Configuration) async throws -> [CommonSetting: SettingValue]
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
        public var common: [CommonSetting: SettingValue]       // portable intents (../engines.md)
        public var overrides: [SettingKey: String]             // engine-native keys and values
        public var labelsObjects: Bool = true                  // Klipper's exclude_object
        public var thumbnails: [ThumbnailSpecification] = []
        public var maximumThreadCount: Int? = nil              // lower it when the device runs hot
        public init(printer: PrinterProfile, process: ProcessProfile, filament: FilamentProfile)
        /// Moves the common settings to another engine's library: matching printer,
        /// nearest process and filament; the report lists what didn't carry.
        public func carried(to library: ProfileLibrary) throws -> (Configuration, CarryReport)
        /// The same, to the printer the person chose when several fit.
        public func carried(to library: ProfileLibrary, for newPrinter: PrinterProfile) throws -> (Configuration, CarryReport)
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
        case unprintable(Problem)                              // code, message, objects, height, setting (ABI 1.1)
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
    public func defaultProcess(for printer: PrinterProfile) -> ProcessProfile?  // what the slicer's profiles name, or nil
    public func defaultFilament(for printer: PrinterProfile, material: String? = nil) -> FilamentProfile?
    public func matchingPrinter(for other: PrinterProfile) -> PrinterProfile?   // across engines, when exactly one fits
    public func matchingPrinter(vendor: String?, model: String, nozzleDiameter: Double? = nil) -> PrinterProfile?  // a saved one, when exactly one fits
    public func printers(vendor: String?, model: String) -> [PrinterProfile]    // with any nozzle; empty: none by this name
}
public struct PrinterProfile: Sendable, Hashable, Identifiable {
    public var id, name, vendor: String, model: String?, otherModelNames: [String], nozzleDiameter: Double?
    public var bedOutline: [SIMD2<Double>]?                    // the corners, in mm and the printer's own coordinates
    public var bedCenter: SIMD2<Double>? { get }               // what a model's transform is relative to
    public var printableHeight: Double?                        // mm
    public var thumbnails: [SlicingSession.ThumbnailSpecification]?  // for its screen; empty: none, nil: not said
}
public struct FilamentProfile: Sendable, Hashable, Identifiable {
    public var id, name: String, vendor: String?, material: String?  // "PETG", "PLA-CF"
}

public struct CommonSetting: RawRepresentable, Hashable, Sendable {  // ../engines.md › Common settings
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
}
// .gcodePreviewPalette(_:)  (apps' feature-color tokens), .gcodePreviewControls(.hidden)
```

## The calls every app makes
SlicerKit is the one layer between an app and a slicer. **An app asks SlicerKit, and SlicerKit asks the slicer.** So the iPhone, Android and desktop apps make the same calls, whichever slicer is behind them.

| When the person | The app calls |
|---|---|
| picks a slicer | `descriptor` and `availability`: its name, version and capabilities. What it can't do stays hidden |
| opens a printer they saved | `bundledProfiles` (or `profiles(contentsOf:)`), then `printer(named:)` with the name of the profile they chose, which the app saved with the make, model and nozzle. Only without one that's still there: `matchingPrinter(vendor:model:nozzleDiameter:)`. By make, model and nozzle alone, 136 of PrusaSlicer 3.0's 170 printers fit equally with another, so the app would ask at every opening. `nil` means no one profile fits: offer `printers(vendor:model:)`, which has the printer with other nozzles, or several that fit equally. When that's empty, no profile has the name, though the slicer may call the printer something else ("Ender-5 Pro" is "Ender-5 Pro (2019)" in OrcaSlicer): offer every printer |
| picks a printer | `printers`, then `defaultProcess(for:)` and `defaultFilament(for:material:)` for what it starts with. `nil` means nothing is picked yet |
| looks at the plate | `bedOutline`, `bedCenter` and `printableHeight` of the printer. `nil` means the profiles don't say: ask for the size, don't draw another printer's bed |
| picks a print setting or a filament | `processes(for:)` and `filaments(for:)`: only what fits the printer |
| looks at the settings | `commonSettings(for:)` for the values the choice comes with, where a missing one is the profile's own; `settingsSchema` for every setting's label, limits and choices |
| changes a setting | `Configuration.common` for the 13 shared settings, `Configuration.overrides` for any other, under its key in the schema |
| slices, watches or stops | `estimate()` (will it fit in memory?), `process(requests:)`, `outputs`, `progress`, `cancel()` |
| switches to another slicer | `carried(to:)`, and shows the report of what changed on the way. When it finds no one printer that fits, it throws: offer `printers(vendor:model:)` of the other library, then `carried(to:for:)` with the one they pick, on the configuration as it was |
| previews, exports or prints the result | GCodeKit's `GCodeDocument` and `GCodeGuard` |

**What an app never does itself:**
- **Call a slicer directly,** or have code for one slicer only. The one place that names slicers is the app's list of engines.
- **Use a slicer's own setting names** (`sparse_infill_density`) in its code. They come from the schema, for a screen that lists them all.
- **Read meaning into a profile's name,** such as a layer height, a material or which printer it's for.
- **Pick the first in a list** when a call returns `nil`. No answer is an answer: show it and let the person choose.
- **Slice a made-up model** to learn a setting.

## How it behaves
**Concurrency:** the ABI's `job_run` blocks, so the session runs it on its own thread (never Swift's cooperative pool or the main actor) and feeds `outputs` from there. `cancel()` and task cancellation both call `job_cancel`. One request runs at a time per session. Two engines never slice at the same time in one app: each has its own thread pool, and memory is the limit.

**Settings order:** the profiles, then `common` (mapped through the engine's schema, choices included), then `overrides`. Overrides are checked against the schema before the engine sees them; the engine's `validate_config` errors fail the request and its warnings arrive as `.warning` outputs.

**Limits:** `estimate()` combines the engine's `job_estimate` with the memory the app can use (`os_proc_available_memory()` on iOS) and the triangle budget. While a slice runs, the session watches the app's own limit and the device's memory, and ends it with `insufficientMemory` before the system ends the app, though not at every moment (`../on-device.md`, *Safeguards in SlicerKit*, 5). Its figures are the estimate and what was available when the slice began. Thread count follows `maximumThreadCount`. Background slicing is the app's job, made easy by `progress` (`../on-device.md`).

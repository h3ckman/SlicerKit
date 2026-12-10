# SlicerKit design

_Status: proposed, revision 3 (2026-12-09, later). Decisions referenced as SK-xx live in `decisions.md`. Rev 3: SlicerKit becomes the engine-neutral core, and each slicer is its own engine package (SK-19); the core license is proposed as MPL-2.0 (SK-20, needs Alex); the core stays portable (SK-25); publishing 0.1.0 is the gate for Forge's slicing work (SK-26)._

## Goals
- Slice STL/3MF/OBJ models into G-code **on iPhone and iPad** (Mac next, visionOS later), from Swift, with **any slicer engine that implements SlicerKit's engine ABI**: OrcaSlicer first, PrusaSlicer second (`engines.md`).
- An API that feels like an Apple framework (`kit-conventions.md`, SK-15): an availability check, a `SlicingSession` modeled on RealityKit's `PhotogrammetrySession`, value types, async sequences, Foundation `Progress`.
- Apps add SlicerKit plus the engine packages they want, and get prebuilt binaries: no C++ toolchain, header paths, or compiler defines on their side.
- Engines are interchangeable: one session API, a short list of **common settings** that mean the same thing in every engine, each engine's **settings schema** for everything else, and declared **capabilities**.
- Predictable on device: memory, heat, and backgrounding are handled on purpose (`on-device.md`, SK-17).
- **Portable core:** the Swift core and GCodeKit build without Apple-only frameworks (Linux CI from the start; Android via the Swift SDK for Android later), and engine-specific logic lives in each engine's C++ shim so other platforms can reuse it (SK-25).
- Apple-style learning material: DocC and a sample project.
- **Published early:** SlicerKit 0.1.0 (with SlicerKitOrca) on GitHub are what Forge (and anyone else) builds on (SK-26).

## Non-goals (for now)
- Printer networking (Moonraker, OctoPrint), project management, or app UI in the engine-facing API. Apps own those.
- A full slicer UI. The sample shows the basics; `GCodeKitUI` ships a preview view; `SlicerKitUI` (later) a schema-driven settings form.
- Multi-material painting and colour mixing APIs.
- Translating whole profiles between engines. Switching engines carries the common settings and reports what didn't carry.

## The packages
| Product (folder) | License | What's inside |
|---|---|---|
| `SlicerKit`, `SlicerKitABI`, `GCodeKit`, `GCodeKitUI`, `SlicerKitConformance` (repo root) | MPL-2.0 (SK-20) | The engine-neutral Swift API, the C ABI header, G-code parsing and preview, the conformance kit, a tiny C test engine, docs, the sample |
| `SlicerKitOrca` (`engines/orca`) | AGPL-3.0 | `OrcaSlicerEngine` (Swift adapter), `OrcaEngineCore` (prebuilt binary: ABI shim + OrcaSlicer's libslic3r + deps), bundled Orca profiles, build scripts, patch series |
| `SlicerKitPrusa` (`engines/prusa`) | AGPL-3.0 | The same for PrusaSlicer (milestone M2) |

```mermaid
flowchart LR
  APP["App"] --> SK["SlicerKit (MPL-2.0)"]
  APP --> GKUI["GCodeKitUI"]
  APP --> ORCA["SlicerKitOrca (AGPL)"]
  APP -. "optional" .-> PRUSA["SlicerKitPrusa (AGPL)"]
  ORCA --> SK
  PRUSA --> SK
  GKUI --> GK["GCodeKit"]
  SK --> GK
  SK --> ABI["SlicerKitABI (C header)"]
  ORCA --> OBIN["OrcaEngineCore.xcframework"]
  PRUSA --> PBIN["PrusaEngineCore.xcframework"]
```
- **One repo, one manifest (SK-30).** Swift Package Manager only reads a `Package.swift` at the repo root for URL dependencies, so every product is declared there. Each engine keeps its own folder, license, lock file, CI workflow, and binary releases (`engine-orca-2.5.3-r1`, `engine-prusa-2.9.7-r1`).
- **Trade-off:** SwiftPM may download every binary target in the package even for products an app doesn't use, so an Orca-only app could also fetch PrusaSlicer's binary (downloaded, not linked: no license effect). Measure in M0; package traits (Swift 6.1) may avoid it; if it ever matters, an engine folder splits into its own repo with its history (`git filter-repo`).
- The core never contains engine code, so it can carry MPL-2.0 instead of AGPL; each engine folder carries its engine's license, and apps take on the licenses of the engines they link.

## Layers
`engines.md` has the diagram and the contract. In short:
- **SlicerKit (Swift):** the public API. It talks to native engines through the C table in `SlicerKitABI`, with `internal import`, so C types never leak into the public API. It re-exports GCodeKit so one `import SlicerKit` covers parsing.
- **Engine package (Swift):** a few lines that hand SlicerKit the engine's entry point and bundled resources.
- **Engine binary:** the ABI shim (C++) over the slicer's libslic3r and its dependencies, one dynamic framework per engine, exporting only its entry symbol (SK-22).
- **GCodeKit (MPL-2.0):** G-code parsing, header metadata, the layer model, feature names mapped across dialects. **GCodeKitUI** adds the SwiftUI `GCodePreview` (Apple's Contacts/ContactsUI split), so GCodeKit itself stays portable.

## Swift API (public surface for 0.1)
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
        case resolvedSettings                                  // the flattened config (provenance)
        case preview                                           // a GCodeDocument, parsed in process
    }
    public enum Result: Sendable {
        case gcode(GCodeFile)
        case resolvedSettings(ResolvedSettings)
        case preview(GCodeDocument)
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
        case unsupported(EngineCapability)
        case unreadableModel(URL)
        case emptyPlate
        case outsideBuildVolume(object: String)
        case unknownSetting(SettingKey)
        case invalidSetting(SettingKey, reason: String)
        case insufficientMemory(estimated: Int64, available: Int64)
        case pathConflict(objects: [String], height: Double)
        case engine(message: String)
    }
}

public struct Plate: Sendable {
    public var models: [Model]                                 // file URL or in-memory mesh, transform, overrides, copies
    public init(modelsAt urls: [URL])
}

public struct GCodeFile: Sendable, Transferable {
    public var url: URL
    public var estimate: PrintEstimate                         // duration, filament length and grams
    public var layerCount: Int
    public var thumbnails: [Thumbnail]
    public var warnings: [SlicingSession.Warning]
    public var engine: EngineDescriptor                        // which engine and binary revision
    public var kitVersion: String                              // SlicerKit version or commit
    public var profileHashes: [String: String]                 // profile ID → SHA-256 of the resolved config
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
    // …
}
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

**Concurrency:** the ABI's `job_run` blocks, so the session runs it on its own thread (never Swift's cooperative pool or the main actor) and feeds `outputs` from there. `cancel()` and task cancellation both call `job_cancel`. One request runs at a time per session. Two engines never slice at the same time in one app: each has its own thread pool, and memory is the limit.

**Limits:** `estimate()` combines the engine's `job_estimate` with the memory the app can use (`os_proc_available_memory()` on iOS) and the triangle budget; thread count follows `maximumThreadCount`. Background slicing is the app's job, made easy by `progress` (`on-device.md`).

## Settings and profiles
- **Profiles stay in each engine's format** (Orca JSON with `inherits`, PrusaSlicer INI bundles). The engine parses and resolves them; `ProfileLibrary` is the uniform catalog; the resolved config is hashed (SHA-256) so a slice records exactly what produced it.
- **Bundled:** each engine package ships a curated subset (Creality machines, their processes, generic filaments), exported from the engine's own library by a script that follows inheritance so nothing dangles. Apps can load any other folder.
- **Common settings** (`engines.md`) are the portable controls; each engine maps them to its keys in its schema.
- **Settings schema:** generated from the engine's own option registry, so an app (or `SlicerKitUI`'s form) can render every setting with the engine's labels, limits, and modes on any platform.
- **Overrides** use engine-native keys. An unknown key is an error, never silently ignored.

## Engine binaries
Each engine folder builds its own binary (`engines/<id>/scripts/build-engine.sh`; knowledge in `docs/orca-build-notes.md` and `docs/prusa-build-notes.md`):
1. The upstream slicer's core and dependencies, by the fork's own core-only build for the platform, at the release and commit in `engine.lock.json`.
2. A **dynamic framework** per platform slice from the engine's CMake project (`shim/CMakeLists.txt`): it includes the fork's build and links the ABI shim to libslic3r, so the shim gets libslic3r's exact settings and link set. Only the entry symbol is exported (SK-22); the bundled profiles ship inside the framework.
3. An XCFramework (device, simulator, later macOS), zipped, checksummed, optionally signed; attached to a draft GitHub release by CI (`docs/ci.md`).

The manifest uses a locally built `build/<Name>.xcframework` when it exists, otherwise the published release `engine.lock.json` names, so engine work and app work can happen side by side.

## Package manifest (sketch)
One `Package.swift` at the root:
```swift
// swift-tools-version: 6.1
import PackageDescription
import Foundation

// A locally built engine binary wins when it exists (build/ is gitignored); otherwise the release asset.
func engineCore(_ name: String, folder: String, release: String, checksum: String) -> Target {
    let local = "\(folder)/build/\(name).xcframework"
    return FileManager.default.fileExists(atPath: Context.packageDirectory + "/" + local)
        ? .binaryTarget(name: name, path: local)
        : .binaryTarget(name: name,
                        url: "https://github.com/h3ckman/SlicerKit/releases/download/\(release)/\(name).xcframework.zip",
                        checksum: checksum)
}

let package = Package(
    name: "SlicerKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SlicerKit", targets: ["SlicerKit"]),                 // MPL-2.0
        .library(name: "SlicerKitABI", targets: ["SlicerKitABI"]),           // for engine authors
        .library(name: "GCodeKit", targets: ["GCodeKit"]),
        .library(name: "GCodeKitUI", targets: ["GCodeKitUI"]),
        .library(name: "SlicerKitConformance", targets: ["SlicerKitConformance"]),
        .library(name: "SlicerKitOrca", targets: ["SlicerKitOrca"]),         // AGPL-3.0
        .library(name: "SlicerKitPrusa", targets: ["SlicerKitPrusa"]),       // AGPL-3.0 (M2)
    ],
    targets: [
        .target(name: "SlicerKitABI", path: "abi"),
        .target(name: "GCodeKit"),
        .target(name: "GCodeKitUI", dependencies: ["GCodeKit"]),
        .target(name: "SlicerKit", dependencies: ["SlicerKitABI", "GCodeKit"]),
        .target(name: "SlicerKitConformance", dependencies: ["SlicerKit"]),
        engineCore("OrcaEngineCore", folder: "engines/orca", release: "engine-orca-2.5.3-r1", checksum: "<sha256>"),
        .target(name: "SlicerKitOrca", dependencies: ["SlicerKit", "OrcaEngineCore"],
                path: "engines/orca/Sources/SlicerKitOrca", resources: [.copy("Profiles")]),
        .target(name: "SKTestEngine", path: "Tests/TestEngine"),            // MPL-2.0 C engine for tests
        .testTarget(name: "SlicerKitTests", dependencies: ["SlicerKit", "SKTestEngine", "SlicerKitConformance"]),
        .testTarget(name: "SlicerKitOrcaTests", dependencies: ["SlicerKitOrca", "SlicerKitConformance"],
                    path: "engines/orca/Tests"),
    ]
)
```
Checked in M0 (2026-12-10): the manifest may test for the local file. Today's `Package.swift` adds the engine targets only when the local XCFramework and the exported profiles exist (`localEngine`), and links the binary on iOS only until there's a macOS slice; release assets come in M1.

## Testing
- **Core unit tests (Swift Testing)** run on Linux and the iOS Simulator against `SKTestEngine`, a tiny MPL-2.0 engine in C that implements the ABI and writes deterministic fake G-code: request validation, schema and catalog decoding, common-setting mapping, cancellation, error mapping, profile hashing. No real engine needed, so they take seconds.
- **Conformance** (`SlicerKitConformance`, `engines.md`): every engine package runs it in CI.
- **Golden (per engine):** fixtures (`cube_20mm`, `d20_30mm`, a 28 mm mini, a decimated scan) × profiles (0.20 standard, 0.12 detail), sliced by the engine package and by the upstream desktop CLI **of the same version**. Normalize both (drop generator/date lines, thumbnail blocks, path-bearing config lines) and compare hashes; if exact matches aren't achievable (floating point, thread ordering), compare layer count, per-layer extrusion totals (±0.1%), and the time estimate (±1%). OrcaSlicer recipes: Forge's `docs/guides/orca-cli.md`; PrusaSlicer's CLI has equivalent export options (M2).
- **Cross-engine report (informational):** the same fixtures through every engine; time, filament, layers, and peak memory side by side in `benchmarks.md`. Differences are expected; regressions are not.
- **Profile resolution:** each bundled combination's flattened config matches the engine's desktop export of resolved settings.
- **Device performance:** XCTest performance tests and the sample's Benchmark screen on real devices, per engine, against `on-device.md`'s budgets.

## Sample code: *Slicing models on iPhone and iPad*
Written like Apple's sample code: small, readable, no third-party dependencies, comments that explain *why*, an Apple-format README. A universal app with an iPhone layout (canvas plus a sheet) and an iPad layout (sidebar, canvas, inspector), depending on SlicerKit by relative path and on SlicerKitOrca (and SlicerKitPrusa once it exists). The sample's source is MPL-2.0; the app it builds links an AGPL engine, so the built app is AGPL.
1. Import a model (`fileImporter`, drag and drop on iPad).
2. Pick an engine (when more than one is linked), then printer, process, and filament from its bundled profiles.
3. Slice with progress and Cancel; keep going in the background (`BGContinuedProcessingTask`).
4. Show time, filament, layer count, and warnings, with the engine and its version.
5. Scrub the layers in `GCodePreview`.
6. Share the G-code (`ShareLink`, through `GCodeFile`'s `Transferable` conformance).

A hidden Benchmark screen runs the fixtures through each linked engine. The DocC article *Getting Started with SlicerKit* follows the same steps.

## Documentation
- **DocC catalogs** for SlicerKit and GCodeKit, structured as in `kit-conventions.md`: a landing page with topic groups, Getting Started, articles (*Choosing an engine*, *Choosing profiles*, *Common settings and engine settings*, *Previewing G-code*, *Keeping memory in check*, *Slicing in the background*, *Adding an engine*), a "SlicerKit updates" page, and later a tutorial. Each engine package has a short DocC catalog of its own (what's bundled, its capabilities, its license).
- **Build:** `xcodebuild docbuild -scheme SlicerKit -destination 'generic/platform=iOS'`, then `docc process-archive transform-for-static-hosting` for GitHub Pages.

## Distribution
- **Privacy manifest** (`PrivacyInfo.xcprivacy`) in SlicerKit and in each engine package. Apple asks SDKs, including Swift packages and XCFrameworks, to describe their own use of required-reason APIs; apps can't do it for them. libslic3r and Boost touch file timestamps and disk space, so engine packages declare those after checking their binaries' symbols.
- **Signed XCFrameworks:** Xcode records a signed XCFramework's identity and alerts when it changes. Self-signed (fingerprint in the README) until there's an Apple Developer identity.

## Versions and releases
- **SlicerKit** has SemVer tags (`0.1.0`; 0.x while the API moves) and a `CHANGELOG.md`.
- **Each engine package** has SemVer tags of its own plus **engine binary releases** (`engine-orca-2.5.3-r1`) that happen only when its build inputs change, built by its CI and published by a person; its `engine.lock.json` records which binary it points at.
- **Gate G1 (SK-26):** SlicerKit 0.1.0 with its OrcaSlicer engine published on GitHub: tags, the engine binary attached, DocC on GitHub Pages, the sample building from the published packages. Forge's slicing work (its Phase 2b) starts against those releases. **G2:** SlicerKit 0.2.0 with SlicerKitPrusa.
- **1.0** means the API is frozen: after Forge 1.0 ships on it, both official engines pass conformance, and the DocC is complete.
- `EngineInfo` in every `GCodeFile` names the SlicerKit version, the engine, and its binary revision.

## Working with an app day to day (Forge)
- Keep the two repos side by side in `~/Development`: `forge` and `SlicerKit`. The folder name must match the package name so Xcode's local package overrides the GitHub dependency.
- `Forge-dev.xcworkspace` (in the `forge-ios` app repo) holds the app project plus the local `forge` and SlicerKit checkouts, so changes in any of them build together immediately.
- Forge's committed dependencies are **published versions** (`upToNextMinor` from 0.1.0), never `main` (Forge D-21). Finishing a cross-repo change means tagging SlicerKit, then moving Forge's version.
- **Engine changes:** run the engine folder's `scripts/build-engine.sh`; the manifest picks up the local binary; CI builds the release candidate; publish it, then tag SlicerKit (`docs/ci.md`).
- **Claude Code:** start in the repo you're changing; add the others with `--add-dir`, and set `CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD=1` so their `CLAUDE.md` files load too. The cross-repo handoff lives in Forge's `docs/guides/working-with-claude.md`.

## Updating an engine's upstream
Mostly automated in each engine folder (its `docs/ci.md`); people make the judgment calls:
1. **Notice:** the release watch sees a new stable upstream release and opens a tracking issue listing the upstream's dependency-recipe changes.
2. **Fork:** rebase the fork's commits onto the new tag as `core/<tag>` (`engines.md`); fix any dependency recipe that changed in a way a platform needs.
3. **Lock:** point `engine.lock.json` at the new release and fork commit, then build locally.
4. **Shim:** fix it if libslic3r's internals changed. The ABI stays the same, so SlicerKit and apps don't change.
5. **Profiles:** the bundled subset comes from the same fork commit; check apps' own profiles for renamed keys; update the common-setting mapping if a key moved.
6. **Tests:** conformance, then golden expectations regenerated with the matching desktop CLI.
7. **Release:** run the Engine build with `release=true`, publish its draft release, merge its PR, tag a minor version with the Release workflow. Apps get an update PR.

## Licensing
- **SlicerKit (MPL-2.0, SK-20):** no engine code inside, so it can be MPL-2.0 instead of AGPL; it lets anyone build on the API, including with a permissive engine, and it's the part Apple-platform companies could adopt. GCodeKit is MPL-2.0 and written from scratch (SK-14). Until Alex decides, the core is treated as AGPL-3.0 like everything else (Forge D-14).
- **Engine packages** carry their engine's license (AGPL-3.0 for OrcaSlicer and PrusaSlicer) and a `NOTICE.md` listing every library in their binary. Work adapted from other projects keeps its credit (in the fork's commit messages and the build notes). Each release binary is reproducible from its tag.
- **Apps** take on the license of every engine they link: an app with SlicerKitOrca is AGPL-3.0.

## Open questions
1. Minimum OS: iOS 17 (proposed, SK-08) or newer? The core needs nothing newer; the sample can target the latest.
2. 0.2 scope: arrange, auto-orient, lay-flat, mesh repair, and 3MF export as engine capabilities, or app concerns?
3. Bundle more vendors than Creality in the engines' 0.x subsets?
4. OrcaSlicer 2.5's Design tab (OCCT + SolveSpace, recipe in the 3MF) as a separate product of SlicerKitOrca, so apps can create and edit Orca-compatible parametric models on device. Spike first.
5. A custom (non-native) engine path, e.g. Kiri:Moto in JavaScriptCore: worth an SPI in 0.x, or only after 1.0?

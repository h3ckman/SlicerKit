# Following Apple's Kit pattern

**Status:** Current · **Updated:** 2026-12-17

SlicerKit should read like an Apple framework: one `import`, a capability check, a session object that does the long work and reports through an async sequence, value types for what goes in and comes out, nested types for options and errors, SwiftUI views beside the model API, and DocC with articles and a sample project. When you add API, find the Apple framework that already solved the same shape of problem and copy its shape. This page is the reference; `../design/api.md` has the full API sketch. Every public API follows it (SK-15). Cite its rules as `KIT-n`; numbers never change. Each rule ends with the check that covers it; "Review" means a person looks in the PR.

## The closest models
- **RealityKit's `PhotogrammetrySession`** is the template for `SlicingSession`. Both turn input files into an output file with long on-device processing and progress. Its shape: a static `isSupported`, `init(input:configuration:)`, `process(requests:)`, an `outputs` async sequence of an `Output` enum, and nested `Request`, `Result`, `Configuration`, and `Error` types.
- **Foundation Models** for availability: `SystemLanguageModel.default.availability` is a value with reasons (`.available`, `.unavailable(.deviceNotEligible)`), and `LanguageModelSession.respond(to:)` is the one-call path.
- **Vision's Swift API** (iOS 18): requests are value types with an async `perform(on:)` for one-shot work.
- **MapKit and StoreKit**: the framework ships SwiftUI views (`Map`, `ProductView`) next to the model API.
- **Contacts/ContactsUI, Photos/PhotosUI**: the UI moves to its own module when it's optional.

## Conventions
| Convention | Apple examples | SlicerKit |
|---|---|---|
| One import per technology, dependencies re-exported | `import MapKit` also brings Core Location's types | `import SlicerKit` re-exports GCodeKit (`@_exported import`); GCodeKit also stands alone (MPL-2.0, no engine). An app adds one import per engine it links (`import SlicerKitOrca`) |
| Check capability before use | `PhotogrammetrySession.isSupported`, `ObjectCaptureSession.isSupported`, `SystemLanguageModel.availability` | `engine.availability` (`.available` or `.unavailable(reason)`); `engine.descriptor.capabilities`; `session.estimate()` before a big slice |
| Long work is a session object | `URLSession`, `ARSession`, `PhotogrammetrySession`, `LanguageModelSession` | `SlicingSession`, one per plate; it can process several requests and re-slice after settings change |
| Inputs are value types nested in what they configure | `PhotogrammetrySession.Configuration`, `MKDirections.Request` | `SlicingSession.Configuration`, `SlicingSession.Request`, `Plate` |
| Progress and results as an async sequence of an enum | `PhotogrammetrySession.Outputs`: `.requestProgress`, `.requestComplete`, `.requestError`, `.processingComplete` | `SlicingSession.outputs` with the same cases, plus `.warning` |
| Foundation `Progress` for UI and composition | `URLSessionTask.progress`, `NSItemProvider.loadTransferable` | `session.progress`: bind it to `ProgressView`, or add it as a child of a `BGContinuedProcessingTask`'s progress |
| Estimate before committing | `AVAssetExportSession`'s estimate methods | `session.estimate()`: triangle count, expected peak memory, whether it fits now |
| One call for the common case | `request.perform(on:)` (Vision), `respond(to:)` (Foundation Models) | `SlicingSession.slice(_:configuration:to:)` |
| Errors as a nested enum with recovery text | `PhotogrammetrySession.Error`, `LanguageModelSession.GenerationError` | `SlicingSession.Error: LocalizedError`, e.g. `.insufficientMemory`, `.outsideBuildVolume(object:)`, `.invalidSetting(_:reason:)` |
| Extensible, string-backed identifiers | `HKQuantityTypeIdentifier`, `UTType`, `Notification.Name` | `SettingKey`: `.layerHeight`, `.sparseInfillDensity`, …, or any Orca key |
| A library object for a catalog of things | `HKHealthStore`, `WeatherService.shared`, MusicKit's catalog requests | `ProfileLibrary` (`.bundled`, `init(contentsOf:)`) |
| Swift concurrency throughout | `Sendable` types, async/await, actors | Every public type is `Sendable`; nothing blocks the main actor; the engine runs on its own thread |
| SwiftUI views next to the model, in their own module when optional | `Map`, `ProductView`; Contacts and ContactsUI, Photos and PhotosUI | `GCodePreview(document:)` in GCodeKitUI, so GCodeKit stays portable; `SettingsForm` and `ProfilePicker` in SlicerKitUI later |
| Pluggable implementations behind one API | Core Image filters by name (`CIFilter`), Audio Unit components, `URLProtocol` subclasses | Engines conform to `SlicingEngine`; apps choose which to link and which to use |
| Pin the algorithm version for reproducible results | Vision requests' `revision` (`supportedRevisions`, `currentRevision`) | `EngineDescriptor.version` and binary `revision` recorded in every `GCodeFile`, with profile hashes |
| System types for files | `URL`, `UTType`, `Transferable` | `URL` everywhere; `UTType` constants for G-code and 3MF; `GCodeFile: Transferable` for the share sheet and drag and drop |
| Availability annotations and gentle deprecation | `@available(iOS 18, *)`, `@available(*, deprecated, renamed:)` | Same: keep a renamed API for a full minor version before removing it |
| Unified logging and signposts | `Logger(subsystem:category:)`, `OSSignposter` | Subsystem `SlicerKit`; a signpost interval per slicing stage, so Instruments shows the timeline |
| Privacy manifest, signed binary | `PrivacyInfo.xcprivacy` in SDKs; signed XCFrameworks (Xcode 15+) | A manifest in SlicerKit and each engine package; engine XCFrameworks signed (`../design/overview.md` › Distribution) |
| Localized user-facing text | String Catalogs | `Localizable.xcstrings` for error messages and stage names |
| Docs and sample code | DocC landing page, Essentials, articles, tutorials, sample projects, "Updates" pages | Same structure (below) |

## What an app writes (target for 0.1)
```swift
import SlicerKit

let engine = OrcaSlicerEngine()                          // from SlicerKitOrca
guard case .available = engine.availability else { return }

let library  = try await engine.bundledProfiles
let printer  = try library.printer(named: printerName)
let process  = try library.process(named: processName, for: printer)
let filament = try library.filament(named: filamentName, for: printer)

var configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)
configuration.common[.infillDensity] = .percent(15)     // means the same in every engine

let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [modelURL]), configuration: configuration)
try session.process(requests: [.gcode(to: outputURL)])

for try await output in session.outputs {
    switch output {
    case .requestProgress(_, let fractionComplete):
        progress = fractionComplete
    case .requestComplete(_, .gcode(let file)):
        summary = "\(file.estimate.duration) · \(file.estimate.filamentGrams) g · \(file.layerCount) layers"
    case .requestError(_, let error):
        failure = error                       // SlicingSession.Error, localized
    case .processingComplete:
        break
    default:
        break
    }
}

// The common case in one call:
let file = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: outputURL)
```

## Naming
### 1. No prefixes; nest instead
No prefixes; modern Swift frameworks don't use them (`Entity`, `Product`). Nest instead: `SlicingSession.Request`, not `SKSliceRequest`.
**Check:** Review.

### 2. Follow the Swift API Design Guidelines
Follow the Swift API Design Guidelines: clarity at the point of use, argument labels that read as a phrase (`process(requests:)`, `filament(named:for:)`).
**Check:** Review.

### 3. Engine-native names stay out of the Swift surface
Engine-native names appear only as `SettingKey` raw values and in profile files. The Swift surface says *printer*, *process*, and *filament*.
**Check:** Review.

### 4. Engine package, type and id names
Engine packages are `SlicerKit<Engine>` (`SlicerKitOrca`); their types are `<Engine>Engine` (`OrcaSlicerEngine`); engine ids are lowercase (`orcaslicer`). Apps call them *slicers* in the UI; *driver* is only an analogy (SK-28).
**Check:** Review.

## Documentation, Apple style
- **A DocC catalog per product.** The landing page has a one-line abstract, an overview, and topic groups: *Essentials* (Getting Started, `SlicingSession`), *Profiles*, *Results*, *Previewing G-code*, *Errors*.
- **Articles:** *Slicing a model on device*, *Choosing printer, process, and filament profiles*, *Keeping memory in check*, *Slicing in the background*. Later, a step-by-step DocC tutorial.
- **"SlicerKit updates"**: what changed in each version, like Apple's technology-updates pages.
- **Sample code** named the way Apple names samples (*Slicing models on iPhone and iPad*), with an Apple-format README (Overview, Configure the sample code project, then sections that walk through the code). It's a universal app with an iPhone and an iPad layout.

## Checklist for new API
### 5. Name the Apple API with this shape
Which Apple API has this shape? Name it in the PR description.
**Check:** Review.

### 6. Value types in and out
Value types in and out, `Sendable`, nested where they belong.
**Check:** Review.

### 7. Async, cancellable, with progress
Async and cancellable; anything that can take over a second reports progress.
**Check:** Review.

### 8. Failures are cases of an Error enum
Failures are cases of the owning type's `Error` enum, with a localized description and a recovery suggestion.
**Check:** Review.

### 9. Symbol docs and an article
Symbol docs plus the matching article; the sample project still builds.
**Check:** Review.

### 10. Same behavior on iPhone, iPad and Mac
Same behavior on iPhone, iPad, and Mac: no UIKit-only types in the engine API, and nothing Apple-only in the portable targets (SK-25).
**Check:** Review.

### 11. Engine-neutral
Engine-neutral: it works with every engine, or it checks `descriptor.capabilities` and fails with `.unsupported`.
**Check:** Review.

## Sources
- [PhotogrammetrySession](https://developer.apple.com/documentation/realitykit/photogrammetrysession) and [Creating 3D objects from photographs](https://developer.apple.com/documentation/realitykit/creating-3d-objects-from-photographs)
- [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel)
- [Privacy manifest files](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)
- [WWDC23: Verify app dependencies with digital signatures](https://developer.apple.com/videos/play/wwdc2023/10061/)

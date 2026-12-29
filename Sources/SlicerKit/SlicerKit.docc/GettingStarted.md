# Getting Started with SlicerKit

Add SlicerKit and an engine to your app, pick profiles, and slice a model into G-code.

## Overview

Slicing takes four steps: choose an engine, load its profiles, describe the models on the
plate, and slice. The engine runs in your app's process, off the main actor, and writes the
G-code to a file you choose.

### Add the packages

SlicerKit and its engines come from one Swift package. Add it to your project, then link
`SlicerKit` and the engine product you want, such as `SlicerKitOrca`:

```swift
dependencies: [
    .package(url: "https://github.com/h3ckman/SlicerKit", from: "0.1.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "SlicerKit", package: "SlicerKit"),
        .product(name: "SlicerKitOrca", package: "SlicerKit"),
    ]),
]
```

SlicerKit itself contains no slicer. Each engine product brings one, with its own license:
read <doc:ChoosingAnEngine> before you ship.

### Check that the engine is available

An engine reports whether it can run in this process, the way Foundation Models reports
whether its model is ready. Check ``SlicingEngine/availability`` before you offer slicing:

```swift
import SlicerKit
import SlicerKitOrca

let engine = OrcaSlicerEngine()
switch engine.availability {
case .available:
    break
case .unavailable(let reason):
    // For example, the engine binary has no slice for this platform yet.
    print("Slicing isn't available: \(reason)")
    return
}
```

### Pick printer, process, and filament profiles

Each engine comes with profiles in its own format. Load them as a ``ProfileLibrary`` and pick
a printer, then a process and a filament meant for it:

```swift
let library = try await engine.bundledProfiles
let printer = try library.printer(named: "Creality Ender-3 Pro 0.4 nozzle")
var configuration = SlicingSession.Configuration(
    printer: printer,
    process: try library.process(named: "0.20mm Standard @Creality Ender3 Pro 0.4", for: printer),
    filament: try library.filament(named: "Generic PLA @System", for: printer))
```

Change the everyday settings with common settings, which mean the same in every engine:

```swift
configuration.common[.infillDensity] = .percent(15)
configuration.common[.supports] = .choice("tree")
```

<doc:ChoosingProfiles> and <doc:CommonSettingsAndEngineSettings> go further.

### Slice in one call

Describe the plate in millimeters with Z up, then slice:

```swift
let plate = Plate(models: [Plate.Model(url: modelURL, copies: 2)])
let file = try await SlicingSession.slice(plate, with: engine,
                                          configuration: configuration, to: outputURL)
print(file.estimate.duration, file.estimate.filamentGrams, file.layerCount)
```

``SlicingSession/slice(_:with:configuration:to:)`` returns a ``GCodeFile`` with the engine's
estimate of the print. Cancel the calling task to cancel the slice.

### Slice with a session for progress and warnings

When you want progress, stages, warnings, or more than one result, create a
``SlicingSession``, ask it to process requests, and read its ``SlicingSession/outputs``:

```swift
let session = try SlicingSession(engine: engine, plate: plate, configuration: configuration)

let estimate = try await session.estimate()
if !estimate.fitsInMemory {     // a warning: the person may slice anyway
    guard await confirmSlicingAnyway() else { return }
}

try session.process(requests: [.gcode(to: outputURL), .preview])
for try await output in session.outputs {
    switch output {
    case .requestProgress(_, let fractionComplete):
        progress = fractionComplete
    case .requestProgressInfo(_, let info):
        stage = info.stage?.localizedName
    case .requestComplete(_, .gcode(let file)):
        result = file
    case .requestComplete(_, .preview(let document)):
        preview = document
    case .warning(let warning):
        warnings.append(warning.message)
    case .requestError(_, let error):
        failure = error
    case .processingComplete, .processingCancelled:
        break
    default:
        break
    }
}
```

<doc:KeepingMemoryInCheck> says what can happen when the estimate doesn't fit.

The outputs end after ``SlicingSession/Output/processingComplete`` or
``SlicingSession/Output/processingCancelled``. Call ``SlicingSession/cancel()`` to stop early;
it returns at once.

### Show why a slice failed

A failure is a ``SlicingSession/Error``, with a localized description, and a reason and a
suggestion where SlicerKit has them. When the engine accepted the plate but couldn't slice it,
the error is ``SlicingSession/Error/unprintable(_:)``: its ``SlicingSession/Problem`` names the
objects concerned and the height where the problem is, so you can point at the model.

```swift
catch let error as SlicingSession.Error {
    if case .unprintable(let problem) = error {
        highlight(objectsNamed: problem.objects, atHeight: problem.height)
    }
    showAlert(error.localizedDescription, detail: error.failureReason, suggestion: error.recoverySuggestion)
}
```

### Share the result

``GCodeFile`` is `Transferable`, so you can hand it to `ShareLink` or drag it out of your app.
It records the engine and its binary revision, the SlicerKit version, and a hash of the exact
settings, so a print can always be traced and reproduced.

## See Also

- <doc:PreviewingGCode>
- <doc:KeepingMemoryInCheck>
- <doc:SlicingInTheBackground>

# ``SlicerKit``

Slice 3D models into G-code on iPhone and iPad, with the slicer engine of your choice.

## Overview

SlicerKit turns models into G-code on the device, with no server and no network. It's the
engine-neutral part of a family of packages: you describe a plate, pick printer, process, and
filament profiles, and slice with an engine such as OrcaSlicer, which comes from its own
package (`SlicerKitOrca`). The same code slices with any engine that implements SlicerKit's
engine ABI.

```swift
import SlicerKit
import SlicerKitOrca

let engine = OrcaSlicerEngine()
let library = try await engine.bundledProfiles
let printer = try library.printer(named: "Creality Ender-3 Pro 0.4 nozzle")
var configuration = SlicingSession.Configuration(
    printer: printer,
    process: try library.process(named: "0.20mm Standard @Creality Ender3 Pro 0.4", for: printer),
    filament: try library.filament(named: "Generic PLA @System", for: printer))
configuration.common[.infillDensity] = .percent(15)

let file = try await SlicingSession.slice(Plate(modelsAt: [modelURL]), with: engine,
                                          configuration: configuration, to: outputURL)
```

A ``SlicingSession`` does the work: it estimates what a plate needs before you commit to it,
reports progress and warnings as an async sequence, and cancels cleanly, including when the
system runs short of memory. Each ``GCodeFile`` records the engine, its binary revision, and a
hash of the exact settings, so every print can be traced and reproduced.

SlicerKit brings GCodeKit with it, so you can read any G-code file, and the optional
GCodeKitUI product draws it in 3D.

## Topics

### Essentials

- <doc:GettingStarted>
- ``SlicingSession``
- ``SlicingEngine``
- ``NativeEngine``

### Engines

- <doc:ChoosingAnEngine>
- ``EngineDescriptor``
- ``EngineCapability``
- ``EngineAvailability``

### Profiles

- <doc:ChoosingProfiles>
- ``ProfileLibrary``
- ``PrinterProfile``
- ``ProcessProfile``
- ``FilamentProfile``
- ``ProfileSource``

### Settings

- <doc:CommonSettingsAndEngineSettings>
- ``SlicingSession/Configuration``
- ``CommonSetting``
- ``SettingValue``
- ``SettingKey``
- ``SettingsSchema``

### Plates

- ``Plate``

### Results

- ``GCodeFile``
- ``PrintEstimate``
- ``SlicingSession/ResolvedSettings``
- ``SlicingSession/Warning``
- ``SlicingSession/Error``
- ``SlicingSession/Problem``
- ``UniformTypeIdentifiers/UTType/gcode``

### Previewing G-code

- <doc:PreviewingGCode>
- ``GCodeDocument``

### Running on device

- <doc:KeepingMemoryInCheck>
- <doc:SlicingInTheBackground>

### Errors

- ``SlicingSession/Error``
- ``ProfileLibrary/LookupError``

### Updates

- <doc:SlicerKitUpdates>

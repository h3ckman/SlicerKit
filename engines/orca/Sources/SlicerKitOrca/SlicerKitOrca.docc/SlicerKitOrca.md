# ``SlicerKitOrca``

Slice models with OrcaSlicer's engine, on the device.

## Overview

SlicerKitOrca brings OrcaSlicer's slicing engine to SlicerKit. You use it through SlicerKit's
own API: create an ``OrcaSlicerEngine``, choose a printer, process, and filament from its
profiles, and run a `SlicingSession`. Everything SlicerKit documents for engines in general
applies here; this catalog covers what is particular to OrcaSlicer.

```swift
import SlicerKit
import SlicerKitOrca

let engine = OrcaSlicerEngine()
guard case .available = engine.availability else { return }

let library = try await engine.bundledProfiles
let printer = try library.printer(named: "Creality Ender-3 Pro 0.4 nozzle")
let configuration = SlicingSession.Configuration(
    printer: printer,
    process: try library.process(named: "0.20mm Standard @Creality Ender3 Pro 0.4", for: printer),
    filament: try library.filament(named: "Generic PLA @System", for: printer))

let file = try await SlicingSession.slice(Plate(modelsAt: [modelURL]), with: engine,
                                          configuration: configuration, to: outputURL)
```

The engine runs inside your app's process. Nothing goes to a server, and nothing in
SlicerKitOrca uses the network.

> Important: SlicerKitOrca is licensed under the GNU Affero General Public License, version 3,
> because OrcaSlicer is. An app that links this product links OrcaSlicer's engine and takes
> on its license. SlicerKit itself, GCodeKit, and GCodeKitUI are MPL-2.0 and don't carry that
> obligation; use them with another engine if the AGPL doesn't suit your app.

> Important: Your app also passes on the notices of everything the engine carries.
> ``SlicerKitOrcaLicenses/notices()`` gives you each one with its full text, offline, for an
> acknowledgements screen.

## Topics

### Essentials

- <doc:SlicingWithOrcaSlicer>
- ``OrcaSlicerEngine``

### Licenses

- ``SlicerKitOrcaLicenses``

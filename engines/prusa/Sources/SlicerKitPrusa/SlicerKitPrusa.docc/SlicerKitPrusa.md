# ``SlicerKitPrusa``

Slice models with PrusaSlicer's engine, on the device.

## Overview

SlicerKitPrusa brings PrusaSlicer's slicing engine to SlicerKit. You use it through SlicerKit's
own API: create a ``PrusaSlicerEngine``, choose a printer, process, and filament from its
profiles, and run a `SlicingSession`. Everything SlicerKit documents for engines in general
applies here; this catalog covers what is particular to PrusaSlicer.

```swift
import SlicerKit
import SlicerKitPrusa

let engine = PrusaSlicerEngine()
guard case .available = engine.availability else { return }

let library = try await engine.bundledProfiles
guard let printer = library.printers(vendor: "Prusa", model: "CORE One").first,
      let process = library.defaultProcess(for: printer),
      let filament = library.defaultFilament(for: printer) else { return }
let configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)

let file = try await SlicingSession.slice(Plate(modelsAt: [modelURL]), with: engine,
                                          configuration: configuration, to: outputURL)
```

The engine runs inside your app's process. Nothing goes to a server, and nothing in
SlicerKitPrusa uses the network.

> Important: The engine carries a beta of PrusaSlicer, 3.0.0-beta1. `EngineDescriptor.isPrerelease`
> is `true` for it, so an app can say so where people choose a slicer.

> Important: SlicerKitPrusa is licensed under the GNU Affero General Public License, version 3,
> because PrusaSlicer is. An app that links this product links PrusaSlicer's engine and takes
> on its license. SlicerKit itself, GCodeKit, and GCodeKitUI are MPL-2.0 and don't carry that
> obligation; use them with another engine if the AGPL doesn't suit your app.

> Important: Your app also passes on the notices of everything the engine carries.
> ``SlicerKitPrusaLicenses/notices()`` gives you each one with its full text, offline, for an
> acknowledgements screen.

## Topics

### Essentials

- <doc:SlicingWithPrusaSlicer>
- ``PrusaSlicerEngine``

### Licenses

- ``SlicerKitPrusaLicenses``

# Choosing an engine

Decide which slicer engines your app links, check what each can do, and keep your code
engine-neutral.

## Overview

SlicerKit defines how an app slices; engines do the slicing. Each engine is its own product
that you link when you want it: `SlicerKitOrca` for OrcaSlicer, and `SlicerKitPrusa` for
PrusaSlicer, which is a beta. An app can link one engine or several, and the code that drives them is the same.

### Engines are packages

An engine product provides a type that conforms to ``SlicingEngine``, such as
`OrcaSlicerEngine`. Inside, it wraps a ``NativeEngine``: a compiled engine binary that
implements SlicerKit's C ABI (`abi/sk_engine.h`). The binary ships as an XCFramework with the
engine's bundled profiles, and exports a single entry point, so two engines built on the same
C++ code can live in one app.

```swift
import SlicerKit
import SlicerKitOrca
import SlicerKitPrusa

let engines: [any SlicingEngine] = [OrcaSlicerEngine(), PrusaSlicerEngine()]
```

Linking an engine costs app size and some clean memory that the system can reclaim. Only the
engine that's slicing allocates working memory. One slice runs at a time in an app, whichever
engine it's for: a second session's slice waits for its turn, because memory is the limit on a
phone.

### Check availability

``SlicingEngine/availability`` says whether an engine can run in this process, and why not:

- ``EngineAvailability/Reason/abiMismatch(engine:supported:)``: the engine binary was built
  for another version of SlicerKit's ABI. An `engine` version of 0 means there's no engine
  binary at all, as on a platform the engine has no build for yet.
- ``EngineAvailability/Reason/missingResources``: the engine's data files, such as its
  bundled profiles, are missing.
- ``EngineAvailability/Reason/invalidDescriptor``: the engine didn't describe itself
  correctly.

An unavailable engine never crashes your app. Creating a ``SlicingSession`` with one throws
``SlicingSession/Error/engineUnavailable(_:)``.

### Ask what an engine can do

Every engine describes itself with an ``EngineDescriptor``: its identifier, name, version,
binary revision, license, and ``EngineDescriptor/capabilities``. Engines differ: one may
read 3MF files and another not, one may offer organic supports. Show only what the engine
supports:

```swift
let capabilities = engine.descriptor.capabilities
let acceptsMeshes = capabilities.contains(.meshInput)
let showsTreeSupports = capabilities.contains(.treeSupports)
let canCancel = capabilities.contains(.cancel)
```

A session refuses a plate or configuration that needs a capability the engine lacks, such as
a model format, in-memory meshes, or thumbnails, with
``SlicingSession/Error/unsupported(_:)`` when you create it, before any slicing starts.

### Mind the license

SlicerKit, GCodeKit, GCodeKitUI, and the conformance kit are MPL-2.0. Each engine product
carries its engine's license: OrcaSlicer and PrusaSlicer are AGPL-3.0, so an app that links
`SlicerKitOrca` or `SlicerKitPrusa` links AGPL-3.0 code and takes on its terms, including offering the
corresponding source to the people who use the app. ``EngineDescriptor/license`` reports each
engine's SPDX identifier at run time. Decide which engines to ship with that in mind: an app
that uses only GCodeKit, to read and preview G-code from any slicer, links no engine at all.

### Keep your code engine-neutral

Write your slicing code against ``SlicingEngine``, not a concrete engine type:

- Use ``CommonSetting`` for everyday settings. Each engine maps them to its own keys, so a
  configuration keeps its intent when the person switches engines.
- Check capabilities rather than engine identifiers before showing a feature.
- Move a configuration to another engine with
  ``SlicingSession/Configuration/carried(to:)``, or with
  ``SlicingSession/Configuration/carried(to:for:)`` for a printer the person picked, and show its
  report.
- Say that an engine is a beta where people choose it: ``EngineDescriptor/isPrerelease``.
- Build settings screens from ``SlicingEngine/settingsSchema``, which comes from the engine's
  own option registry, rather than from a list of keys in your app.

## See Also

- <doc:ChoosingProfiles>
- <doc:CommonSettingsAndEngineSettings>

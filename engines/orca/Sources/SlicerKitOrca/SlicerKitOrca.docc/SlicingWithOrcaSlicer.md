# Slicing with OrcaSlicer

Learn what OrcaSlicer's engine supports on the device: platforms, profiles, settings, memory,
and the features it leaves out.

## Overview

``OrcaSlicerEngine`` runs OrcaSlicer's own slicing code, the same code the desktop app uses.
It is built from a fork of OrcaSlicer that adds a build for iOS and leaves the slicing code
as it is, so a plate sliced on an iPhone should give the same G-code as the same plate
sliced in the desktop app with the same settings. The engine's `descriptor` says which OrcaSlicer release it
carries (`version`) and which build of SlicerKit's engine binary (`revision`).

### Check where the engine runs

The engine binary has slices for iOS and iPadOS devices and for the iOS Simulator on Apple
silicon (arm64 only, so build simulator targets for arm64). On other platforms the product
still builds, and the engine reports `.unavailable`. Check before you offer slicing:

```swift
let engine = OrcaSlicerEngine()
switch engine.availability {
case .available:
    showSliceButton()
case .unavailable(let reason):
    showMessage(reason)
}
```

### Choose profiles

The engine ships with OrcaSlicer's Creality printer profiles, their processes and filaments,
and OrcaSlicer's generic filament library, inside its framework. Read them with
`bundledProfiles`. Profiles for other printers come from any folder of OrcaSlicer profiles,
such as a vendor folder from OrcaSlicer's repository or profiles a person exported from the
desktop app; load one with `profiles(contentsOf:)`. A printer, process, and filament in one
configuration must come from the same library.

A configuration from profiles can be carried to another library with `carried(to:)`, which
keeps the printer and picks the nearest process and filament there.

### Set common settings and Orca settings

SlicerKit's common settings reach OrcaSlicer's own keys:

| Common setting | OrcaSlicer keys |
|---|---|
| `layerHeight` | `layer_height` |
| `firstLayerHeight` | `initial_layer_print_height` |
| `wallCount` | `wall_loops` |
| `topLayers`, `bottomLayers` | `top_shell_layers`, `bottom_shell_layers` |
| `infillDensity`, `infillPattern` | `sparse_infill_density`, `sparse_infill_pattern` |
| `supports` | `enable_support` and `support_type` |
| `brimWidth` | `brim_type` and `brim_width` |
| `skirtLoops` | `skirt_loops` |
| `seamPosition` | `seam_position` |
| `nozzleTemperature` | `nozzle_temperature` and its first-layer value |
| `bedTemperature` | the temperature of every bed plate type, and the first-layer values |

Any other setting is an override, a string by OrcaSlicer's key, as the desktop app's configuration
files name it. The engine's `settingsSchema` lists every key with its kind, range, and
choices. An override wins over a common setting for the same key, and an override the schema
doesn't know fails with `SlicingSession.Error.unknownSetting(_:)` before slicing starts.

```swift
var configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)
configuration.common[.infillDensity] = .percent(20)
configuration.overrides["ironing_type"] = "top"
```

### Place models

Models load from STL files or come from memory as meshes. A model without a transform is
placed by the engine, which arranges every object on the bed. A model with a transform is
placed where the transform puts it, in millimeters relative to the center of the bed, the
same in every SlicerKit engine.

### Plan for memory

The engine estimates a plate's peak memory itself (the `estimate` capability): about
150 MB to start, plus about 2 KB for every triangle, and half as much again with supports.
Call `estimate()` before slicing a big plate, and see *Keeping memory in check* in
SlicerKit's documentation for what to do when it doesn't fit.

### Know what's left out

The engine declares its features in `descriptor.capabilities`. It supports cancellation,
progress, estimates, meshes in memory, STL, OBJ and 3MF files, thumbnails, object labels
for Klipper's exclude_object, tree and organic supports, and Arachne walls. Some of the
desktop app's features don't apply on a phone, or aren't part of SlicerKit's engine yet:

- 3MF files: the engine reads their meshes and places them itself; the project settings,
  plates and per-object settings a 3MF from the desktop app carries are not used.
- Thumbnails: the engine draws them on the CPU (an isometric view in the first filament's
  color, on a transparent background) and embeds them as PNG, JPG or QOI, as many as
  `SlicingSession.Configuration.thumbnails` lists, from 1 to 999 pixels a side.
- Per-object settings: not yet; give every object on the plate the same settings.
- Post-processing scripts: never; a phone can't run the desktop's scripts, so the engine
  ignores them.
- Printer networking: never in SlicerKit; send the G-code with your own code.

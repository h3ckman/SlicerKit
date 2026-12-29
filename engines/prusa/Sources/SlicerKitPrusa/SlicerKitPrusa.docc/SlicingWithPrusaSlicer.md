# Slicing with PrusaSlicer

Learn what PrusaSlicer's engine supports on the device: platforms, printers, settings, memory,
and the features it leaves out.

## Overview

``PrusaSlicerEngine`` runs PrusaSlicer's own slicing code, the same code the desktop app uses.
It is built from a fork of PrusaSlicer that builds the slicing code without the desktop app. The
engine's tests slice the same models with the same settings as the desktop app, on a Mac and in the
iOS Simulator, and compare the results: the layers are the same, the filament is within 1% and the
time within 3%. No test has run on a real device yet. Several models on one plate stand in other
places than the desktop app puts them (<doc:#Place-models>).

The engine's `descriptor` says which PrusaSlicer release it carries (`version`) and which build of
SlicerKit's engine binary (`revision`).

### Check where the engine runs

The engine binary has slices for iOS and iPadOS devices, for the iOS Simulator on Apple silicon
(arm64 only, so build simulator targets for arm64), and for Macs with Apple silicon. Elsewhere the
product still builds, and the engine reports `.unavailable`.

### Choose profiles

The engine ships with PrusaSlicer's own profiles for Prusa's printers, and profiles for the
Creality Ender-3 Pro. Read them with `bundledProfiles`. The first call in an app works the list out,
on every processor. In the iOS Simulator on a Mac with an M3 Max, that takes 0.7 seconds on all 14
cores and 1.2 seconds on 6. After that it's there at once.

A printer that comes with a choice of nozzles is one profile for each. The list has the nozzle that
the printer is sold with first:

```swift
let nozzles = library.printers(vendor: "Prusa", model: "CORE One")
let printer = nozzles.first      // 0.4 mm, high flow
```

Some printers start without a print setting: their own profile names one that PrusaSlicer 3.0.0-beta1
doesn't have, as for the MINI with a 0.4 mm nozzle. `defaultProcess(for:)` is `nil` then. Don't pick
one for the person: show `processes(for:)`, and let them slice once they've chosen.

A CORE One has two nozzles of 0.4 mm, a plain and a high-flow one. So
`matchingPrinter(vendor:model:nozzleDiameter:)` gives `nil` for that size: ask the person which one
is in the printer.

The list leaves out printers with several tools and those with a filament changer. It names a
flexible filament's material `TPU`, where PrusaSlicer says `FLEX`.

For other printers, `profiles(contentsOf:)` loads a folder of PrusaSlicer 3.0 profiles (YAML). Files
from PrusaSlicer 2 don't load.

### Set common settings and PrusaSlicer's settings

SlicerKit's common settings reach PrusaSlicer's own keys:

| Common setting | PrusaSlicer keys |
|---|---|
| `layerHeight` | `layer_height` |
| `firstLayerHeight` | `first_layer_height` |
| `wallCount` | `perimeters` |
| `topLayers`, `bottomLayers` | `top_solid_layers`, `bottom_solid_layers` |
| `infillDensity`, `infillPattern` | `fill_density`, `fill_pattern` |
| `supports` | `support_material` and `support_material_style` |
| `brimWidth` | `brim_type` and `brim_width` |
| `skirtLoops` | `skirts` |
| `seamPosition` | `seam_position` |
| `nozzleTemperature` | `temperature` and `first_layer_temperature` |
| `bedTemperature` | `bed_temperature` and `first_layer_bed_temperature` |

Any other setting is an override, a string by PrusaSlicer's key. The engine's `settingsSchema` lists
every key with its kind, range, and choices. An override wins over a common setting for the same key,
and one the schema doesn't know fails with `SlicingSession.Error.unknownSetting(_:)` before slicing
starts.

### Place models

Models load from STL files or come from memory as meshes. A model with a transform is placed where
the transform puts it, in millimeters relative to the center of the bed, the same in every
SlicerKit engine. Models without one are set in rows around the middle of the bed: the desktop app's
arranging isn't in this beta's core.

The rows leave room for supports, rafts and brims, and for the print head when models are printed one
at a time. On a plate that's too full for that, models are 6 mm apart, and what's printed around them
may meet. Organic supports may still meet on any plate, since they lean out, and so may supports and
rafts of models with points, such as stars. On an almost full bed, both can also pass its edge, and
the slice then warns about it.

### Plan for memory

The engine estimates a plate's peak memory itself (the `estimate` capability), from the triangles,
the walls, the layers, the infill, the supports and the settings that cut walls into short moves. It
keeps the whole G-code in memory while it slices, so what makes many moves takes the most:

- **Gyroid and honeycomb infill in a large part.** At 15%, a cube of 200 mm takes 0.3 GB with grid
  infill, 2.5 GB with honeycomb and 8.8 GB with gyroid, too much for a phone.
- **Dense infill whose lines cross in three directions** (triangles, cubic, stars). At 100%, the same
  cube takes 2.9 GB with triangles and 0.7 GB with plain lines.
- **A rough surface,** as on a 3D scan. A rough ball of 100 mm takes about twice as much as a smooth
  one, and 2.8 GB in layers of 0.1 mm.
- **Supports under a large area,** organic ones or with the honeycomb pattern: a top of 180 mm on a
  thin leg, 200 mm high, takes 1.9 or 2.2 GB. With the usual lines it takes 0.2 GB.
- **Fuzzy skin, and scarf seams along whole walls.** On the cube of 200 mm, fuzzy skin takes 0.8 GB
  and such seams 1.4 GB, instead of 0.3 GB.
- **Thin walls, or many small parts, at high infill.** Each infill line is about two moves, however
  short it is. At 100%, an open box of 200 mm with 3 mm walls takes 1.2 GB, more than a solid cube of
  the same size.
- **Many small holes,** round or not, as in a ventilation grille. Each has walls of its own, and
  PrusaSlicer needs much memory to put the lines between them in order. A panel of 200 mm that's 4 mm
  thick takes 3.0 GB with 1,600 round holes of 2 mm and 3.3 GB with square ones, and one that's 20 mm
  thick 9.7 GB with round ones.
- **Ironing of all solid surfaces where layers have no sparse infill,** in thin walls or with infill
  over 95%: PrusaSlicer irons those layers whole. An open box of 100 mm with 1.2 mm walls takes 1.2 GB.
- **A broad, gentle slope,** where every layer has solid places, and more so with many solid layers
  or ironing. A dome of 150 mm, 30 mm high, takes 0.4 GB, and 0.8 GB with all solid surfaces ironed.

These were measured on a Mac. For the 368 slices that it's fitted to, the estimate is at least the
highest of their runs and mostly at most twice that. Most of them ran only once, so one may take more
another time, and no phone has confirmed the numbers yet. An ordinary full plate of round parts with
organic supports takes 1.0 GB, for instance, and its estimate is 1.6 GB. For dense honeycomb in thin
walls it's up to 3.5 times too high, for a heat sink with many thin fins and for many walls around
square holes up to 3.2 times, and for cylinders with many walls, some signs with many small letters
and some thin panels with many holes up to 2.8 times. The
[engine's build notes](https://github.com/h3ckman/SlicerKit/blob/main/docs/engines/prusa-build-notes.md)
have every slice, and the rarer cases that the estimate gets wrong.

So neither answer is certain. A plate under the limit most likely fits, though a big one can be stopped
all the same. One far over the limit most likely doesn't fit, and one a little over may well. Call
`estimate()` before you slice a big plate. When it's over the app's limit, warn people and let them
slice anyway, and tell them what can happen:

- **The slice may stop** with `insufficientMemory`, when SlicerKit sees the app come close to its limit,
  or when the G-code may not fit. The second can happen to a plate whose estimate is under the limit too,
  and to one that would have fitted. So show the error's text whenever it comes, not only after a warning.
- **That watch isn't a guarantee.** Memory can grow faster than it looks, and iOS then closes the app. So
  save people's work before a slice like that starts.

*Keeping memory in check* in SlicerKit's documentation says how an app's limit is found, and what
happens under critical memory pressure on the device during a slice.

### Know what's left out

The engine declares its features in `descriptor.capabilities`. It supports cancellation, progress,
estimates, meshes in memory, STL files, thumbnails, object labels for Klipper's exclude_object, tree
and organic supports, and Arachne walls. Some of the desktop app's features don't apply on a phone,
or aren't part of this engine yet:

- 3MF, OBJ, and STEP files: read them with your own code and pass the meshes.
- Binary G-code: the engine writes plain text, so SlicerKit can check and preview it.
- Per-object settings: not yet; give every object on the plate the same settings.
- Post-processing scripts: never; a phone can't run the desktop's scripts, so the engine ignores
  them.
- Printer networking: never in SlicerKit; send the G-code with your own code.

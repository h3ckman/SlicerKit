# Slicing models on iPhone and iPad

Turn a 3D model into G-code on the device with SlicerKit and OrcaSlicer, then preview and share it.

## Overview

This sample slices a model the way a slicing app does, in three steps: pick a **model**, pick a
**printer, process, and filament** with a couple of settings, and **slice**. Before slicing it
estimates the memory the slice needs; while slicing it shows each stage with a progress bar and
a Cancel button; afterward it shows the print time, filament, layers, and warnings, which
engine made the file, and buttons to preview the G-code in 3D and share it.

The sample also shows G-code by itself: a file bundled with the sample (a 28 mm mini, sliced
by OrcaSlicer 2.5.3 at 0.20 mm with tree supports), or any file you open from the Files app,
in `GCodePreview` from GCodeKitUI.

It's a universal app built on a `NavigationSplitView`. On iPad the steps and G-code files sit
in a sidebar next to the current step. On iPhone the split view collapses into a single
navigation stack: the steps come first, and each opens full screen.

The sample's source is MPL-2.0, like SlicerKit's core. The app it builds links SlicerKitOrca,
OrcaSlicer's engine, which is AGPL-3.0, so the built app is AGPL-3.0.

## Configure the sample code project

Open `SlicingModels.xcodeproj` in Xcode 27 or later. The project depends on SlicerKit through
the repository's root package (`../..`), so it builds the code in your checkout. It uses three
of the package's products: SlicerKit (the slicing API), SlicerKitOrca (the engine), and
GCodeKitUI (the preview).

SlicerKitOrca's engine binary comes from `engines/orca/build/OrcaEngineCore.xcframework` when
you've built it (`engines/orca/scripts/build-engine.sh`), otherwise from the release that
`engines/orca/engine.lock.json` names, which Xcode downloads when it resolves the package. The
engine runs on iOS and iPadOS devices and in the Simulator on Apple silicon; elsewhere it
reports itself unavailable, and the sample says so.

To run on a device, create `Configuration/Team.local.xcconfig` (Git ignores it) with your
team, for example `DEVELOPMENT_TEAM = ABCDE12345`. The simulator needs nothing.

## Keep the state in one model

`AppModel` is an `@Observable` class the app puts in the environment. It holds the engine
(`OrcaSlicerEngine()`, typed as `any SlicingEngine`, so nothing else in the sample depends on
which engine it is), the chosen model file, the profiles and settings, and the latest estimate
and slice. Each screen is a small view that reads and binds to it.

## Pick a model

`ModelScreen` lists the bundled sample model and the files you import. The importer accepts the
formats the engine reads, taken from its capabilities (`.stlInput`, `.threeMFInput`,
`.objInput`). `ModelFile.importing(_:)` copies an imported file into the app's caches: a file
from the Files app is readable only while its security scope is open, and the engine reads the
model later, on its own thread.

SlicerKit takes models in millimeters with Z up. A model from a USDZ file (meters, Y up)
needs converting first.

## Check the engine and pick profiles

`ProfilesScreen` starts with the engine: its `availability` (check it before slicing, as with
`SystemLanguageModel.availability`), and its descriptor's name, version, binary revision,
license, and capabilities.

`AppModel.loadProfiles()` loads `engine.bundledProfiles` and `engine.settingsSchema` once,
when the app starts. The pickers offer every printer, then only the processes and filaments
meant for that printer (`library.processes(for:)`, `library.filaments(for:)`). When the
printer changes, `AppModel` keeps the process and filament if they're still compatible, and
otherwise picks the first that is.

## Use common settings

Infill density and supports are `CommonSetting`s: they use SlicerKit's words and units, and
every engine maps them to its own keys, so they survive a switch of engine.

```swift
configuration.common[.infillDensity] = .percent(infillDensity)
configuration.common[.supports] = .choice("tree")
```

The settings screen shows a common setting only when the engine's settings schema maps it
(`schema.settings(for:)`), and offers tree supports only when the engine has the
`.treeSupports` capability.

The sample also sets one engine-native override. OrcaSlicer has a bed temperature for each
kind of build plate, and `AppModel.configuration` sets `curr_bed_type` to the textured PEI
plate, only when the engine's schema has that key. SlicerKit 0.6.0's engine needs it: with no
plate named it takes the Cool Plate, which heats PLA to 35 °C and ABS not at all. Newer
engines start with the plate OrcaSlicer's desktop app would, so the override goes once a
release has one ([#144](https://github.com/h3ckman/SlicerKit/issues/144)).

## Estimate before slicing

`SliceScreen` calls `AppModel.updateEstimate()` from `task(id:)`, so changing the model or a
setting estimates again. It creates a `SlicingSession` off the main actor (that starts an
engine instance) and calls `estimate()`. The screen shows the triangle count and the expected
peak memory against the memory the app can still use, and warns when the slice may not fit:
iOS ends an app that runs out of memory without warning, so say so before slicing.

## Slice with progress and Cancel

`AppModel.startSlice()` creates a session and asks it for a G-code file:

```swift
try session.process(requests: [.gcode(to: output)])
for try await output in session.outputs { … }
```

`follow(_:name:)` reads `outputs`: `.requestProgressInfo` carries the engine's stage, whose
`localizedName` labels the `ProgressView`, and `.requestProgress` the fraction complete.
`.requestComplete` brings the `GCodeFile`; `.requestError` an error, shown with its
`localizedDescription`, `failureReason`, and `recoverySuggestion`. The call ends with
`.processingComplete` or, after Cancel (`session.cancel()`), `.processingCancelled`. Critical
memory pressure also cancels a slice, after an `.insufficientMemory` error.

When the device runs hot (`ProcessInfo.thermalState`) or Low Power Mode is on, the sample caps
the engine's worker threads with `Configuration.maximumThreadCount`.

## Keep slicing when the app goes to the background

While it slices, the sample asks for a little time to finish with
`beginBackgroundTask(withName:expirationHandler:)`. If the time runs out, it cancels the slice
cleanly rather than leaving it suspended halfway.

On iOS and iPadOS 26 and later, an app can keep a long slice going in the background with a
`BGContinuedProcessingTask`, which shows the progress in system UI. Submit a
`BGContinuedProcessingTaskRequest` with an identifier the app lists in
`BGTaskSchedulerPermittedIdentifiers`. In the task's launch handler, add `session.progress` as
a child of the task's `progress`, cancel the session from the task's `expirationHandler`, and
call `setTaskCompleted(success:)` when the outputs end. Ask for one only for slices still
running after a few seconds, so quick slices never show system UI.

## Show the result

`ResultSections` shows what the engine reported in the `GCodeFile`: the print time and filament
(`file.estimate`), the layer count, and the warnings. It also shows where the file came from:
the engine's name, version, and binary revision, the SlicerKit version, and the settings hash,
a SHA-256 of the exact settings the engine sliced with.

**Preview** opens the file in `PreviewScreen`, the same screen the G-code files use.
**Share** is a `ShareLink`: `GCodeFile` is `Transferable`, so it goes to the share sheet as a
`.gcode` file.

## Read the G-code off the main actor

`PreviewScreen` asks `AppModel.read(_:)` for the file when it appears, and the model reads it in
its own task. The read isn't tied to the screen's lifecycle: in a collapsed split view, SwiftUI
can start a detail screen's task and cancel it during the transition without starting it again.
Opening another file cancels the read in progress.
`GCodeDocument(contentsOf:)` streams the file in chunks and keeps every move in compact
columns, about 40 bytes per move.

## Show it with GCodePreview

`GCodePreview(document:)` is all the screen needs. It brings the controls desktop slicers have:
a layer range slider, a move slider for the top layer, a legend with the coloring menu, and a
view button. Gestures, pointer, and keyboard follow Forge's 3D-canvas conventions. See the
*Previewing G-code* article in GCodeKitUI's documentation.

## Measure on your devices

The sidebar's More menu has *Preview Benchmark*. It repeats the bundled mini on the bed, one
copy or a grid of 16 or 60. It then measures parse time, the time to the first frame, memory,
and frame times while scrubbing a layer per frame and orbiting, at the display's full rate
(120 Hz on ProMotion, which `CADisableMinimumFrameDurationOnPhone` in the Info.plist allows on
iPhone). Run it on a device: the simulator draws with the Mac's GPU.

The preview draws with Sampo3D's wgpu renderer, GCodeKitUI's default. The benchmark
measures GCodeKitUI's Metal renderer and then wgpu on the same plate, and the preview screen's
toolbar has a menu to switch between them.

## About the bundled files

`TwistedHexagon.stl` is a hexagonal prism 30 mm across its corners and 30 mm tall, twisted 60°
from bottom to top: 372 triangles, made for this sample by `Scripts/make-sample-model.py`.

`Mini.gcode` is OrcaSlicer 2.5.3's output for a procedural test model made for SlicerKit,
sliced for a Creality Ender-3 Pro. Its settings block is trimmed to the keys a preview reads:
layer height, nozzle and filament diameter, filament color, bed shape, and the profile names.

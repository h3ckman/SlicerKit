# Slicing models on iPhone and iPad

Show sliced G-code in 3D with GCodeKitUI, the way desktop slicers do, made for touch.

## Overview

This sample grows with SlicerKit's 0.1.0 milestone. Today it shows G-code: a file bundled
with the sample (a 28 mm mini, sliced by OrcaSlicer 2.5.3 at 0.20 mm with tree supports), or
any file you open from the Files app. Importing models and slicing them on the device with
SlicerKit and SlicerKitOrca come next.

It's a universal app: on iPhone the file list comes first and the preview fills the screen;
on iPad the list sits in a sidebar next to the preview.

## Configure the sample code project

Open `SlicingModels.xcodeproj` in Xcode 27 or later. The project depends on SlicerKit through
the repository's root package (`../..`), so it builds the code in your checkout.

To run on a device, create `Configuration/Team.local.xcconfig` (Git ignores it) with your
team, for example `DEVELOPMENT_TEAM = ABCDE12345`. The simulator needs nothing.

## Read the G-code off the main actor

`PreviewScreen` reads the file in a `task`, so leaving the screen cancels a long read.
`GCodeDocument(contentsOf:)` streams the file in chunks and keeps every move in compact
columns, about 40 bytes per move.

## Show it with GCodePreview

`GCodePreview(document:)` is all the screen needs. It brings the controls desktop slicers have:
a layer range slider, a move slider for the top layer, a legend with the coloring menu, and a
view button. Gestures, pointer, and keyboard follow Forge's 3D-canvas conventions. See the
*Previewing G-code* article in GCodeKitUI's documentation.

## Measure on your devices

The file list's More menu has *Preview Benchmark*. It repeats the bundled mini on the bed, one
copy or a grid of 16 or 60. It then measures parse time, the time to the first frame, memory,
and frame times while scrubbing a layer per frame and orbiting. Run it on a device: the
simulator draws with the Mac's GPU.

## About the bundled file

`Mini.gcode` is OrcaSlicer 2.5.3's output for a procedural test model made for SlicerKit,
sliced for a Creality Ender-3 Pro. Its settings block is trimmed to the keys a preview reads:
layer height, nozzle and filament diameter, filament color, bed shape, and the profile names.

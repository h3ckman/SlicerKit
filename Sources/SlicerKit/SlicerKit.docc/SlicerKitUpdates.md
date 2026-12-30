# SlicerKit updates

Learn about important changes to SlicerKit.

## Overview

Browse notable changes in SlicerKit and its companion products. The package follows Semantic
Versioning; while its version is 0.x, a breaking change bumps the minor version. Each engine
package notes its engine version and binary revision in its own release.

The [changelog](https://github.com/h3ckman/SlicerKit/blob/main/CHANGELOG.md) lists every change
in every release.

## SlicerKit 0.8.0

A second engine, PrusaSlicer, beside OrcaSlicer and through the same calls. It's a beta.

- Add the `SlicerKitPrusa` product to slice with PrusaSlicer 3.0.0-beta1 on iPhone, iPad and
  Macs with Apple silicon. See <doc:ChoosingAnEngine>.
- On iPhone and iPad, a slice stops with
  ``SlicingSession/Error/insufficientMemory(estimated:available:)`` before the app reaches its
  own memory limit, where the system would end the app.
- A line break in a model's name can't add a command to the G-code.

## SlicerKit 0.1.0

The first release: slice on device with OrcaSlicer, preview the result, and test engines
against one contract.

### Slicing

- Slice a plate with ``SlicingSession``: progress, stages, warnings, and results as an async
  sequence, or ``SlicingSession/slice(_:with:configuration:to:)`` for the common case in one
  call. See <doc:GettingStarted>.
- Get engines from engine packages, each a ``SlicingEngine`` built on ``NativeEngine``, and
  check their ``EngineAvailability`` and ``EngineCapability`` values. SlicerKitOrca brings
  OrcaSlicer. See <doc:ChoosingAnEngine>.
- Put model files or in-memory meshes on a ``Plate``, with transforms and copies printed as
  instances.
- Request the flattened configuration the engine slices with
  (``SlicingSession/Request/resolvedSettings``) and a parsed preview
  (``SlicingSession/Request/preview``).
- Embed preview images in the G-code with ``SlicingSession/Configuration/thumbnails``.

### Profiles and settings

- Load an engine's bundled profiles or a folder of profiles as a ``ProfileLibrary``, and offer
  the processes and filaments meant for a printer. See <doc:ChoosingProfiles>.
- Change the everyday settings with ``CommonSetting`` and ``SettingValue``, which mean the
  same in every engine, and reach any engine setting with ``SettingKey``. See
  <doc:CommonSettingsAndEngineSettings>.
- Build settings screens from an engine's ``SettingsSchema``: groups, kinds, limits, choices,
  modes, and the common setting each key maps to.
- Overrides are checked against the schema, and the engine's own validation errors and
  warnings arrive as errors and warning outputs.
- Move a configuration to another engine's library with
  ``SlicingSession/Configuration/carried(to:)``, which reports what changed and what was left
  behind.

### Running on device

- Estimate a plate's triangles, instances, and peak memory against the memory the app can
  still use with ``SlicingSession/estimate()``. See <doc:KeepingMemoryInCheck>.
- Critical memory pressure cancels a running slice with
  ``SlicingSession/Error/insufficientMemory(estimated:available:)`` instead of the system
  ending the app.
- Add ``SlicingSession/progress`` to a background task's progress. See
  <doc:SlicingInTheBackground>.
- Engine logs go to the unified log, and each request and stage is a signpost interval in the
  `SlicerKit` subsystem.
- Errors have localized descriptions and recovery suggestions, stages a localized name, and
  the package a privacy manifest.

### Results

- Each ``GCodeFile`` carries the engine's ``PrintEstimate``, embedded thumbnails, the engine
  and binary revision, the SlicerKit version, and a hash of the exact settings. It's
  `Transferable` on Apple platforms, with the `gcode` uniform type.

### G-code

- GCodeKit parses G-code from OrcaSlicer, PrusaSlicer, Bambu Studio, and Cura: line types
  mapped onto one set, line widths and heights, fan, tool, layer markers, arcs, inch units,
  and `G92` offsets. A 1.3-million-move plate parses in about 0.2 seconds on an M-series Mac
  and takes about 40 bytes per move.
- GCodeKitUI draws a parsed document in 3D with Metal, with layer and move sliders, a legend,
  coloring by line type, speed, fan, height, width, flow, or tool, and your own palette.
  See <doc:PreviewingGCode>.

### Testing engines

- SlicerKitConformance runs the contract every engine meets against an engine, and returns a
  report that CI keeps for the scoreboard.

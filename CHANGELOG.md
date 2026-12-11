# Changelog

SlicerKit follows [Semantic Versioning](https://semver.org); while it's 0.x, a breaking change
bumps the minor version. Each engine package notes its engine version and binary revision.

## Unreleased (0.1.0)

### Added
- **GCodeKitUI** (Apple platforms): `GCodePreview`, a Metal-drawn 3D preview of a
  `GCodeDocument`. Extrusions are drawn as beads at their real width and height. Coloring is by
  line type, speed, fan, layer height, line width, volumetric flow, or tool, through
  `GCodePreview.Options` and `GCodePreview.Coloring`. The built-in controls are a layer range
  slider, a move slider with a tool marker, a legend that hides line types, and a view menu.
  Gestures, pointer, and keyboard follow Forge's 3D canvas, and VoiceOver reads a summary of
  the visible layers.
  - Optional bindings for layers, move, options, and camera (`GCodePreview.Camera`).
  - `gcodePreviewPalette(_:)` and `gcodePreviewControls(_:)`.
  - `GCodeDocument.Feature.localizedName`.
  ([#13](https://github.com/h3ckman/SlicerKit/issues/13))
- **GCodeKit:**
  - `GCodeDocument.Feature`: line types from OrcaSlicer, Bambu Studio, PrusaSlicer, and Cura,
    mapped onto one set.
  - Moves gain `feature`, `width`, `height`, `fanSpeed`, `tool`, `line`, and `length`.
  - `GCodeDocument.moves`, `Layer.moveRange`, and `GCodeDocument.init(data:)`.
  - `Metadata.filamentDiameter`, `nozzleDiameter`, `bedShape`, and `filamentColors`.
  - Layers follow the slicer's layer markers (`;LAYER_CHANGE`, `; CHANGE_LAYER`, `;LAYER:`).
  - Arcs (`G2`/`G3`) are split into short moves, and inch units (`G20`) are read.
  - `G92` offsets are undone, so moves are where the nozzle really goes.
- The sample project *Slicing models on iPhone and iPad* (`Examples/SlicingModels`), with a
  preview benchmark screen.

- **Our own engine, N0** (`engines/native`, AGPL-3.0 or commercial, not a product yet): a Rust
  library, CLI and `sk_engine.h` library (`sk_native_engine`) slicing walls-only and spiral vase
  plates for Klipper and Marlin ([#7](https://github.com/h3ckman/SlicerKit/issues/7)).
- `ExternalEngineTests`: SlicerKit's Swift API slices with any engine library named in the
  environment (skipped otherwise), so an engine's CI can prove SlicerKit drives it.

### Changed (breaking)
- GCodeKit parses bytes and streams files in 1 MB chunks: a 1.3-million-move plate parses in
  about 0.2 s on an M-series Mac and takes about 40 bytes per move, where it used to take over
  120. `init(contentsOf:)` throws `CancellationError` when its task is cancelled.
- `GCodeDocument.Move` positions, extrusion, and feed rate are `Float` (`SIMD3<Float>`), not
  `Double`.
- `Layer.moves` is a `GCodeDocument.Moves` collection, indexed from zero like an array, rather
  than an `Array`.
- `GCodeDocument.layers` is read-only.

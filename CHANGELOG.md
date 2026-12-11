# Changelog

SlicerKit follows [Semantic Versioning](https://semver.org); while it's 0.x, a breaking change
bumps the minor version. Each engine package notes its engine version and binary revision.

## Unreleased (0.1.0)

### Added
- **SlicerKit, the rest of the 0.1 API** ([#19](https://github.com/h3ckman/SlicerKit/issues/19)):
  - `SlicingEngine.settingsSchema` and `SettingsSchema` (groups, keys, kinds, limits, choices,
    modes, and the common setting each key maps to), from the engine's own option registry.
  - `CommonSetting` and `SettingValue`: `Configuration.common` sets the everyday settings in
    SlicerKit's words, and each engine's schema maps them to its own keys and choices.
  - Overrides are checked against the schema: unknown keys throw `.unknownSetting`, bad values
    `.invalidSetting(_:reason:)` with the reason; the engine's own validation errors do the same
    and its warnings arrive as `.warning` outputs (code `setting:<key>`).
  - `Configuration.carried(to:)` and `CarryReport`: the matching printer
    (`ProfileLibrary.matchingPrinter(for:)`), the nearest process and filament, the common
    settings, and the overrides left behind.
  - `SlicingSession.estimate()` and `Estimate`: triangles, instances, expected peak memory, and
    the memory the app can still use (`os_proc_available_memory()` on iOS).
  - Requests `.resolvedSettings` (`ResolvedSettings`, with a SHA-256) and `.preview` (a parsed
    `GCodeDocument`).
  - `Plate.Model` takes in-memory meshes (`Plate.Mesh`), transforms (`Plate.Transform`), and
    copies; `Configuration.thumbnails`.
  - `GCodeFile.thumbnails`, `GCodeFile.settingsHash`, and `Transferable` (with `UTType.gcode`)
    on Apple platforms.
  - Critical memory pressure cancels a running slice with `.insufficientMemory`; engine logs go
    to the unified log and each request and stage is a signpost interval (subsystem
    `SlicerKit`); errors have localized descriptions and recovery suggestions, and stages a
    `localizedName` (`Localizable.xcstrings`); a privacy manifest.
  - Errors `.unsupportedSetting(_:)`; plates and configurations the engine can't handle (a
    model format, meshes, thumbnails) are refused when the session is created.
- **SlicerKitOrca:** the settings schema from Orca's option registry (every option with its
  type, unit, default, limits, choices, labels, and mode) with the common-setting mapping
  (supports as `enable_support` + `support_type`, temperatures for every bed plate and the
  first layer), `validate_config`, and `job_estimate` (capability `estimate`); the conformance
  kit runs in its tests. Needs engine binary revision 2.
- **ABI:** a settings schema's enum choices may say which common value they mean (`common`).
- **SKTestEngine** implements the whole ABI: a settings schema, built-in and folder profiles,
  resolution, validation, meshes, transforms, copies, and estimates.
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
  - `GCodeGuard` checks a G-code file before it's sent to a printer, from any slicer:
    `check(contentsOf:)` (streaming, cancellable), `check(data:)`, and `check(string:)` return a
    `Report` of `Issue`s, each with a `Rule` (stable identifiers such as `inside_bed` and
    `heats_before_extruding`), a `Severity` (a failure blocks sending), the line, layer,
    position, limit, and value. `GCodeGuard.Configuration` describes the machine and material;
    values left `nil` come from the file's metadata (`init(metadata:)`).
    ([#20](https://github.com/h3ckman/SlicerKit/issues/20))
  - `Metadata.printableHeight`, from `printable_height` or `max_print_height`.
  - A DocC catalog with the article *Checking G-code before printing*.
  - `GCodeDocument.Feature`: line types from OrcaSlicer, Bambu Studio, PrusaSlicer, and Cura,
    mapped onto one set.
  - Moves gain `feature`, `width`, `height`, `fanSpeed`, `tool`, `line`, and `length`.
  - `GCodeDocument.moves`, `Layer.moveRange`, and `GCodeDocument.init(data:)`.
  - `Metadata.filamentDiameter`, `nozzleDiameter`, `bedShape`, and `filamentColors`.
  - Layers follow the slicer's layer markers (`;LAYER_CHANGE`, `; CHANGE_LAYER`, `;LAYER:`).
  - Arcs (`G2`/`G3`) are split into short moves, and inch units (`G20`) are read.
  - `G92` offsets are undone, so moves are where the nozzle really goes.
- **Documentation:** DocC catalogs for SlicerKit (Getting Started, choosing an engine, profiles,
  common settings, previewing G-code, memory, background slicing, and an updates page),
  GCodeKit, and SlicerKitConformance (testing an engine), published with GCodeKitUI's to
  GitHub Pages by `docs.yml` ([#21](https://github.com/h3ckman/SlicerKit/issues/21)).
- The sample project *Slicing models on iPhone and iPad* (`Examples/SlicingModels`), with a
  preview benchmark screen.
- The sample slices ([#21](https://github.com/h3ckman/SlicerKit/issues/21)): import a model
  (or use the bundled one), check the engine's availability and descriptor, pick printer,
  process, and filament with infill and supports as common settings, see the estimate, slice
  with stage progress and Cancel, then the print time, filament, layers, warnings, and
  provenance, with Preview and Share. It links SlicerKit, SlicerKitOrca, and GCodeKitUI.
- **Our own engine, N0** (`engines/native`, AGPL-3.0 or commercial, not a product yet): a Rust
  library, CLI and `sk_engine.h` library (`sk_native_engine`) slicing walls-only and spiral vase
  plates for Klipper and Marlin ([#7](https://github.com/h3ckman/SlicerKit/issues/7)).
- `ExternalEngineTests`: SlicerKit's Swift API slices with any engine library named in the
  environment (skipped otherwise), so an engine's CI can prove SlicerKit drives it.
- **Viewport and ViewportUI** (MPL-2.0; SK-32, Forge D-52,
  [#36](https://github.com/h3ckman/SlicerKit/issues/36)): one camera and one set of gesture
  rules for every 3D view. `Viewport` (portable): `ViewportCamera` (Z-up turntable, home view
  fitted to the visible area, `project`, `ray`, `Codable`), `ViewportInput` (one finger orbits or
  drags what it started on, long press and Apple Pencil pick up, two fingers pan and pinch,
  two- and three-finger taps undo and redo, double tap resets, pointer, trackpad and keys), and
  the `ViewportRenderer`, `ViewportHitTesting` and `ViewportManipulating` protocols with
  `ViewportDragTarget`. `ViewportUI`: `ViewportView`, `ViewportProxy`,
  `viewportObscuredInsets(_:)`.

### Fixed
- GCodeKitUI on the Mac: trackpad scrolling pans with the fingers vertically too (it went the
  other way).
- GCodeKit: `G90` no longer turns off relative extrusion (`M83`); E is relative under `G91` or
  `M83`, as Klipper and Marlin read it.

### Changed (breaking)
- `Plate.Model.url` is optional (a model may be a mesh); its geometry is `source`.
- `GCodeFile` gains `settingsHash` and `thumbnails` in its initializer.
- `SettingKey` moved to `Settings.swift` and is `Codable`.
- GCodeKit parses bytes and streams files in 1 MB chunks: a 1.3-million-move plate parses in
  about 0.2 s on an M-series Mac and takes about 40 bytes per move, where it used to take over
  120. `init(contentsOf:)` throws `CancellationError` when its task is cancelled.
- `GCodeDocument.Move` positions, extrusion, and feed rate are `Float` (`SIMD3<Float>`), not
  `Double`.
- `Layer.moves` is a `GCodeDocument.Moves` collection, indexed from zero like an array, rather
  than an `Array`.
- `GCodeDocument.layers` is read-only.
- GCodeKitUI uses the shared viewport: `GCodePreview.Camera` is `ViewportCamera` and
  `GCodePreview.Bounds` is `ViewportBounds` (same properties; `orbit(by:)` and `pan(by:viewHeight:)`
  take screen points with y down, and the matrices are public). The preview's gestures,
  keys, and home view behave as before; on iPad a second finger now takes over a one-finger
  orbit as a pan and pinch.

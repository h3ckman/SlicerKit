# Previewing G-code

Read a G-code file, show it in 3D, and let people scrub through its layers and moves.

## Overview

A preview takes two steps: parse the file with GCodeKit, then hand the document to
``GCodePreview``. Parsing streams the file in chunks and can be cancelled; the preview prepares
its GPU buffers off the main actor and draws only when something changes.

### Read the file

```swift
let document = try await GCodeDocument(contentsOf: url)
```

GCodeKit understands the comments OrcaSlicer, PrusaSlicer, Bambu Studio, and Cura write: line
types (``GCodeKit/GCodeDocument/Feature``), line widths and heights, and layer markers. A full
plate of 1.3 million moves parses in about 0.2 seconds on an M-series Mac and takes about
40 bytes per move. Cancel the task to stop a long read, for example when the person leaves
the screen.

### Show it

```swift
GCodePreview(document: document)
```

The preview fills the space you give it, at every iPhone and iPad size. Its built-in controls
follow the desktop slicers:

- A **layer slider** on the trailing edge with two thumbs, for the range of visible layers.
  Each thumb shows its layer number and height.
- A **move slider** along the bottom that steps through the top layer, with a tool marker at
  the current move and its line type, speed, width, and G-code line number.
- A **legend** with the coloring menu. Tap a line type to hide it; turn travel moves on there.
- A **view button**: tap it to reset the view, or hold it for top, bottom, front, rear, left,
  and right.

People orbit with one finger (the model follows it: drag down to look from higher up), pan
with two, pinch to zoom, and double-tap to reset. With a pointer, drag orbits, secondary-button drag and trackpad scrolling pan, and the
wheel and trackpad pinch zoom; a double click resets. On a keyboard, the arrow keys move the
sliders (⌃ for five at a time), ⌥ arrows orbit, ⇧ arrows pan, ⌘+ and ⌘− zoom, and ⌘0 resets. These
are the same as Forge's plate canvas. The preview leaves ⌘1 and up to your app.

VoiceOver reads the visible layers, the top layer's height and line types, and the move; swipe
up or down on the preview to change the top layer.

### Drive it from your own controls

Pass bindings to keep the state in your model, to put your own controls around the preview, or
to keep two previews in step:

```swift
@State private var layers = 0...0
@State private var move: Int?
@State private var options = GCodePreview.Options(coloring: .speed)
@State private var camera: GCodePreview.Camera?

GCodePreview(document: document, layers: $layers, move: $move, options: $options, camera: $camera)
    .gcodePreviewControls(.hidden)
```

`layers` holds indices into `document.layers`; `move` is an index into `document.moves` within
the top layer, or `nil` for the whole layer. A `nil` camera frames the print from the default
angle. ``GCodePreview/Camera`` is the shared viewport camera (`ViewportCamera`, in the
printer's millimeters with Z up), so you can carry a viewpoint over from another 3D view built
on `Viewport`, or save it (it's `Codable`). Set the binding inside `withAnimation` to animate
the change.

### Match your app's colors

The standard palette keeps the color families slicers share, such as orange outer walls and
green support. Set your own, for example from design tokens:

```swift
var palette = GCodePreview.Palette.standard
palette.features[.outerWall] = Color("OuterWall")
palette.background = Color("CanvasBackground")

GCodePreview(document: document)
    .gcodePreviewPalette(palette)
```

### Keep memory in check

The preview copies each move to the GPU once, in 28 bytes, and never again while scrubbing,
recoloring, or orbiting. With the document's own 40 bytes per move, a 1.3-million-move plate
needs about 90 MB. The SlicingModels sample's benchmark screen measures parse time, memory,
and frame times on your devices.

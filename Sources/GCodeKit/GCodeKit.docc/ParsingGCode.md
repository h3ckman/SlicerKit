# Parsing G-code

Read a G-code file into layers and moves, or read only what the slicer wrote about it.

## Overview

A G-code file is a list of commands: moves of the print head, extrusion, temperatures, fan
speeds. Slicers add comments that say what each line is for and summarize the print.
``GCodeDocument`` reads both, so you can show the print time and filament, step through the
layers, or draw the toolpath.

### Parse a file

```swift
let document = try await GCodeDocument(contentsOf: url)
```

The parser streams the file in chunks of a megabyte and keeps its moves in compact columns,
about 40 bytes per move: a full plate of 1.3 million moves parses in about 0.2 seconds on an
M-series Mac. Cancel the task to stop a long read; the initializer then throws
`CancellationError`.

To parse G-code you already have in memory, use ``GCodeDocument/init(data:)`` or
``GCodeDocument/init(string:)``.

### Read the slicer's summary

``GCodeDocument/metadata`` holds what the slicer wrote in its comments, each value `nil` when
the file doesn't say:

```swift
let metadata = document.metadata
print(metadata.generator ?? "unknown slicer", metadata.dialect)
print(metadata.estimatedDuration as Any, metadata.filamentGrams as Any, metadata.layerHeight as Any)
if let thumbnail = metadata.largestThumbnail {
    show(thumbnail.data, thumbnail.format)
}
```

For a list of files, read only the metadata. ``GCodeDocument/metadata(contentsOf:headBytes:tailBytes:)``
reads the comments at the start and end of the file, where slicers write their header and
footer, which is much faster than parsing every move. It's synchronous so it can run inside a
file-coordination block, as iCloud folders need; call it off the main actor.

### Walk the layers and moves

``GCodeDocument/layers`` follows the slicer's layer markers, bottom first. Each
``GCodeDocument/Layer`` has its height above the bed, its thickness, and its moves.
``GCodeDocument/moves`` holds every move in file order, including the start and end G-code:

```swift
for layer in document.layers {
    let extruded = layer.moves.filter { $0.kind == .extrusion }
    let length = extruded.reduce(0) { $0 + $1.length }
    print("Layer at \(layer.z) mm: \(extruded.count) lines, \(length) mm")
}
```

Each ``GCodeDocument/Move`` is one straight segment in millimeters, in the printer's
coordinates: arcs are split into short moves, inch units are converted, and `G92` offsets are
undone, so a move is where the nozzle really goes. A move carries its kind (travel,
extrusion, or retraction), the filament it pushes, its feed rate, line width and height, fan
speed, tool, and the line of the file it came from.

### Group lines by what they print

Slicers name their line types differently: OrcaSlicer's *Outer wall* is PrusaSlicer's
*External perimeter* and Cura's `WALL-OUTER`. GCodeKit maps the names it knows onto one set,
``GCodeDocument/Feature``, so you can treat lines the same way whichever slicer wrote them:

```swift
let supportLength = document.moves
    .filter { $0.feature == .support || $0.feature == .supportInterface }
    .reduce(0) { $0 + $1.length }
```

A name GCodeKit doesn't know keeps the slicer's own text as its raw value.

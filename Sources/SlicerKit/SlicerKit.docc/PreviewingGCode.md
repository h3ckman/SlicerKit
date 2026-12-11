# Previewing G-code

Show people what a slice will print before they send it to the printer.

## Overview

A preview takes a parsed ``GCodeDocument``: its layers, every move with its line
type, width, and height, and what the slicer wrote about the print. You can get one from a
session as part of a slice, or parse any G-code file with GCodeKit. GCodeKitUI's
`GCodePreview` then draws it in 3D.

### Ask the session for a preview

Add a ``SlicingSession/Request/preview`` request after the G-code request. The session parses
the file it just wrote, on its own thread, and delivers the document as a result:

```swift
try session.process(requests: [.gcode(to: outputURL), .preview])
for try await output in session.outputs {
    switch output {
    case .requestComplete(_, .gcode(let file)):
        result = file
    case .requestComplete(_, .preview(let document)):
        preview = document
    case .processingComplete, .processingCancelled:
        break
    default:
        break
    }
}
```

On its own, a `.preview` request slices into the session's temporary folder, parses the
result, and removes the file, for a preview the person may discard. Cancelling the session
cancels the parse too.

### Parse any G-code file

SlicerKit brings GCodeKit with it (`import SlicerKit` is enough), and GCodeKit reads G-code
from OrcaSlicer, PrusaSlicer, Bambu Studio, and Cura, not only files SlicerKit wrote:

```swift
let document = try await GCodeDocument(contentsOf: file.url)
print(document.layers.count, document.metadata.estimatedDuration as Any)
```

Parsing streams the file in chunks and keeps about 40 bytes per move; cancel the task to stop
a long read. For a list of files, `GCodeDocument.metadata(contentsOf:headBytes:tailBytes:)`
reads only the comments at the start and end of each file, which is much faster. The
[GCodeKit documentation](https://h3ckman.github.io/SlicerKit/gcodekit/documentation/gcodekit)
has the details.

### Show it in 3D

Link the optional GCodeKitUI product and hand the document to `GCodePreview`:

```swift
import GCodeKitUI

GCodePreview(document: document)
```

The preview draws every extrusion as a bead at its real width and height with Metal, with a
layer slider, a move slider, and a legend of line types, and stays smooth on plates of more
than a million moves. The
[GCodeKitUI documentation](https://h3ckman.github.io/SlicerKit/gcodekitui/documentation/gcodekitui)
covers its controls, colors, and camera.

## See Also

- <doc:KeepingMemoryInCheck>

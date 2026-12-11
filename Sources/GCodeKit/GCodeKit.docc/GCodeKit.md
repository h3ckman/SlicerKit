# ``GCodeKit``

Read G-code from any slicer, and check it before it goes to a printer.

## Overview

GCodeKit parses the G-code that OrcaSlicer, Bambu Studio, PrusaSlicer, Cura, and SlicerKit's
engines write: the moves, grouped into layers and tagged with their line type, width, speed,
fan, and tool, and the metadata slicers record in comments, from print time and filament to
the bed's shape and embedded thumbnails. ``GCodeGuard`` checks a file before it's sent: inside
the bed, heated before extruding, sane temperatures, extrusion, and speeds, a complete start
and end, and no malformed numbers.

```swift
import GCodeKit

let document = try await GCodeDocument(contentsOf: url)
print(document.metadata.estimatedDuration, document.layers.count)

let report = try await GCodeGuard(configuration: .init(metadata: document.metadata)).check(contentsOf: url)
print(report.isPassing ? "Ready to print" : report.failures.map(\.message).joined(separator: "\n"))
```

GCodeKit uses only Foundation, so it builds wherever Swift does, Linux included, and it needs
neither SlicerKit nor an engine. GCodeKitUI adds a 3D preview on Apple platforms.

## Topics

### Parsing G-code

- <doc:ParsingGCode>
- ``GCodeDocument``
- ``GCodeDocument/Layer``
- ``GCodeDocument/Move``
- ``GCodeDocument/Moves``
- ``GCodeDocument/Feature``

### Metadata

- ``GCodeDocument/Metadata``
- ``GCodeDocument/Dialect``
- ``GCodeDocument/Thumbnail``
- ``GCodeDocument/metadata(contentsOf:headBytes:tailBytes:)``

### Checking G-code before printing

- <doc:CheckingGCodeBeforePrinting>
- ``GCodeGuard``
- ``GCodeGuard/Configuration``
- ``GCodeGuard/Report``
- ``GCodeGuard/Issue``
- ``GCodeGuard/Rule``
- ``GCodeGuard/Severity``

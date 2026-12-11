# ``GCodeKitUI``

Show G-code in 3D, the way desktop slicers do, on iPhone, iPad, and Mac.

## Overview

GCodeKitUI draws a ``GCodeKit/GCodeDocument`` with Metal: every extrusion as a bead at its
real width and height, colored by line type or by speed, fan, height, width, flow, or tool.
A layer slider shows a range of layers and a move slider steps through the top one; scrubbing
never rebuilds GPU buffers, so it stays smooth on full plates of more than a million moves.

```swift
import GCodeKit
import GCodeKitUI

struct PrintPreview: View {
    let url: URL
    @State private var document: GCodeDocument?

    var body: some View {
        if let document {
            GCodePreview(document: document)
        } else {
            ProgressView().task { document = try? await GCodeDocument(contentsOf: url) }
        }
    }
}
```

GCodeKitUI is optional: GCodeKit parses G-code on any platform without it, and the preview
works with G-code from any slicer, not only files SlicerKit made.

## Topics

### Essentials

- <doc:PreviewingGCode>
- ``GCodePreview``

### Appearance

- ``GCodePreview/Options``
- ``GCodePreview/Coloring``
- ``GCodePreview/Palette``
- ``SwiftUICore/View/gcodePreviewPalette(_:)``
- ``SwiftUICore/View/gcodePreviewControls(_:)``

### Camera

The preview's camera and gestures are the shared viewport's (`Viewport`), the same as in an
app's other 3D views, so a camera can pass between them.

- ``GCodePreview/Camera``
- ``GCodePreview/Bounds``

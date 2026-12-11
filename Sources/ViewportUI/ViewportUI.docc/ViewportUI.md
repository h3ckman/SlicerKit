# ``ViewportUI``

Put the shared 3D viewport on screen: its gestures over your drawing, and SwiftUI overlays that
follow the camera.

## Overview

``ViewportView`` wraps any drawing (a Metal view, a `RealityView`) with the viewport's gesture
layer and your overlays. It uses UIKit gesture recognizers and key commands on iPhone and iPad
and AppKit events on the Mac, because only they tell a finger from Apple Pencil, one mouse
button from another, a wheel from a trackpad, and two fingers from one; the rules themselves
are `Viewport`'s, the same on every platform.

```swift
import ViewportUI

struct PlateView: View {
    let renderer: PlateRenderer          // adopts ViewportRenderer
    @State private var camera: ViewportCamera?

    var body: some View {
        ViewportView(camera: $camera, renderer: renderer) { _ in
            PlateMetalView(renderer: renderer)
        } overlay: { viewport in
            if let point = viewport.project(renderer.nozzle) {
                Image(systemName: "arrowtriangle.down.fill").position(point)
            }
        }
        .viewportObscuredInsets(EdgeInsets(top: 0, leading: 0, bottom: sheetHeight, trailing: 0))
    }
}
```

`camera` is `nil` at the home view. Setting it inside `withAnimation` animates the move, so
`withAnimation { camera = nil }` resets the view, as a double tap or ⌘0 does.

## Topics

### Essentials

- ``ViewportView``
- ``ViewportProxy``
- ``SwiftUICore/View/viewportObscuredInsets(_:)``

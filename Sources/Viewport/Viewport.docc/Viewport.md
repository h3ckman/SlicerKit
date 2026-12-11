# ``Viewport``

One camera and one set of gesture rules for every 3D view of a print.

## Overview

A 3D view of a plate or a toolpath should move the same way everywhere: the same turntable
camera, the same home view, and the same answer to "what does this finger do?". Viewport holds
those rules apart from any drawing, so a Metal toolpath preview and a RealityKit model canvas
share them, and an app can hand the camera from one view to another.

- ``ViewportCamera`` is the camera: Z-up, in millimeters, never rolling, with a home view that
  fits a box into the part of the view that isn't covered, and conversions between screen points
  and the world. It's a `Codable` value, so you can save it with a project.
- ``ViewportInput`` is the gesture layer: it turns drags, pinches, taps, scrolls, and keys into
  camera moves or into drags of the content, by one set of rules (listed on its page).
- A renderer adopts ``ViewportRenderer`` to be told where to draw from, and the content adopts
  ``ViewportManipulating`` (through ``ViewportHitTesting``) to say what is under a point.
  ``ViewportDragTarget`` decides what a drag grabs from that answer, so every renderer follows
  the same precedence.

Viewport is portable (Foundation only) and its rules are tested on Linux. ViewportUI puts it on
screen with UIKit, AppKit, and SwiftUI; GCodeKitUI's `GCodePreview` is built on it.

```swift
var camera = ViewportCamera.home(fitting: plateBounds, in: viewSize)
camera.orbit(by: CGSize(width: 40, height: 0))   // a 40-point drag to the right
let point = camera.project(nozzle, in: viewSize)?.point
```

## Topics

### Camera

- ``ViewportCamera``
- ``ViewportBounds``
- ``ViewportRay``
- ``ViewportInsets``

### Gestures

- ``ViewportInput``

### Renderers and content

- ``ViewportRenderer``
- ``ViewportHitTesting``
- ``ViewportManipulating``
- ``ViewportHit``
- ``ViewportDragTarget``
- ``ViewportDragPrecision``

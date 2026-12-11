// SPDX-License-Identifier: MPL-2.0
import MetalKit
import SwiftUI

/// The Metal view inside `GCodePreview`. It only draws: the viewport's gesture layer over it
/// moves the camera and tells the renderer where to draw from.
struct PreviewCanvas {
    let renderer: PreviewRenderer
    let scene: GPUScene
    let frame: FrameState
    var onFrameTime: (@MainActor (Double) -> Void)?

    @MainActor
    func makeView() -> MTKView {
        let view = MTKView(frame: .zero, device: nil)
        renderer.configure(view)
        renderer.view = view
        update(view)
        return view
    }

    @MainActor
    func update(_ view: MTKView) {
        renderer.onFrameTime = onFrameTime
        var changed = false
        if renderer.scene !== scene {
            renderer.scene = scene
            changed = true
        }
        if renderer.frame != frame {
            renderer.frame = frame
            changed = true
        }
        if changed { view.requestDraw() }
    }
}

#if canImport(UIKit)
extension PreviewCanvas: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView { makeView() }
    func updateUIView(_ view: MTKView, context: Context) { update(view) }
}
#elseif canImport(AppKit)
extension PreviewCanvas: NSViewRepresentable {
    func makeNSView(context: Context) -> MTKView { makeView() }
    func updateNSView(_ view: MTKView, context: Context) { update(view) }
}
#endif

extension MTKView {
    /// Asks for one frame (the preview draws on demand, not continuously).
    func requestDraw() {
        #if canImport(UIKit)
        setNeedsDisplay()
        #else
        needsDisplay = true
        #endif
    }
}

// SPDX-License-Identifier: MPL-2.0
import MetalKit
import SwiftUI

/// What the canvas asks of the preview around it (keys that move the sliders).
struct CanvasActions {
    var stepLayer: (Int) -> Void = { _ in }
    var stepMove: (Int) -> Void = { _ in }
    var moveToEnd: (Bool) -> Void = { _ in }
}

/// What the canvas needs from a renderer: Metal (`PreviewRenderer`) or wgpu
/// (`WGPUPreviewRenderer`).
@MainActor
protocol CanvasRenderer: AnyObject {
    /// The camera to draw from; nil frames the print from the default angle.
    var camera: GCodePreview.Camera? { get set }
    var frame: FrameState { get set }
    /// Called after each frame (for benchmarks): its GPU time in seconds, or 0 when the
    /// renderer doesn't measure it.
    var onFrameTime: (@MainActor (Double) -> Void)? { get set }
    /// The print's bounds, once a scene is shown.
    var bounds: GCodePreview.Bounds? { get }
    /// Shows a scene; false when it's already the one shown.
    func show(_ scene: LoadedScene) -> Bool
    /// Takes over the view the canvas draws into.
    func configure(_ view: MTKView)
    /// Asks for one frame (the preview draws on demand, not continuously).
    func requestDraw()
}

extension CanvasRenderer {
    /// The camera that frames the print in a view of this aspect ratio.
    func homeCamera(aspectRatio: Float) -> GCodePreview.Camera {
        guard let bounds else { return GCodePreview.Camera(target: .zero, distance: 100) }
        return .fitting(bounds, aspectRatio: aspectRatio)
    }
}

/// The camera logic of the canvas, the same on every platform: gestures and keys arrive
/// here as distances in points and become camera changes (Forge's 3D-canvas conventions).
@MainActor
final class CanvasController {
    let renderer: any CanvasRenderer
    weak var view: MTKView?
    /// Writes the camera back to the preview's state (nil: framed on the print).
    var setCamera: (GCodePreview.Camera?) -> Void = { _ in }
    var actions = CanvasActions()
    var reduceMotion = false

    private var gestureStart: GCodePreview.Camera?
    private var handledRequest: UUID?
    private var animation: Task<Void, Never>?

    init(renderer: any CanvasRenderer) {
        self.renderer = renderer
    }

    var viewSize: CGSize { view?.bounds.size ?? CGSize(width: 1, height: 1) }
    private var aspectRatio: Float { Float(viewSize.width / max(viewSize.height, 1)) }

    /// The camera on screen now.
    var camera: GCodePreview.Camera { renderer.camera ?? renderer.homeCamera(aspectRatio: aspectRatio) }

    private var distanceLimits: ClosedRange<Float> {
        GCodePreview.Camera.distanceLimits(home: renderer.homeCamera(aspectRatio: aspectRatio).distance)
    }

    /// Takes the camera from the preview's state (when it isn't the one the canvas just set).
    func show(_ camera: GCodePreview.Camera?) {
        guard animation == nil, camera != renderer.camera else { return }
        renderer.camera = camera
        renderer.requestDraw()
    }

    private func commit(_ camera: GCodePreview.Camera?) {
        renderer.camera = camera
        renderer.requestDraw()
        setCamera(camera)
    }

    // MARK: Continuous gestures; translations in points, y up

    func beginGesture() {
        cancelAnimation()
        gestureStart = camera
    }

    func endGesture() { gestureStart = nil }

    func orbit(totalTranslation: SIMD2<Float>) {
        var camera = gestureStart ?? self.camera
        camera.orbit(by: totalTranslation)
        commit(camera)
    }

    func pan(totalTranslation: SIMD2<Float>) {
        var camera = gestureStart ?? self.camera
        camera.pan(by: totalTranslation, viewHeight: Float(viewSize.height))
        commit(camera)
    }

    /// Pinch: `scale` since the gesture began.
    func zoom(totalScale: Float) {
        var camera = gestureStart ?? self.camera
        camera.zoom(by: totalScale, limits: distanceLimits)
        commit(camera)
    }

    /// Pinch with two fingers that also move: zoom and pan together.
    func pinchAndPan(totalScale: Float, totalTranslation: SIMD2<Float>) {
        var camera = gestureStart ?? self.camera
        camera.zoom(by: totalScale, limits: distanceLimits)
        camera.pan(by: totalTranslation, viewHeight: Float(viewSize.height))
        commit(camera)
    }

    // MARK: Steps (keys, wheel, trackpad scroll)

    func orbitStep(_ direction: SIMD2<Float>) {
        cancelAnimation()
        var camera = self.camera
        camera.orbit(by: direction * (GCodePreview.Camera.orbitStep / GCodePreview.Camera.orbitRate))
        commit(camera)
    }

    /// Pans by a fraction of the distance (5% per key press).
    func panStep(_ direction: SIMD2<Float>) {
        cancelAnimation()
        var camera = self.camera
        let worldPerPoint = 2 * camera.distance * tan(camera.verticalFieldOfView / 2) / max(Float(viewSize.height), 1)
        camera.pan(by: direction * (camera.distance * 0.05 / worldPerPoint), viewHeight: Float(viewSize.height))
        commit(camera)
    }

    func panBy(points: SIMD2<Float>) {
        cancelAnimation()
        var camera = self.camera
        camera.pan(by: points, viewHeight: Float(viewSize.height))
        commit(camera)
    }

    /// Zooms by whole steps (positive: closer), 1.15× each.
    func zoomStep(_ steps: Float) {
        cancelAnimation()
        var camera = self.camera
        camera.zoom(by: pow(GCodePreview.Camera.zoomStep, steps), limits: distanceLimits)
        commit(camera)
    }

    // MARK: Reset and standard views

    /// Runs a request from the view menu once.
    func handle(_ request: CameraRequest?) {
        guard let request, request.id != handledRequest else { return }
        handledRequest = request.id
        face(request.view)
    }

    func reset() {
        animate(to: nil)
    }

    func face(_ view: GCodePreview.Camera.View) {
        if view == .iso { reset(); return }
        let home = renderer.homeCamera(aspectRatio: aspectRatio)
        animate(to: home.facing(view))
    }

    private func animate(to target: GCodePreview.Camera?) {
        cancelAnimation()
        let from = camera
        let to = target ?? renderer.homeCamera(aspectRatio: aspectRatio)
        guard !reduceMotion, from != to else {
            commit(target)
            return
        }
        animation = Task { [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            let duration = Duration.seconds(0.3)
            while !Task.isCancelled {
                let elapsed = clock.now - start
                let t = Float(min(elapsed / duration, 1))
                guard let self else { return }
                self.renderer.camera = from.interpolated(to: to, t: t)
                self.renderer.requestDraw()
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
            guard let self, !Task.isCancelled else { return }
            self.animation = nil
            self.commit(target)
        }
    }

    private func cancelAnimation() {
        animation?.cancel()
        animation = nil
    }
}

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

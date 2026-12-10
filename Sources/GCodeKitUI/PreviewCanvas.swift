// SPDX-License-Identifier: MPL-2.0
import MetalKit
import SwiftUI

/// The Metal view inside `GCodePreview`, with the gestures, pointer, and keys of Forge's
/// 3D-canvas table.
struct PreviewCanvas {
    let scene: GPUScene
    let frame: FrameState
    let camera: GCodePreview.Camera?
    let setCamera: (GCodePreview.Camera?) -> Void
    let actions: CanvasActions
    let reduceMotion: Bool
    let request: CameraRequest?
    var onFrameTime: (@MainActor (Double) -> Void)?

    @MainActor
    func makeController() -> CanvasController {
        CanvasController(renderer: PreviewRenderer(gpu: PreviewGPU.shared!))
    }

    @MainActor
    func update(_ view: CanvasView, controller: CanvasController) {
        controller.setCamera = setCamera
        controller.actions = actions
        controller.reduceMotion = reduceMotion
        let renderer = controller.renderer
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
        controller.show(camera)
        controller.handle(request)
        if changed { view.requestDraw() }
    }
}

#if canImport(UIKit)
import UIKit

extension PreviewCanvas: UIViewRepresentable {
    func makeCoordinator() -> CanvasController { makeController() }

    func makeUIView(context: Context) -> CanvasView {
        let view = CanvasView(frame: .zero, device: nil)
        context.coordinator.renderer.configure(view)
        context.coordinator.view = view
        view.controller = context.coordinator
        view.installGestures()
        update(view, controller: context.coordinator)
        return view
    }

    func updateUIView(_ view: CanvasView, context: Context) {
        update(view, controller: context.coordinator)
    }
}

final class CanvasView: MTKView, UIGestureRecognizerDelegate {
    weak var controller: CanvasController?
    private weak var twoFingerPan: UIPanGestureRecognizer?
    private weak var pinchRecognizer: UIPinchGestureRecognizer?
    private var twoFingerScale: CGFloat = 1
    private var twoFingerTranslation = CGPoint.zero
    private var twoFingerActive = false

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    func installGestures() {
        // One finger, a pencil, or the primary button: orbit. Secondary or middle button: pan.
        let orbit = UIPanGestureRecognizer(target: self, action: #selector(orbit(_:)))
        orbit.maximumNumberOfTouches = 1
        orbit.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer, .pencil].map { NSNumber(value: $0.rawValue) }
        addGestureRecognizer(orbit)

        // Two fingers: pan, together with pinch.
        let twoFingers = UIPanGestureRecognizer(target: self, action: #selector(twoFingers(_:)))
        twoFingers.minimumNumberOfTouches = 2
        twoFingers.maximumNumberOfTouches = 2
        twoFingers.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        twoFingers.delegate = self
        addGestureRecognizer(twoFingers)
        twoFingerPan = twoFingers

        // Trackpad two-finger scroll: pan. Mouse wheel: zoom.
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        scroll.allowedScrollTypesMask = .continuous
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(wheel(_:)))
        wheel.allowedScrollTypesMask = .discrete
        wheel.allowedTouchTypes = []
        addGestureRecognizer(wheel)

        // Pinch (fingers or trackpad): zoom.
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(twoFingers(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        pinchRecognizer = pinch

        // Reset: double tap with two fingers, or double click.
        let twoFingerDoubleTap = UITapGestureRecognizer(target: self, action: #selector(reset))
        twoFingerDoubleTap.numberOfTouchesRequired = 2
        twoFingerDoubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(twoFingerDoubleTap)
        let doubleClick = UITapGestureRecognizer(target: self, action: #selector(reset))
        doubleClick.numberOfTapsRequired = 2
        doubleClick.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        addGestureRecognizer(doubleClick)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (gestureRecognizer is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
            || (gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }

    private func upward(_ point: CGPoint) -> SIMD2<Float> { SIMD2(Float(point.x), Float(-point.y)) }

    private func track(_ recognizer: UIGestureRecognizer, _ change: () -> Void) {
        switch recognizer.state {
        case .began:
            becomeFirstResponder()
            controller?.beginGesture()
            change()
        case .changed: change()
        default: controller?.endGesture()
        }
    }

    @objc private func orbit(_ recognizer: UIPanGestureRecognizer) {
        let pans = !recognizer.buttonMask.isDisjoint(with: [.secondary, .button(3)])
        track(recognizer) {
            if pans {
                controller?.pan(totalTranslation: upward(recognizer.translation(in: self)))
            } else {
                controller?.orbit(totalTranslation: upward(recognizer.translation(in: self)))
            }
        }
    }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        track(recognizer) { controller?.pan(totalTranslation: upward(recognizer.translation(in: self))) }
    }

    @objc private func scroll(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        controller?.panBy(points: upward(recognizer.translation(in: self)))
        recognizer.setTranslation(.zero, in: self)
    }

    @objc private func wheel(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        let notches = Float(recognizer.translation(in: self).y) / 10
        controller?.zoomStep(notches)
        recognizer.setTranslation(.zero, in: self)
    }

    /// Pinch and two-finger pan run together and move the camera as one gesture.
    @objc private func twoFingers(_ recognizer: UIGestureRecognizer) {
        let running: (UIGestureRecognizer?) -> Bool = { $0.map { [.began, .changed].contains($0.state) } ?? false }
        if let pinch = recognizer as? UIPinchGestureRecognizer, running(pinch) { twoFingerScale = pinch.scale }
        if let pan = recognizer as? UIPanGestureRecognizer, running(pan) { twoFingerTranslation = pan.translation(in: self) }
        if running(twoFingerPan) || running(pinchRecognizer) {
            if !twoFingerActive {
                twoFingerActive = true
                twoFingerScale = (pinchRecognizer.map(running) ?? false) ? pinchRecognizer!.scale : 1
                twoFingerTranslation = .zero
                becomeFirstResponder()
                controller?.beginGesture()
            }
            controller?.pinchAndPan(totalScale: Float(twoFingerScale), totalTranslation: upward(twoFingerTranslation))
        } else if twoFingerActive {
            twoFingerActive = false
            controller?.endGesture()
        }
    }

    @objc private func reset() { controller?.reset() }

    // MARK: Keys

    override var keyCommands: [UIKeyCommand]? {
        var commands: [UIKeyCommand] = []
        func add(_ input: String, _ modifiers: UIKeyModifierFlags, _ action: Selector, _ title: String? = nil) {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
            if let title { command.discoverabilityTitle = title }
            command.wantsPriorityOverSystemBehavior = true
            commands.append(command)
        }
        let arrows = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow,
                      UIKeyCommand.inputRightArrow]
        for arrow in arrows {
            add(arrow, [], #selector(arrowKey(_:)))
            add(arrow, .control, #selector(arrowKey(_:)))
            add(arrow, .alternate, #selector(arrowKey(_:)))
            add(arrow, .shift, #selector(arrowKey(_:)))
        }
        add(UIKeyCommand.inputHome, [], #selector(homeEndKey(_:)))
        add(UIKeyCommand.inputEnd, [], #selector(homeEndKey(_:)))
        add("=", .command, #selector(zoomIn), String(localized: "Zoom In", bundle: .module, comment: "Key command"))
        add("+", .command, #selector(zoomIn))
        add("-", .command, #selector(zoomOut), String(localized: "Zoom Out", bundle: .module, comment: "Key command"))
        for view in GCodePreview.Camera.View.allCases {
            add("\(view.rawValue)", .command, #selector(viewKey(_:)), view.localizedName)
        }
        return commands
    }

    @objc private func arrowKey(_ command: UIKeyCommand) {
        let direction: SIMD2<Float> = switch command.input {
        case UIKeyCommand.inputUpArrow: SIMD2(0, 1)
        case UIKeyCommand.inputDownArrow: SIMD2(0, -1)
        case UIKeyCommand.inputLeftArrow: SIMD2(-1, 0)
        default: SIMD2(1, 0)
        }
        if command.modifierFlags.contains(.alternate) {
            controller?.orbitStep(direction)
        } else if command.modifierFlags.contains(.shift) {
            controller?.panStep(direction)
        } else {
            let step = command.modifierFlags.contains(.control) ? 5 : 1
            if direction.y != 0 {
                controller?.actions.stepLayer(Int(direction.y) * step)
            } else {
                controller?.actions.stepMove(Int(direction.x) * step)
            }
        }
    }

    @objc private func homeEndKey(_ command: UIKeyCommand) {
        controller?.actions.moveToEnd(command.input == UIKeyCommand.inputEnd)
    }

    @objc private func zoomIn() { controller?.zoomStep(1) }
    @objc private func zoomOut() { controller?.zoomStep(-1) }

    @objc private func viewKey(_ command: UIKeyCommand) {
        guard let number = command.input.flatMap(Int.init), let view = GCodePreview.Camera.View(rawValue: number) else { return }
        controller?.face(view)
    }
}

#elseif canImport(AppKit)
import AppKit

extension PreviewCanvas: NSViewRepresentable {
    func makeCoordinator() -> CanvasController { makeController() }

    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView(frame: .zero, device: nil)
        context.coordinator.renderer.configure(view)
        context.coordinator.view = view
        view.controller = context.coordinator
        update(view, controller: context.coordinator)
        return view
    }

    func updateNSView(_ view: CanvasView, context: Context) {
        update(view, controller: context.coordinator)
    }
}

final class CanvasView: MTKView {
    weak var controller: CanvasController?
    private var dragOrigin = CGPoint.zero
    private var magnification: CGFloat = 1

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    private func translation(_ event: NSEvent) -> SIMD2<Float> {
        let point = convert(event.locationInWindow, from: nil)
        return SIMD2(Float(point.x - dragOrigin.x), Float(point.y - dragOrigin.y))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { controller?.reset(); return }
        dragOrigin = convert(event.locationInWindow, from: nil)
        controller?.beginGesture()
    }

    override func mouseDragged(with event: NSEvent) { controller?.orbit(totalTranslation: translation(event)) }
    override func mouseUp(with event: NSEvent) { controller?.endGesture() }

    override func rightMouseDown(with event: NSEvent) {
        dragOrigin = convert(event.locationInWindow, from: nil)
        controller?.beginGesture()
    }

    override func rightMouseDragged(with event: NSEvent) { controller?.pan(totalTranslation: translation(event)) }
    override func rightMouseUp(with event: NSEvent) { controller?.endGesture() }
    override func otherMouseDown(with event: NSEvent) { rightMouseDown(with: event) }
    override func otherMouseDragged(with event: NSEvent) { rightMouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { rightMouseUp(with: event) }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            controller?.panBy(points: SIMD2(Float(event.scrollingDeltaX), Float(event.scrollingDeltaY)))
        } else {
            controller?.zoomStep(Float(event.scrollingDeltaY))
        }
    }

    override func magnify(with event: NSEvent) {
        switch event.phase {
        case .began:
            magnification = 1
            controller?.beginGesture()
        case .changed:
            magnification *= 1 + event.magnification
            controller?.zoom(totalScale: Float(magnification))
        default:
            controller?.endGesture()
        }
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers ?? ""
        if flags.contains(.command) {
            switch key {
            case "=", "+": controller?.zoomStep(1)
            case "-": controller?.zoomStep(-1)
            default:
                if let number = Int(key), let view = GCodePreview.Camera.View(rawValue: number) {
                    controller?.face(view)
                } else {
                    super.keyDown(with: event)
                }
            }
            return
        }
        let direction: SIMD2<Float>
        switch event.specialKey {
        case .upArrow?: direction = SIMD2(0, 1)
        case .downArrow?: direction = SIMD2(0, -1)
        case .leftArrow?: direction = SIMD2(-1, 0)
        case .rightArrow?: direction = SIMD2(1, 0)
        case .home?: controller?.actions.moveToEnd(false); return
        case .end?: controller?.actions.moveToEnd(true); return
        default: super.keyDown(with: event); return
        }
        if flags.contains(.option) {
            controller?.orbitStep(direction)
        } else if flags.contains(.shift) {
            controller?.panStep(direction)
        } else {
            let step = flags.contains(.control) ? 5 : 1
            if direction.y != 0 {
                controller?.actions.stepLayer(Int(direction.y) * step)
            } else {
                controller?.actions.stepMove(Int(direction.x) * step)
            }
        }
    }
}
#endif

extension GCodePreview.Camera.View {
    /// The view's name for menus.
    public var localizedName: String {
        switch self {
        case .iso: String(localized: "Default View", bundle: .module, comment: "Camera view")
        case .top: String(localized: "Top", bundle: .module, comment: "Camera view")
        case .bottom: String(localized: "Bottom", bundle: .module, comment: "Camera view")
        case .front: String(localized: "Front", bundle: .module, comment: "Camera view")
        case .rear: String(localized: "Rear", bundle: .module, comment: "Camera view")
        case .left: String(localized: "Left", bundle: .module, comment: "Camera view")
        case .right: String(localized: "Right", bundle: .module, comment: "Camera view")
        }
    }
}

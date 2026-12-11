// SPDX-License-Identifier: MPL-2.0
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
import SwiftUI

/// The gesture layer over a viewport's drawing.
struct ViewportInputLayer: NSViewRepresentable {
    let model: ViewportModel
    let camera: Binding<ViewportCamera?>
    let renderer: any ViewportRenderer
    let attachContent: @MainActor (ViewportInput) -> Void
    let contentID: ObjectIdentifier?
    let onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)?
    let reduceMotion: Bool
    let obscured: EdgeInsets

    func makeNSView(context: Context) -> ViewportInputView {
        let view = ViewportInputView(model: model)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ViewportInputView, context: Context) {
        view.onKeyPress = onKeyPress
        ViewportInputLayerState(model: model, camera: camera, renderer: renderer, attachContent: attachContent,
                                contentID: contentID, reduceMotion: reduceMotion, obscured: obscured)
            .apply(animated: context.transaction.animation != nil && !context.transaction.disablesAnimations)
    }
}

/// Mouse, trackpad, and keyboard events, in flipped coordinates (origin top-left) like UIKit's.
final class ViewportInputView: NSView {
    let model: ViewportModel
    var onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)?
    private var input: ViewportInput { model.input }
    private var dragStart = CGPoint.zero
    private var dragging: ViewportInput.DragSource?
    private var magnification: CGFloat = 1

    init(model: ViewportModel) {
        self.model = model
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        model.size = bounds.size
        input.viewSize = bounds.size
    }

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    // MARK: Buttons

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragStart = location(event)
        dragging = nil
        if event.clickCount == 2 { input.doubleTap(at: dragStart) }
    }

    override func mouseDragged(with event: NSEvent) { drag(.primaryButton, event) }

    override func mouseUp(with event: NSEvent) {
        if dragging != nil {
            input.dragEnded(.primaryButton)
            dragging = nil
        } else if event.clickCount == 1 {
            input.tap(at: location(event))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragStart = location(event)
        dragging = nil
    }

    override func rightMouseDragged(with event: NSEvent) { drag(.secondaryButton, event) }

    override func rightMouseUp(with event: NSEvent) {
        if dragging != nil { input.dragEnded(.secondaryButton) }
        dragging = nil
    }

    override func otherMouseDown(with event: NSEvent) { rightMouseDown(with: event) }
    override func otherMouseDragged(with event: NSEvent) { rightMouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { rightMouseUp(with: event) }

    private func drag(_ source: ViewportInput.DragSource, _ event: NSEvent) {
        let point = location(event)
        if dragging == nil {
            dragging = source
            input.dragBegan(source, at: dragStart, location: dragStart)
        }
        input.dragChanged(source, to: point, snapping: !event.modifierFlags.contains(.shift))
    }

    // MARK: Trackpad and wheel

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            input.scroll(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        } else {
            input.zoom(steps: Float(event.scrollingDeltaY))
        }
    }

    override func magnify(with event: NSEvent) {
        switch event.phase {
        case .began:
            magnification = 1
            input.pinchBegan()
        case .changed:
            magnification *= 1 + event.magnification
            input.pinchChanged(scale: magnification, translation: .zero)
        default:
            input.pinchEnded()
        }
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: ViewportInput.KeyPress.Modifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let key: ViewportInput.KeyPress.Key
        switch event.specialKey {
        case .upArrow?: key = .upArrow
        case .downArrow?: key = .downArrow
        case .leftArrow?: key = .leftArrow
        case .rightArrow?: key = .rightArrow
        case .home?: key = .home
        case .end?: key = .end
        default: key = .character(event.charactersIgnoringModifiers ?? "")
        }
        let press = ViewportInput.KeyPress(key, modifiers: modifiers)
        if input.keyPressed(press) || onKeyPress?(press) == true { return }
        super.keyDown(with: event)
    }
}
#endif

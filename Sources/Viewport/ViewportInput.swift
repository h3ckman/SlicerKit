// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The gesture layer of a 3D view: turns touches, Pencil, pointer, trackpad, and keys into
/// camera moves or into drags of the content, by one set of rules for every view.
///
/// ViewportUI's input views call this class; it has no UIKit or AppKit in it, so the rules
/// are the same on every platform and are tested on their own. Points are the view's, with
/// the origin at the top-left corner and y growing downward.
///
/// The rules:
/// - **One finger** (or the primary button): a drag that starts on a handle drives it, on the
///   selected object moves it, anywhere else orbits. What it grabs is decided from where the
///   finger came down, not where the drag was recognized.
/// - **Long press:** picks up any object (on empty space it does nothing).
/// - **Apple Pencil:** grabs any object or handle, with fine precision, and runs alongside a
///   finger, so fingers can orbit while the Pencil works.
/// - **Two fingers:** pan and pinch zoom together. They take over from a one-finger orbit but
///   never interrupt a finger dragging content. Two- and three-finger taps undo and redo.
/// - **Double tap** on empty space (anywhere, in a view without content to grab) resets the
///   view, animated over 0.3 s unless Reduce Motion is on.
/// - **Pointer:** secondary or middle drag pans; the wheel zooms 1.15× a notch; trackpad
///   scrolling pans; ⇧ held while dragging turns snapping off.
/// - **Keys:** ⌥ arrows orbit 15°, ⇧ arrows pan 5 % of the distance, ⌘+ and ⌘− zoom, ⌘0
///   resets. Other keys are left to the app.
///
/// The camera is `nil` while it's at the home view: then it refits whenever the view, the
/// covered edges, or the renderer's bounds change, until a gesture moves it.
@MainActor
public final class ViewportInput {
    /// Where a drag comes from.
    public enum DragSource: Hashable, Sendable {
        /// One finger.
        case touch
        /// Apple Pencil.
        case pencil
        /// The primary mouse button, or a trackpad click.
        case primaryButton
        /// The secondary or middle mouse button.
        case secondaryButton
        /// One finger after a long press (0.35 s).
        case longPress
    }

    /// A key, with the modifiers held.
    public struct KeyPress: Hashable, Sendable {
        public enum Key: Hashable, Sendable {
            case upArrow, downArrow, leftArrow, rightArrow, home, end, escape, delete
            case character(String)
        }

        public struct Modifiers: OptionSet, Hashable, Sendable {
            public let rawValue: Int
            public init(rawValue: Int) { self.rawValue = rawValue }
            public static let shift = Modifiers(rawValue: 1 << 0)
            public static let control = Modifiers(rawValue: 1 << 1)
            public static let option = Modifiers(rawValue: 1 << 2)
            public static let command = Modifiers(rawValue: 1 << 3)
        }

        public var key: Key
        public var modifiers: Modifiers
        public init(_ key: Key, modifiers: Modifiers = []) {
            self.key = key
            self.modifiers = modifiers
        }
    }

    public init() {
        home = Self.emptyHome
        displayedCamera = home
    }

    // MARK: Configuration

    /// Draws each camera the input shows, and says what the home view frames.
    public weak var renderer: (any ViewportRenderer)? {
        didSet { refresh() }
    }

    /// The view's size in points.
    public var viewSize = CGSize(width: 1, height: 1) {
        didSet { if viewSize != oldValue { refresh() } }
    }

    /// Points covered by other interface at each edge; the home view fits the rest.
    public var obscured = ViewportInsets.zero {
        didSet { if obscured != oldValue { refresh() } }
    }

    /// Jumps instead of animating resets and turns (the system's Reduce Motion setting).
    public var reduceMotion = false

    /// Called when a gesture or key sets the camera (`nil`: back at the home view). Write it to
    /// your state here; changes you make with ``setCamera(_:animated:)`` don't call it.
    public var onChange: (@MainActor (ViewportCamera?) -> Void)?

    /// Called with every camera shown, animation frames and home refits included (overlays
    /// that follow the camera use it).
    public var onDisplay: (@MainActor (ViewportCamera) -> Void)?

    /// The content whose objects and handles drags can grab; nil when everything orbits.
    public func setContent<Content: ViewportManipulating>(_ content: Content?) {
        guard let content else { self.content = nil; return }
        self.content = ErasedContent(content)
    }

    // MARK: State

    /// The camera, or `nil` at the home view.
    public private(set) var camera: ViewportCamera?

    /// The camera on screen now, animation frames included.
    public private(set) var displayedCamera: ViewportCamera

    /// The home view for the current renderer bounds, view size, and covered edges.
    public private(set) var home: ViewportCamera

    /// Whether a reset or a turn to a standard view is animating.
    public var isAnimating: Bool { animation != nil }

    /// The distances zooming may reach.
    public var distanceLimits: ClosedRange<Float> { ViewportCamera.distanceLimits(home: home.distance) }

    private var content: ErasedContent?
    private var drags: [DragSource: Drag] = [:]
    private var pinch: Pinch?
    private var animation: Task<Void, Never>?

    private enum Drag {
        case content
        case orbit(anchor: CGPoint, from: ViewportCamera)
        case pan(anchor: CGPoint, from: ViewportCamera)
        case ignored
    }

    private enum Pinch {
        case camera(from: ViewportCamera)
        case ignored
    }

    private static let emptyHome = ViewportCamera(target: .zero, distance: 100)

    // MARK: Setting the camera

    /// Shows `camera` (`nil`: the home view), animated or not. Ignored while a reset animates.
    public func setCamera(_ camera: ViewportCamera?, animated: Bool = false) {
        guard animation == nil, camera != self.camera else { return }
        if animated && !reduceMotion {
            animate(to: camera, notify: false)
        } else {
            self.camera = camera
            display(camera ?? home)
        }
    }

    /// Back to the home view.
    public func reset(animated: Bool = true) {
        cancelGestures()
        if animated { animate(to: nil, notify: true) } else { commit(nil) }
    }

    /// Turns to one of the standard views, keeping the home view's target and distance.
    public func face(_ view: ViewportCamera.View, animated: Bool = true) {
        if view == .iso { reset(animated: animated); return }
        cancelGestures()
        let target = home.facing(view)
        if animated { animate(to: target, notify: true) } else { commit(target) }
    }

    /// Recomputes the home view (after the renderer's bounds change, say) and shows it if the
    /// camera is at home.
    public func refresh() {
        let bounds = renderer?.bounds
        let fresh = bounds.map { ViewportCamera.home(fitting: $0, focus: renderer?.homeFocus, in: viewSize, obscured: obscured) }
            ?? Self.emptyHome
        guard fresh != home else { return }
        home = fresh
        if camera == nil, animation == nil { display(home) }
    }

    // MARK: One-pointer drags

    /// A drag was recognized. `start` is where the finger, Pencil, or pointer came down, which
    /// decides what the drag grabs; `location` is where it is now.
    ///
    /// - Returns: Whether the drag does anything (a long press on empty space doesn't).
    @discardableResult
    public func dragBegan(_ source: DragSource, at start: CGPoint, location: CGPoint) -> Bool {
        drags[source] = nil
        let drag = beginDrag(source, at: start, location: location)
        drags[source] = drag
        if case .ignored = drag { return false }
        return true
    }

    private func beginDrag(_ source: DragSource, at start: CGPoint, location: CGPoint) -> Drag {
        if source == .secondaryButton {
            return cameraGestureActive ? .ignored : startCamera(.pan(anchor: location, from: displayedCamera))
        }
        let picksUp = source == .pencil || source == .longPress
        if !contentDragActive, let content, let grab = content.grab(start, picksUp, displayedCamera, viewSize) {
            cancelAnimation()
            grab(start, source == .pencil ? .fine : .standard)
            if location != start { content.continueDrag(location, true) }
            return .content
        }
        if source == .longPress || cameraGestureActive { return .ignored }
        return startCamera(.orbit(anchor: location, from: displayedCamera))
    }

    private func startCamera(_ drag: Drag) -> Drag {
        cancelAnimation()
        return drag
    }

    /// The drag moved; `snapping` is false while ⇧ is held.
    public func dragChanged(_ source: DragSource, to location: CGPoint, snapping: Bool = true) {
        switch drags[source] {
        case .content?:
            content?.continueDrag(location, snapping)
        case .orbit(let anchor, let from)?:
            var camera = from
            camera.orbit(by: CGSize(width: location.x - anchor.x, height: location.y - anchor.y))
            commit(camera)
        case .pan(let anchor, let from)?:
            var camera = from
            camera.pan(by: CGSize(width: location.x - anchor.x, height: location.y - anchor.y), viewHeight: viewSize.height)
            commit(camera)
        case .ignored?, nil:
            break
        }
    }

    /// The drag ended, or was cancelled (content goes back where it was).
    public func dragEnded(_ source: DragSource, cancelled: Bool = false) {
        if case .content? = drags[source] {
            if cancelled { content?.cancelDrag() } else { content?.endDrag() }
        }
        drags[source] = nil
    }

    // MARK: Two fingers and trackpads

    /// Two fingers came down and moved or pinched (or a trackpad pinch began).
    ///
    /// - Returns: Whether the gesture moves the camera; it doesn't while a finger drags content.
    @discardableResult
    public func pinchBegan() -> Bool {
        let fingerOnContent = drags.contains { source, drag in
            if case .content = drag { return source != .pencil }
            return false
        }
        if fingerOnContent {
            pinch = .ignored
            return false
        }
        for (source, drag) in drags {
            switch drag {
            case .orbit, .pan: drags[source] = .ignored
            default: break
            }
        }
        cancelAnimation()
        pinch = .camera(from: displayedCamera)
        return true
    }

    /// The fingers' total scale and translation since ``pinchBegan()``.
    public func pinchChanged(scale: CGFloat, translation: CGSize) {
        guard case .camera(let from)? = pinch else { return }
        var camera = from
        camera.zoom(by: Float(scale), limits: distanceLimits)
        camera.pan(by: translation, viewHeight: viewSize.height)
        commit(camera)
    }

    public func pinchEnded() { pinch = nil }

    /// A trackpad two-finger scroll of `delta` points: pans.
    public func scroll(by delta: CGSize) {
        guard !cameraGestureActive else { return }
        cancelAnimation()
        var camera = displayedCamera
        camera.pan(by: delta, viewHeight: viewSize.height)
        commit(camera)
    }

    /// Zooms by whole steps of 1.15× (positive: closer): a wheel notch, ⌘+, or ⌘−.
    public func zoom(steps: Float) {
        guard steps != 0, !cameraGestureActive else { return }
        cancelAnimation()
        var camera = displayedCamera
        camera.zoom(by: pow(ViewportCamera.zoomStep, steps), limits: distanceLimits)
        commit(camera)
    }

    // MARK: Taps

    /// A one-finger tap or a click.
    public func tap(at point: CGPoint) { content?.tap(point) }

    /// A double tap or double click: resets the view on empty space.
    public func doubleTap(at point: CGPoint) {
        if let content, content.grab(point, true, displayedCamera, viewSize) != nil { return }
        reset()
    }

    /// A tap with several fingers: two undo, three redo.
    public func multiFingerTap(touches: Int) {
        switch touches {
        case 2: content?.undo()
        case 3: content?.redo()
        default: break
        }
    }

    /// A double tap or squeeze on Apple Pencil.
    public func pencilAction() { content?.pencilAction() }

    // MARK: Keys

    /// Handles a camera key: ⌥ arrows orbit, ⇧ arrows pan, ⌘+ and ⌘− zoom, ⌘0 resets.
    ///
    /// - Returns: false for keys the viewport leaves to the app.
    @discardableResult
    public func keyPressed(_ press: KeyPress) -> Bool {
        if press.modifiers.contains(.command) {
            switch press.key {
            case .character("="), .character("+"): zoom(steps: 1)
            case .character("-"): zoom(steps: -1)
            case .character("0"): reset()
            default: return false
            }
            return true
        }
        let direction: CGSize
        switch press.key {
        case .upArrow: direction = CGSize(width: 0, height: -1)
        case .downArrow: direction = CGSize(width: 0, height: 1)
        case .leftArrow: direction = CGSize(width: -1, height: 0)
        case .rightArrow: direction = CGSize(width: 1, height: 0)
        default: return false
        }
        var camera = displayedCamera
        if press.modifiers.contains(.option) {
            camera.orbit(yaw: -Float(direction.width) * ViewportCamera.orbitStep,
                         pitch: Float(direction.height) * ViewportCamera.orbitStep)
        } else if press.modifiers.contains(.shift) {
            let points = CGFloat(camera.distance * ViewportCamera.panStep
                / camera.worldPerPoint(atDepth: camera.distance, viewHeight: viewSize.height))
            camera.pan(by: CGSize(width: direction.width * points, height: direction.height * points), viewHeight: viewSize.height)
        } else {
            return false
        }
        cancelAnimation()
        commit(camera)
        return true
    }

    // MARK: Showing

    private var cameraGestureActive: Bool {
        if case .camera? = pinch { return true }
        return drags.values.contains { drag in
            switch drag {
            case .orbit, .pan: true
            default: false
            }
        }
    }

    private var contentDragActive: Bool {
        drags.values.contains { if case .content = $0 { true } else { false } }
    }

    private func commit(_ camera: ViewportCamera?) {
        self.camera = camera
        display(camera ?? home)
        onChange?(camera)
    }

    private func display(_ camera: ViewportCamera) {
        displayedCamera = camera
        renderer?.draw(from: camera)
        onDisplay?(camera)
    }

    private func cancelGestures() {
        for (source, drag) in drags {
            switch drag {
            case .orbit, .pan: drags[source] = .ignored
            default: break
            }
        }
        if pinch != nil { pinch = .ignored }
    }

    private func animate(to target: ViewportCamera?, notify: Bool) {
        cancelAnimation()
        let from = displayedCamera
        let to = target ?? home
        guard !reduceMotion, from != to else {
            if notify { commit(target) } else { camera = target; display(to) }
            return
        }
        animation = Task { [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            while !Task.isCancelled {
                let t = Float(min((clock.now - start) / ViewportCamera.animationDuration, 1))
                guard let self else { return }
                self.display(from.interpolated(to: target ?? self.home, t: t * t * (3 - 2 * t)))
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
            guard let self, !Task.isCancelled else { return }
            self.animation = nil
            if notify { self.commit(target) } else { self.camera = target; self.display(target ?? self.home) }
        }
    }

    private func cancelAnimation() {
        animation?.cancel()
        animation = nil
    }
}

/// A ``ViewportManipulating`` value with its types erased, held weakly.
@MainActor
private struct ErasedContent {
    /// What a drag starting at a point grabs: a function that starts the drag, or nil to orbit.
    let grab: (CGPoint, Bool, ViewportCamera, CGSize) -> ((CGPoint, ViewportDragPrecision) -> Void)?
    let continueDrag: (CGPoint, Bool) -> Void
    let endDrag: () -> Void
    let cancelDrag: () -> Void
    let tap: (CGPoint) -> Void
    let undo: () -> Void
    let redo: () -> Void
    let pencilAction: () -> Void

    init<Content: ViewportManipulating>(_ content: Content) {
        grab = { [weak content] point, picksUp, camera, size in
            guard let content else { return nil }
            let target = ViewportDragTarget(content.hitTest(point, camera: camera, in: size), picksUp: picksUp)
            if case .camera = target { return nil }
            return { [weak content] at, precision in content?.beginDrag(target, at: at, precision: precision) }
        }
        continueDrag = { [weak content] in content?.continueDrag(to: $0, snapping: $1) }
        endDrag = { [weak content] in content?.endDrag() }
        cancelDrag = { [weak content] in content?.cancelDrag() }
        tap = { [weak content] in content?.tap(at: $0) }
        undo = { [weak content] in content?.undo() }
        redo = { [weak content] in content?.redo() }
        pencilAction = { [weak content] in content?.pencilAction() }
    }
}

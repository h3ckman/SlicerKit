// SPDX-License-Identifier: MPL-2.0
import Observation
import SwiftUI
@_exported import Viewport

/// A 3D view's camera, gestures, and overlays around a renderer's drawing.
///
/// You supply the drawing (a Metal view, a `RealityView`, anything) as `content`, and a
/// ``Viewport/ViewportRenderer`` that the viewport tells where to draw from. The viewport lays
/// its gesture layer over the drawing, so every 3D view orbits, pans, zooms, and resets the
/// same way (``Viewport/ViewportInput`` lists the rules), and puts your `overlay` on top,
/// positioned with the ``ViewportProxy``.
///
/// ```swift
/// @State private var camera: ViewportCamera?
///
/// ViewportView(camera: $camera, renderer: renderer) { _ in
///     MyMetalView(renderer: renderer)
/// } overlay: { viewport in
///     if let point = viewport.project(nozzle) {
///         Image(systemName: "arrowtriangle.down.fill").position(point)
///     }
/// }
/// ```
///
/// The camera is `nil` at the home view, which frames the renderer's bounds and refits as the
/// view changes size. Set the binding to move the camera; set it inside `withAnimation` to
/// animate the move (`withAnimation { camera = nil }` resets the view).
public struct ViewportView<Content: View, Overlay: View>: View {
    @Binding private var camera: ViewportCamera?
    private let renderer: any ViewportRenderer
    private let attachContent: @MainActor (ViewportInput) -> Void
    private let contentID: ObjectIdentifier?
    private let onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)?
    private let content: (ViewportProxy) -> Content
    private let overlay: (ViewportProxy) -> Overlay

    @State private var model = ViewportModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.viewportObscuredInsets) private var obscured

    /// Creates a viewport whose gestures only move the camera.
    ///
    /// - Parameters:
    ///   - camera: The camera; `nil` shows the home view.
    ///   - renderer: What draws `content`; the viewport calls it with every camera.
    ///   - onKeyPress: Keys the viewport doesn't use itself (arrows without ⌥ or ⇧, Home,
    ///     End), for the app; return whether you handled the key. Without it, the viewport
    ///     leaves those keys alone.
    ///   - content: The drawing.
    ///   - overlay: Views drawn over the content, such as labels that follow the camera.
    public init(camera: Binding<ViewportCamera?>, renderer: some ViewportRenderer,
                onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)? = nil,
                @ViewBuilder content: @escaping (ViewportProxy) -> Content,
                @ViewBuilder overlay: @escaping (ViewportProxy) -> Overlay) {
        _camera = camera
        self.renderer = renderer
        attachContent = { _ in }
        contentID = nil
        self.onKeyPress = onKeyPress
        self.content = content
        self.overlay = overlay
    }

    /// Creates a viewport whose gestures can also grab, tap, and undo `interaction`'s objects
    /// and handles.
    public init<Interaction: ViewportManipulating>(
        camera: Binding<ViewportCamera?>, renderer: some ViewportRenderer, interaction: Interaction,
        onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)? = nil,
        @ViewBuilder content: @escaping (ViewportProxy) -> Content,
        @ViewBuilder overlay: @escaping (ViewportProxy) -> Overlay
    ) {
        _camera = camera
        self.renderer = renderer
        attachContent = { $0.setContent(interaction) }
        contentID = ObjectIdentifier(interaction)
        self.onKeyPress = onKeyPress
        self.content = content
        self.overlay = overlay
    }

    public var body: some View {
        let proxy = ViewportProxy(model: model)
        ZStack {
            content(proxy)
            ViewportInputLayer(model: model, camera: $camera, renderer: renderer, attachContent: attachContent,
                               contentID: contentID, onKeyPress: onKeyPress, reduceMotion: reduceMotion,
                               obscured: obscured)
                .accessibilityHidden(true)
            if Overlay.self != EmptyView.self {
                OverlayHost(proxy: proxy, overlay: overlay)
            }
        }
    }
}

extension ViewportView where Overlay == EmptyView {
    /// Creates a viewport without overlays whose gestures only move the camera.
    public init(camera: Binding<ViewportCamera?>, renderer: some ViewportRenderer,
                onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)? = nil,
                @ViewBuilder content: @escaping (ViewportProxy) -> Content) {
        self.init(camera: camera, renderer: renderer, onKeyPress: onKeyPress, content: content, overlay: { _ in EmptyView() })
    }

    /// Creates a viewport without overlays whose gestures can also grab `interaction`'s objects.
    public init<Interaction: ViewportManipulating>(
        camera: Binding<ViewportCamera?>, renderer: some ViewportRenderer, interaction: Interaction,
        onKeyPress: (@MainActor (ViewportInput.KeyPress) -> Bool)? = nil,
        @ViewBuilder content: @escaping (ViewportProxy) -> Content
    ) {
        self.init(camera: camera, renderer: renderer, interaction: interaction, onKeyPress: onKeyPress,
                  content: content, overlay: { _ in EmptyView() })
    }
}

/// The camera on screen and the commands that move it, for content and overlays.
///
/// Reading ``camera`` or calling ``project(_:)`` in a view's body redraws that view whenever
/// the camera moves; views that only call ``reset()`` or ``face(_:)`` aren't redrawn.
@MainActor
public struct ViewportProxy {
    fileprivate let model: ViewportModel

    /// The camera on screen now, animation frames included.
    public var camera: ViewportCamera { model.displayedCamera }

    /// The viewport's size in points.
    public var size: CGSize { model.size }

    /// Where a world point is on screen, in the viewport's coordinates; nil behind the camera.
    public func project(_ point: SIMD3<Float>) -> CGPoint? {
        model.displayedCamera.project(point, in: model.size)?.point
    }

    /// Back to the home view, animated unless Reduce Motion is on.
    public func reset() { model.input.reset() }

    /// Turns to one of the standard views, animated unless Reduce Motion is on.
    public func face(_ view: ViewportCamera.View) { model.input.face(view) }
}

/// The input and what overlays observe of it.
@MainActor
@Observable
final class ViewportModel {
    @ObservationIgnored let input = ViewportInput()
    @ObservationIgnored var contentID: ObjectIdentifier?
    var displayedCamera: ViewportCamera
    var size = CGSize(width: 1, height: 1)

    init() {
        displayedCamera = input.displayedCamera
        input.onDisplay = { [weak self] in self?.displayedCamera = $0 }
    }
}

/// Overlays in their own view, so only they redraw as the camera moves.
private struct OverlayHost<Overlay: View>: View {
    let proxy: ViewportProxy
    let overlay: (ViewportProxy) -> Overlay
    var body: some View { overlay(proxy) }
}

/// The gesture layer's settings, applied on every SwiftUI update.
@MainActor
struct ViewportInputLayerState {
    let model: ViewportModel
    let camera: Binding<ViewportCamera?>
    let renderer: any ViewportRenderer
    let attachContent: @MainActor (ViewportInput) -> Void
    let contentID: ObjectIdentifier?
    let reduceMotion: Bool
    let obscured: EdgeInsets

    func apply(animated: Bool) {
        let input = model.input
        if input.renderer !== renderer { input.renderer = renderer }
        if model.contentID != contentID {
            model.contentID = contentID
            if contentID == nil { input.setContent(Optional<NoContent>.none) } else { attachContent(input) }
        }
        input.reduceMotion = reduceMotion
        input.obscured = ViewportInsets(top: obscured.top, left: obscured.leading, bottom: obscured.bottom,
                                        right: obscured.trailing)
        let binding = camera
        input.onChange = { binding.wrappedValue = $0 }
        input.refresh()
        input.setCamera(binding.wrappedValue, animated: animated)
    }
}

/// A placeholder content type for clearing a viewport's content.
@MainActor
final class NoContent: ViewportManipulating {
    func hitTest(_ point: CGPoint, camera: ViewportCamera, in size: CGSize) -> ViewportHit<Never, Never> { .nothing }
    func beginDrag(_ target: ViewportDragTarget<Never, Never>, at point: CGPoint, precision: ViewportDragPrecision) {}
    func continueDrag(to point: CGPoint, snapping: Bool) {}
    func endDrag() {}
}

// MARK: Covered edges

extension EnvironmentValues {
    @Entry var viewportObscuredInsets = EdgeInsets()
}

extension View {
    /// Tells viewports inside this view how much of each edge other interface covers (a
    /// phone's bottom sheet, say), so their home view fits the part that stays visible.
    public func viewportObscuredInsets(_ insets: EdgeInsets) -> some View {
        environment(\.viewportObscuredInsets, insets)
    }
}

// MARK: Names

extension ViewportCamera.View {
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

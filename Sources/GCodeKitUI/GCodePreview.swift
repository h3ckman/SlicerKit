// SPDX-License-Identifier: MPL-2.0
import GCodeKit
import SwiftUI

/// A 3D preview of a G-code file, the way desktop slicers show one, made for touch.
///
/// Extrusions are drawn as beads at their real width and height, colored by line type or
/// by speed, fan, height, width, flow, or tool. A layer slider on the trailing edge shows a
/// range of layers, and a move slider along the bottom steps through the top layer. Drag to
/// orbit (the model follows the finger), drag with two fingers to pan, pinch to zoom, and
/// double-tap to reset the view; pointers and keyboards work as in Forge's 3D canvas
/// (⌥ arrows orbit, ⇧ arrows pan, ⌘+ and ⌘− zoom, ⌘0 resets, arrows move the sliders).
/// The standard views (top, front, …) are in the view menu.
///
/// ```swift
/// let document = try await GCodeDocument(contentsOf: url)
///
/// GCodePreview(document: document)
/// ```
///
/// The preview keeps its own state unless you pass bindings, for example to drive it from
/// your own layer slider, link two previews, or keep the viewpoint when switching screens:
///
/// ```swift
/// @State private var layers = 0...0
/// @State private var camera: GCodePreview.Camera?
///
/// GCodePreview(document: document, layers: $layers, camera: $camera)
///     .gcodePreviewControls(.hidden)
/// ```
///
/// Scrubbing never rebuilds the GPU buffers: a document's moves are uploaded once (about
/// 28 bytes each) and the sliders only change which of them are drawn.
public struct GCodePreview: View {
    private let document: GCodeDocument
    private let layersBinding: Binding<ClosedRange<Int>>?
    private let moveBinding: Binding<Int?>?
    private let optionsBinding: Binding<Options>?
    private let cameraBinding: Binding<Camera?>?

    @State private var ownLayers: ClosedRange<Int>?
    @State private var ownMove: Int?
    @State private var ownOptions = Options()
    @State private var ownCamera: Camera?
    @State private var loaded: (key: LoadKey, scene: LoadedScene)?
    @State private var cameraRequest: CameraRequest?

    @Environment(\.gcodePreviewPalette) private var palette
    @Environment(\.gcodePreviewControls) private var controls
    @Environment(\.gcodePreviewRenderer) private var requestedRenderer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var environment

    var onFrameTime: (@MainActor (Double) -> Void)?

    /// Creates a preview of a document.
    ///
    /// - Parameters:
    ///   - document: The G-code to show.
    ///   - layers: The visible layers, as indices into `document.layers`; the top one is the
    ///     one the move slider steps through. Out-of-range values are clamped.
    ///   - move: The last move drawn, as an index into `document.moves`, within the top
    ///     layer; `nil` draws the whole top layer. A tool marker sits at the move.
    ///   - options: Coloring, travel moves, and hidden line types.
    ///   - camera: The viewpoint; `nil` frames the print from the default angle.
    public init(document: GCodeDocument, layers: Binding<ClosedRange<Int>>? = nil, move: Binding<Int?>? = nil,
                options: Binding<Options>? = nil, camera: Binding<Camera?>? = nil) {
        self.document = document
        self.layersBinding = layers
        self.moveBinding = move
        self.optionsBinding = options
        self.cameraBinding = camera
    }

    public var body: some View {
        let key = LoadKey(toolpath: ObjectIdentifier(document.toolpath), renderer: requestedRenderer.effective)
        ZStack {
            if !key.renderer.isAvailable {
                ContentUnavailableView(String(localized: "Preview Unavailable", bundle: .module, comment: "No Metal"),
                                       systemImage: "cube.transparent")
            } else if document.layers.isEmpty {
                ContentUnavailableView(String(localized: "No Toolpath", bundle: .module, comment: "Empty G-code"),
                                       systemImage: "cube.transparent")
            } else if let loaded, loaded.key == key {
                content(loaded.scene)
            } else {
                ProgressView()
            }
        }
        .task(id: key) {
            guard key.renderer.isAvailable, loaded?.key != key else { return }
            let document = self.document
            let scene = await Task.detached(priority: .userInitiated) {
                // A scene the wgpu renderer refuses (too large for its buffers) is drawn with Metal.
                LoadedScene.load(document, renderer: key.renderer) ?? (key.renderer == .metal ? nil : LoadedScene.load(document, renderer: .metal))
            }.value
            if !Task.isCancelled, let scene { loaded = (key, scene) }
        }
    }

    /// What a loaded scene was made for: a document and a renderer.
    private struct LoadKey: Hashable {
        var toolpath: ObjectIdentifier
        var renderer: Renderer
    }

    // MARK: State, from bindings or the preview's own

    private var layers: Binding<ClosedRange<Int>> {
        layersBinding ?? Binding(get: { ownLayers ?? 0...max(document.layers.count - 1, 0) }, set: { ownLayers = $0 })
    }

    private var move: Binding<Int?> {
        moveBinding ?? Binding(get: { ownMove }, set: { ownMove = $0 })
    }

    private var options: Binding<Options> {
        optionsBinding ?? Binding(get: { ownOptions }, set: { ownOptions = $0 })
    }

    private var camera: Binding<Camera?> {
        cameraBinding ?? Binding(get: { ownCamera }, set: { ownCamera = $0 })
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ loaded: LoadedScene) -> some View {
        let scene = loaded.scene
        let visibleLayers = scene.clamp(layers.wrappedValue)
        let canvas = PreviewCanvas(
            scene: loaded,
            frame: frameState(scene, layers: visibleLayers),
            camera: camera.wrappedValue,
            setCamera: { camera.wrappedValue = $0 },
            actions: actions(scene),
            reduceMotion: reduceMotion,
            request: cameraRequest,
            onFrameTime: onFrameTime
        )
        .id(loaded.renderer)  // a new canvas, with its own renderer, when the renderer changes
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "G-code preview", bundle: .module, comment: "Accessibility label"))
        .accessibilityValue(scene.accessibilitySummary(layers: visibleLayers, move: move.wrappedValue))
        .accessibilityAdjustableAction { direction in
            stepLayer(scene, by: direction == .increment ? 1 : -1)
        }
        .accessibilityAction(named: String(localized: "Reset View", bundle: .module, comment: "Accessibility action")) {
            cameraRequest = CameraRequest(view: .iso)
        }
        .accessibilityAction(named: options.wrappedValue.showsTravelMoves
                             ? String(localized: "Hide Travel Moves", bundle: .module, comment: "Accessibility action")
                             : String(localized: "Show Travel Moves", bundle: .module, comment: "Accessibility action")) {
            options.wrappedValue.showsTravelMoves.toggle()
        }

        if controls == .hidden {
            canvas
        } else {
            canvas.overlay {
                PreviewControls(scene: scene, layers: layers, move: move, options: options,
                                tools: toolColors(scene), palette: palette,
                                face: { cameraRequest = CameraRequest(view: $0) })
            }
        }
    }

    private func frameState(_ scene: PreviewScene, layers range: ClosedRange<Int>) -> FrameState {
        var frame = FrameState()
        frame.visibleMoves = scene.visibleMoves(layers: range, move: move.wrappedValue)
        frame.currentMove = move.wrappedValue == nil ? nil : scene.currentMove(layers: range, move: move.wrappedValue)
        frame.coloring = options.wrappedValue.coloring
        frame.showsTravelMoves = options.wrappedValue.showsTravelMoves
        let hidden = options.wrappedValue.hiddenFeatures
        for (index, feature) in scene.featureTable.enumerated() where hidden.contains(feature) {
            frame.visibleFeatures[index] = 0
        }
        frame.colors = resolvedColors(scene)
        return frame
    }

    private func actions(_ scene: PreviewScene) -> CanvasActions {
        CanvasActions(
            stepLayer: { stepLayer(scene, by: $0) },
            stepMove: { stepMove(scene, by: $0) },
            moveToEnd: { end in
                let top = scene.layers[scene.clamp(layers.wrappedValue).upperBound]
                move.wrappedValue = end ? nil : top.lowerBound
            }
        )
    }

    private func stepLayer(_ scene: PreviewScene, by step: Int) {
        let range = scene.clamp(layers.wrappedValue)
        let top = min(max(range.upperBound + step, range.lowerBound), scene.layers.count - 1)
        layers.wrappedValue = range.lowerBound...top
        move.wrappedValue = nil
    }

    private func stepMove(_ scene: PreviewScene, by step: Int) {
        let top = scene.layers[scene.clamp(layers.wrappedValue).upperBound]
        guard !top.isEmpty else { return }
        let current = move.wrappedValue.map { min(max($0, top.lowerBound), top.upperBound - 1) } ?? top.upperBound - 1
        let next = current + step
        move.wrappedValue = next >= top.upperBound - 1 ? nil : max(next, top.lowerBound)
    }

    // MARK: Colors

    private func toolColors(_ scene: PreviewScene) -> [Color] {
        let named = scene.filamentColors.compactMap(Color.init(slicerHex:))
        return named.isEmpty ? palette.tools : named
    }

    private func resolvedColors(_ scene: PreviewScene) -> ResolvedColors {
        func linear(_ color: Color) -> SIMD4<Float> {
            let resolved = color.resolve(in: environment)
            return SIMD4(resolved.linearRed, resolved.linearGreen, resolved.linearBlue, resolved.opacity)
        }
        let background = linear(palette.background ?? Self.systemBackground)
        var features = [SIMD4<Float>](repeating: linear(palette.otherFeature), count: 256)
        for (index, feature) in scene.featureTable.enumerated() { features[index] = linear(palette[feature]) }
        var gradient = palette.gradient.map(linear)
        while gradient.count < 5 { gradient.append(gradient.last ?? SIMD4(1, 1, 1, 1)) }
        gradient = (0..<5).map { gradient[$0 * (gradient.count - 1) / 4] }
        var tools = toolColors(scene).map(linear)
        if tools.isEmpty { tools = [SIMD4(1, 1, 1, 1)] }
        tools = (0..<16).map { tools[$0 % tools.count] }
        var bed = linear(palette.bed)
        bed = SIMD4(bed.x * bed.w + background.x * (1 - bed.w), bed.y * bed.w + background.y * (1 - bed.w),
                    bed.z * bed.w + background.z * (1 - bed.w), 1)
        return ResolvedColors(features: features, gradient: gradient, tools: tools, travel: linear(palette.travel),
                              marker: linear(palette.toolMarker), bed: bed, background: background)
    }

    #if canImport(UIKit)
    private static let systemBackground = Color(uiColor: .secondarySystemBackground)
    #else
    private static let systemBackground = Color(nsColor: .underPageBackgroundColor)
    #endif
}

/// A one-shot request to turn the camera, from the view menu or VoiceOver.
struct CameraRequest: Equatable {
    let id = UUID()
    let view: GCodePreview.Camera.View
}

@_spi(Benchmarks)
extension GCodePreview {
    /// Calls `action` with each frame's GPU time in seconds (for the sample's benchmark).
    public func onFrameRendered(_ action: @escaping @MainActor (Double) -> Void) -> GCodePreview {
        var copy = self
        copy.onFrameTime = action
        return copy
    }
}

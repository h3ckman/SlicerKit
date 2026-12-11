// SPDX-License-Identifier: MPL-2.0
#if canImport(ViewportKitRenderFFI)
import GCodeKit
import MetalKit
import OSLog
import QuartzCore
import ViewportKitRenderFFI
import simd

/// A failed call into ViewportKit's wgpu renderer (`viewportkit_render.h`), whose G-code
/// layer draws the preview (forge D-56).
struct WGPURendererError: Error, CustomStringConvertible {
    let code: Int32
    let message: String

    init(_ code: Int32) {
        self.code = code
        message = String(cString: vkr_last_error())
    }

    var description: String { "viewportkit_render error \(code): \(message)" }

    static func check(_ code: Int32) throws {
        if code != VKR_OK { throw WGPURendererError(code) }
    }
}

/// The wgpu device, shared by every preview.
final class WGPUContext: @unchecked Sendable {
    let handle: OpaquePointer
    /// The GPU and API, such as "Apple M3 Max (Metal)".
    let description: String

    /// Nil where wgpu finds no usable GPU.
    static let shared: WGPUContext? = try? setup.get()
    /// Why `shared` is nil, if it is.
    static let setup = Result { try WGPUContext() }

    private init() throws {
        var out: OpaquePointer?
        try WGPURendererError.check(vkr_context_create(&out))
        guard let out else { throw WGPURendererError(VKR_ERR_INTERNAL) }
        handle = out
        var name = [CChar](repeating: 0, count: 256)
        _ = vkr_context_describe(out, &name, name.count)
        description = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// A document's moves in the wgpu renderer: a scene holding one G-code layer, made from the
/// same 28 bytes a move as the Metal renderer's buffers, read straight from
/// `Toolpath.points` and `PreviewScene.segments` (ViewportKit's spec, "The G-code move buffer").
final class WGPUScene: @unchecked Sendable {
    let scene: PreviewScene
    let context: WGPUContext
    let handle: OpaquePointer
    let layer: UInt32
    /// Bytes on the GPU for this document.
    let gpuBytes: Int

    init(scene: PreviewScene, context: WGPUContext) throws {
        self.scene = scene
        self.context = context
        guard let handle = vkr_scene_create() else { throw WGPURendererError(VKR_ERR_INTERNAL) }
        self.handle = handle
        let grid = GPUScene.gridLines(scene)
        let segments = scene.segments
        var layer: UInt32 = 0
        let status = scene.toolpath.points.withUnsafeBytes { points in
            segments.withUnsafeBytes { segments in
                grid.withUnsafeBytes { grid in
                    vkr_scene_add_gcode_layer(
                        context.handle,
                        handle,
                        points.baseAddress?.assumingMemoryBound(to: Float.self),
                        segments.baseAddress?.assumingMemoryBound(to: VKRGCodeSegment.self),
                        scene.moveCount,
                        grid.isEmpty ? nil : grid.baseAddress?.assumingMemoryBound(to: Float.self),
                        grid.count / MemoryLayout<Toolpath.Point>.stride,
                        &layer)
                }
            }
        }
        if status != VKR_OK {
            let error = WGPURendererError(status)
            vkr_scene_destroy(handle)
            throw error
        }
        self.layer = layer
        gpuBytes = Int(vkr_scene_gpu_bytes(handle))
    }

    /// Which moves show and how, for the next draw.
    func set(_ state: inout VKRGCodeState, palette: inout VKRGCodePalette) throws {
        try WGPURendererError.check(vkr_gcode_layer_set(handle, layer, &state, &palette))
    }

    deinit { vkr_scene_destroy(handle) }
}

/// A target the wgpu renderer draws into: a view's layer, or an offscreen texture.
final class WGPUTarget: @unchecked Sendable {
    let handle: OpaquePointer
    private(set) var width: UInt32
    private(set) var height: UInt32
    /// Drawn when there's no document: only the background.
    private let empty: OpaquePointer

    private init(handle: OpaquePointer, width: UInt32, height: UInt32) throws {
        guard let empty = vkr_scene_create() else {
            vkr_target_destroy(handle)
            throw WGPURendererError(VKR_ERR_INTERNAL)
        }
        self.handle = handle
        self.width = width
        self.height = height
        self.empty = empty
    }

    static func metalLayer(_ layer: CAMetalLayer, context: WGPUContext, width: UInt32, height: UInt32) throws -> WGPUTarget {
        var out: OpaquePointer?
        try WGPURendererError.check(
            vkr_target_create_metal_layer(context.handle, Unmanaged.passUnretained(layer).toOpaque(), width, height, &out))
        guard let out else { throw WGPURendererError(VKR_ERR_INTERNAL) }
        return try WGPUTarget(handle: out, width: width, height: height)
    }

    static func offscreen(context: WGPUContext, width: UInt32, height: UInt32) throws -> WGPUTarget {
        var out: OpaquePointer?
        try WGPURendererError.check(vkr_target_create_offscreen(context.handle, width, height, &out))
        guard let out else { throw WGPURendererError(VKR_ERR_INTERNAL) }
        return try WGPUTarget(handle: out, width: width, height: height)
    }

    func resize(context: WGPUContext, width: UInt32, height: UInt32) throws {
        guard width != self.width || height != self.height else { return }
        try WGPURendererError.check(vkr_target_resize(context.handle, handle, width, height))
        self.width = width
        self.height = height
    }

    /// Draws `scene` (or only the background) with `state` and `palette`, and presents it.
    func draw(context: WGPUContext, scene: WGPUScene?, frame: inout VKRFrame, state: inout VKRGCodeState,
              palette: inout VKRGCodePalette) throws {
        try scene?.set(&state, palette: &palette)
        try WGPURendererError.check(vkr_target_draw(context.handle, handle, scene?.handle ?? empty, &frame))
    }

    /// An offscreen target's pixels: RGBA8, sRGB, rows top to bottom.
    func pixels(context: WGPUContext) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        try WGPURendererError.check(vkr_target_read_pixels(context.handle, handle, &pixels, pixels.count))
        return pixels
    }

    deinit {
        vkr_target_destroy(handle)
        vkr_scene_destroy(empty)
    }
}

extension VKRFrame {
    /// The camera as the Metal renderer places it, and the background it clears to.
    init(scene: PreviewScene, camera: GCodePreview.Camera?, size: CGSize, background: SIMD4<Float>) {
        self.init()
        vkr_frame_init(&self)
        let frameCamera = FrameCamera(scene: scene, camera: camera, size: size)
        Swift.withUnsafeBytes(of: frameCamera.view) { source in
            Swift.withUnsafeMutableBytes(of: &view) { $0.copyMemory(from: source) }
        }
        Swift.withUnsafeBytes(of: frameCamera.projection) { source in
            Swift.withUnsafeMutableBytes(of: &projection) { $0.copyMemory(from: source) }
        }
        self.background = (background.x, background.y, background.z, background.w)
    }

    /// Only the background.
    init(background: SIMD4<Float>) {
        self.init()
        vkr_frame_init(&self)
        self.background = (background.x, background.y, background.z, background.w)
    }
}

extension VKRGCodeState {
    /// What the Metal renderer would draw: the same move range, marker, and coloring.
    init(scene: PreviewScene, frame: FrameState, camera: GCodePreview.Camera?, size: CGSize) {
        self.init()
        vkr_gcode_state_init(&self)
        let tip = FrameCamera(scene: scene, camera: camera, size: size).marker(scene: scene, frame: frame)
        marker = (tip.x, tip.y, tip.z, tip.w)
        first_move = UInt32(frame.visibleMoves.lowerBound)
        move_count = UInt32(frame.visibleMoves.count)
        coloring = UInt32(GCodePreview.Coloring.allCases.firstIndex(of: frame.coloring) ?? 0)
        tool_count = UInt32(max(1, min(scene.toolCount, 16)))
        let range = scene.ranges[frame.coloring] ?? 0...1
        range_min = range.lowerBound
        range_max = range.upperBound
        show_travel = frame.showsTravelMoves ? 1 : 0
    }
}

extension VKRGCodePalette {
    /// The colors the Metal renderer resolves, in the layout of the shader's uniform block.
    init(colors: ResolvedColors?, visibleFeatures: [UInt8]) {
        self.init()
        vkr_gcode_palette_init(&self)
        guard let colors else { return }
        func copy<T>(_ values: [T], into field: inout some Any) {
            values.withUnsafeBytes { source in
                Swift.withUnsafeMutableBytes(of: &field) { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: source.prefix($0.count))) }
            }
        }
        copy(colors.features, into: &features)
        copy(colors.gradient, into: &gradient)
        copy(colors.tools, into: &tools)
        copy([colors.travel], into: &travel)
        copy([colors.marker], into: &marker)
        copy([colors.bed], into: &bed)
        copy([colors.background], into: &background)
        copy(visibleFeatures, into: &visible)
    }
}

/// Draws one preview with the wgpu renderer into an `MTKView`'s `CAMetalLayer`. The view
/// only provides the layer, its size, and the gestures; frames come from a display link,
/// one per screen refresh while something changed, none otherwise.
@MainActor
final class WGPUPreviewRenderer: NSObject, MTKViewDelegate, CanvasRenderer {
    let context: WGPUContext
    var scene: WGPUScene?
    var frame = FrameState()
    var camera: GCodePreview.Camera?
    var onFrameTime: (@MainActor (Double) -> Void)?

    private weak var view: MTKView?
    private var target: WGPUTarget?
    /// Set up and invalidated on the main thread (the renderer is released there by SwiftUI).
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var needsDraw = false
    private var palette = VKRGCodePalette()
    private var paletteSource: PaletteSource?

    private struct PaletteSource: Equatable {
        var colors: ResolvedColors?
        var visible: [UInt8]
    }

    init(context: WGPUContext) {
        self.context = context
    }

    var bounds: GCodePreview.Bounds? { scene?.scene.bounds }

    func show(_ loaded: LoadedScene) -> Bool {
        guard case .wgpu(let scene) = loaded, scene !== self.scene else { return false }
        self.scene = scene
        return true
    }

    func configure(_ view: MTKView) {
        self.view = view
        // The view never draws itself; it reports size changes through the delegate.
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = self
        let proxy = DisplayLinkProxy(owner: self)
        #if canImport(UIKit)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.step(_:)))
        link.add(to: .main, forMode: .common)
        #else
        let link = view.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.step(_:)))
        link.add(to: .main, forMode: .common)
        #endif
        link.isPaused = true
        displayLink = link
    }

    func requestDraw() {
        needsDraw = true
        displayLink?.isPaused = false
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { requestDraw() }

    func draw(in view: MTKView) {}

    fileprivate func step(_ link: CADisplayLink) {
        guard needsDraw else {
            link.isPaused = true
            return
        }
        needsDraw = false
        drawFrame()
    }

    private func drawFrame() {
        guard let view, view.window != nil, let layer = view.layer as? CAMetalLayer else { return }
        let size = view.drawableSize
        let width = UInt32(max(size.width.rounded(), 0)), height = UInt32(max(size.height.rounded(), 0))
        guard width > 0, height > 0 else { return }
        do {
            if let target {
                try target.resize(context: context, width: width, height: height)
            } else {
                target = try WGPUTarget.metalLayer(layer, context: context, width: width, height: height)
            }
            guard let target else { return }
            let source = PaletteSource(colors: frame.colors, visible: frame.visibleFeatures)
            if paletteSource != source {
                palette = VKRGCodePalette(colors: frame.colors, visibleFeatures: frame.visibleFeatures)
                paletteSource = source
            }
            let drawn = frame.colors == nil ? nil : scene
            let background = SIMD4(palette.background.0, palette.background.1, palette.background.2, palette.background.3)
            var input = drawn.map { VKRFrame(scene: $0.scene, camera: camera, size: size, background: background) }
                ?? VKRFrame(background: background)
            var state = drawn.map { VKRGCodeState(scene: $0.scene, frame: frame, camera: camera, size: size) } ?? VKRGCodeState()
            try target.draw(context: context, scene: drawn, frame: &input, state: &state, palette: &palette)
            onFrameTime?(0)
        } catch {
            Logger.preview.error("The wgpu renderer couldn't draw: \(String(describing: error))")
        }
    }

    deinit {
        displayLink?.invalidate()
    }
}

/// Holds the renderer weakly, so the display link (which retains its target) doesn't keep
/// it alive. The link runs on the main run loop.
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: WGPUPreviewRenderer?

    init(owner: WGPUPreviewRenderer) {
        self.owner = owner
    }

    @objc func step(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.step(link)
    }
}
#endif

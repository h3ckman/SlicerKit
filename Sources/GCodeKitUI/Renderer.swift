// SPDX-License-Identifier: MPL-2.0
import GCodeKit
import Metal
import MetalKit
import simd

/// The Metal objects shared by every preview: device, queue, pipelines.
final class PreviewGPU: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let bead: MTLRenderPipelineState
    let marker: MTLRenderPipelineState
    let travel: MTLRenderPipelineState
    let grid: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let beadIndices: MTLBuffer
    let markerMesh: MTLBuffer
    let markerVertexCount: Int

    static let colorFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let depthFormat = MTLPixelFormat.depth32Float
    static let sampleCount = 4

    /// Nil where Metal isn't available.
    static let shared: PreviewGPU? = try? setup.get()
    /// Why `shared` is nil, if it is.
    static let setup = Result { try PreviewGPU() }

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw CocoaError(.featureUnsupported)
        }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: previewShaderSource, options: nil)
        func pipeline(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            descriptor.rasterSampleCount = device.supportsTextureSampleCount(Self.sampleCount) ? Self.sampleCount : 1
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        bead = try pipeline("beadVertex", "shadedFragment")
        marker = try pipeline("markerVertex", "shadedFragment")
        travel = try pipeline("travelVertex", "lineFragment")
        grid = try pipeline("gridVertex", "lineFragment")
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: depthDescriptor) else { throw CocoaError(.featureUnsupported) }
        self.depth = depth

        // The bead: ring 0–3 at the start (top, side, bottom, other side), ring 4–7 at the
        // end, tips 8 and 9 beyond each end.
        var indices: [UInt16] = []
        for corner in 0..<4 {
            let next = (corner + 1) % 4
            indices += [UInt16(corner), UInt16(next), UInt16(4 + next), UInt16(corner), UInt16(4 + next), UInt16(4 + corner)]
            indices += [8, UInt16(next), UInt16(corner), 9, UInt16(4 + corner), UInt16(4 + next)]
        }
        guard let beadIndices = device.makeBuffer(bytes: indices, length: indices.count * 2) else {
            throw CocoaError(.featureUnsupported)
        }
        self.beadIndices = beadIndices

        // The tool marker: a cone with its tip on the nozzle position, one unit tall.
        var mesh: [Toolpath.Point] = []
        let sides = 20
        let radius: Float = 0.35
        for side in 0..<sides {
            let a0 = Float(side) / Float(sides) * 2 * .pi
            let a1 = Float(side + 1) / Float(sides) * 2 * .pi
            let rim0 = SIMD3(radius * cos(a0), radius * sin(a0), 1)
            let rim1 = SIMD3(radius * cos(a1), radius * sin(a1), 1)
            let n0 = simd_normalize(SIMD3(cos(a0), sin(a0), -radius))
            let n1 = simd_normalize(SIMD3(cos(a1), sin(a1), -radius))
            for (position, normal) in [(SIMD3<Float>.zero, simd_normalize(n0 + n1)), (rim0, n0), (rim1, n1),
                                       (SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 0, 1)), (rim1, SIMD3<Float>(0, 0, 1)),
                                       (rim0, SIMD3<Float>(0, 0, 1))] {
                mesh.append(Toolpath.Point(x: position.x, y: position.y, z: position.z))
                mesh.append(Toolpath.Point(x: normal.x, y: normal.y, z: normal.z))
            }
        }
        guard let markerMesh = device.makeBuffer(bytes: mesh, length: mesh.count * MemoryLayout<Toolpath.Point>.stride) else {
            throw CocoaError(.featureUnsupported)
        }
        self.markerMesh = markerMesh
        markerVertexCount = mesh.count / 2
    }
}

/// A document's GPU buffers, made once off the main actor.
final class GPUScene: @unchecked Sendable {
    let scene: PreviewScene
    let points: MTLBuffer
    let segments: MTLBuffer
    let grid: MTLBuffer?
    let gridVertexCount: Int

    /// Bytes on the GPU for this document.
    var gpuBytes: Int { points.length + segments.length + (grid?.length ?? 0) }

    init?(scene: PreviewScene, gpu: PreviewGPU) {
        self.scene = scene
        let device = gpu.device
        let points = scene.toolpath.points
        let segments = scene.segments
        guard !segments.isEmpty,
              let pointBuffer = points.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
              let segmentBuffer = segments.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        else { return nil }
        self.points = pointBuffer
        self.segments = segmentBuffer
        let lines = Self.gridLines(scene)
        grid = lines.isEmpty ? nil : lines.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
        gridVertexCount = lines.count
    }

    /// A 10 mm grid over the bed (or around the print when the file doesn't describe the
    /// bed), with its outline, just below z = 0.
    static func gridLines(_ scene: PreviewScene) -> [Toolpath.Point] {
        let z: Float = -0.02
        var low: SIMD2<Float>, high: SIMD2<Float>
        var outline: [SIMD2<Float>]
        if let shape = scene.bedShape, shape.count >= 3 {
            low = shape.reduce(SIMD2(repeating: .infinity)) { simd_min($0, $1) }
            high = shape.reduce(SIMD2(repeating: -.infinity)) { simd_max($0, $1) }
            outline = shape
        } else {
            let b = scene.bounds
            low = (SIMD2(b.min.x, b.min.y) / 10).rounded(.down) * 10 - 10
            high = (SIMD2(b.max.x, b.max.y) / 10).rounded(.up) * 10 + 10
            outline = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
        }
        guard high.x - low.x < 5_000, high.y - low.y < 5_000 else { return [] }
        var vertices: [Toolpath.Point] = []
        func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>) {
            vertices.append(Toolpath.Point(x: a.x, y: a.y, z: z))
            vertices.append(Toolpath.Point(x: b.x, y: b.y, z: z))
        }
        var x = (low.x / 10).rounded(.up) * 10
        while x <= high.x { line(SIMD2(x, low.y), SIMD2(x, high.y)); x += 10 }
        var y = (low.y / 10).rounded(.up) * 10
        while y <= high.y { line(SIMD2(low.x, y), SIMD2(high.x, y)); y += 10 }
        for (index, point) in outline.enumerated() { line(point, outline[(index + 1) % outline.count]) }
        return vertices
    }
}

/// Colors resolved for the GPU (linear sRGB).
struct ResolvedColors: Equatable {
    var features: [SIMD4<Float>]  // 256, by feature-table index
    var gradient: [SIMD4<Float>]  // 5
    var tools: [SIMD4<Float>]     // 16
    var travel: SIMD4<Float>
    var marker: SIMD4<Float>
    var bed: SIMD4<Float>
    var background: SIMD4<Float>
}

/// What a frame draws besides the camera.
struct FrameState: Equatable {
    var visibleMoves: Range<Int> = 0..<0
    var currentMove: Int?
    var coloring: GCodePreview.Coloring = .feature
    var showsTravelMoves = false
    var visibleFeatures = [UInt8](repeating: 1, count: 256)
    var colors: ResolvedColors?
}

/// The uniforms block in `previewShaderSource`.
private struct Uniforms {
    var viewProjection: simd_float4x4
    var eye: SIMD4<Float>
    var light: SIMD4<Float>
    var travelColor: SIMD4<Float>
    var markerColor: SIMD4<Float>
    var markerPosition: SIMD4<Float>
    var gridColor: SIMD4<Float>
    var firstMove: UInt32
    var coloring: UInt32
    var toolCount: UInt32
    var pad: UInt32 = 0
    var rangeMin: Float
    var rangeMax: Float
    var pad1: Float = 0
    var pad2: Float = 0
}

/// The camera's matrices for a frame, shared by both renderers so they draw the same view.
struct FrameCamera {
    var camera: GCodePreview.Camera
    var view: simd_float4x4
    var projection: simd_float4x4

    /// From `camera` (nil: the home view of `scene`) into a drawable of `size`.
    init(scene: PreviewScene, camera: GCodePreview.Camera?, size: CGSize) {
        let aspect = Float(size.width / max(size.height, 1))
        let camera = camera ?? .fitting(scene.bounds, aspectRatio: aspect)
        let radius = max(simd_length(scene.bounds.size) / 2, 10)
        let near = max(camera.distance * 0.01, 0.05)
        let far = camera.distance * 4 + radius * 8
        self.camera = camera
        view = camera.viewMatrix
        projection = camera.projectionMatrix(aspectRatio: aspect, near: near, far: far)
    }

    /// The tool marker's tip and size for the frame's current move (w = 0: none).
    func marker(scene: PreviewScene, frame: FrameState) -> SIMD4<Float> {
        guard let current = frame.currentMove else { return .zero }
        let point = scene.toolpath.points[current + 1]
        return SIMD4(point.x, point.y, point.z, min(max(camera.distance * 0.03, 0.6), 12))
    }
}

/// Draws one preview into an `MTKView`.
@MainActor
final class PreviewRenderer: NSObject, MTKViewDelegate, CanvasRenderer {
    let gpu: PreviewGPU
    var scene: GPUScene?
    var frame = FrameState()
    var camera: GCodePreview.Camera?
    var onFrameTime: (@MainActor (Double) -> Void)?
    private weak var view: MTKView?
    private var frameLink: FrameLink?

    init(gpu: PreviewGPU) {
        self.gpu = gpu
    }

    var bounds: GCodePreview.Bounds? { scene?.scene.bounds }

    func show(_ loaded: LoadedScene) -> Bool {
        guard case .metal(let scene) = loaded, scene !== self.scene else { return false }
        self.scene = scene
        return true
    }

    func requestDraw() { frameLink?.request() }

    func configure(_ view: MTKView) {
        self.view = view
        view.device = gpu.device
        view.colorPixelFormat = PreviewGPU.colorFormat
        view.depthStencilPixelFormat = PreviewGPU.depthFormat
        view.sampleCount = gpu.device.supportsTextureSampleCount(PreviewGPU.sampleCount) ? PreviewGPU.sampleCount : 1
        // Frames come from a display link at the display's full rate, as the wgpu renderer's do,
        // so the two are compared at 120 Hz on ProMotion screens.
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = self
        frameLink = FrameLink(view: view) { [weak view] in view?.draw() }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { requestDraw() }

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = gpu.queue.makeCommandBuffer() else { return }
        encode(into: commands, pass: pass, size: view.drawableSize)
        commands.present(drawable)
        if let onFrameTime {
            commands.addCompletedHandler { buffer in
                let seconds = buffer.gpuEndTime - buffer.gpuStartTime
                Task { @MainActor in onFrameTime(seconds) }
            }
        }
        commands.commit()
    }

    /// Encodes one frame into `pass` (a view's, or an offscreen texture's in tests).
    func encode(into commands: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize) {
        let background = frame.colors?.background ?? SIMD4(0.1, 0.1, 0.11, 1)
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(background.x), green: Double(background.y),
                                                            blue: Double(background.z), alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }
        guard let scene, let colors = frame.colors else { return }

        let frameCamera = FrameCamera(scene: scene.scene, camera: camera, size: size)
        let camera = frameCamera.camera
        let eye = camera.position
        let back = simd_normalize(eye - camera.target)
        let range = scene.scene.ranges[frame.coloring] ?? 0...1
        let marker = frameCamera.marker(scene: scene.scene, frame: frame)
        var uniforms = Uniforms(
            viewProjection: frameCamera.projection * frameCamera.view,
            eye: SIMD4(eye, 1),
            light: SIMD4(simd_normalize(back + SIMD3(0, 0, 1.2)), 0),
            travelColor: colors.travel,
            markerColor: colors.marker,
            markerPosition: marker,
            gridColor: colors.bed,
            firstMove: UInt32(frame.visibleMoves.lowerBound),
            coloring: UInt32(GCodePreview.Coloring.allCases.firstIndex(of: frame.coloring) ?? 0),
            toolCount: UInt32(max(1, min(scene.scene.toolCount, 16))),
            rangeMin: range.lowerBound,
            rangeMax: range.upperBound
        )
        encoder.setDepthStencilState(gpu.depth)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 2)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 2)

        if let grid = scene.grid {
            encoder.setRenderPipelineState(gpu.grid)
            encoder.setVertexBuffer(grid, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: scene.gridVertexCount)
        }
        let count = frame.visibleMoves.count
        if count > 0 {
            encoder.setRenderPipelineState(gpu.bead)
            encoder.setVertexBuffer(scene.points, offset: 0, index: 0)
            encoder.setVertexBuffer(scene.segments, offset: 0, index: 1)
            colors.features.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 3) }
            frame.visibleFeatures.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 4) }
            colors.gradient.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 5) }
            colors.tools.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 6) }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: 48, indexType: .uint16, indexBuffer: gpu.beadIndices,
                                          indexBufferOffset: 0, instanceCount: count)
            if frame.showsTravelMoves {
                encoder.setRenderPipelineState(gpu.travel)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 2, instanceCount: count)
            }
        }
        if frame.currentMove != nil {
            encoder.setRenderPipelineState(gpu.marker)
            encoder.setVertexBuffer(gpu.markerMesh, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: gpu.markerVertexCount)
        }
    }
}

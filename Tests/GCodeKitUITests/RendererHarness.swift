// SPDX-License-Identifier: MPL-2.0
import CoreGraphics
import Foundation
import GCodeKit
@testable import GCodeKitUI
import ImageIO
import Metal
import simd
import Testing
import UniformTypeIdentifiers
#if canImport(ViewportKitRenderFFI)
import ViewportKitRenderFFI
#endif

/// Offscreen frames from either renderer, as RGBA8 sRGB rows top to bottom, for snapshot
/// comparisons and benchmarks.
@MainActor
protocol OffscreenRenderer {
    var name: String { get }
    var gpuBytes: Int { get }
    /// Draws one frame and waits for the GPU to finish it.
    func draw(_ frame: FrameState, camera: GCodePreview.Camera?)
    func pixels() throws -> [UInt8]
}

@MainActor
final class MetalOffscreen: OffscreenRenderer {
    let name = "Metal"
    let gpu: PreviewGPU
    let renderer: PreviewRenderer
    let scene: GPUScene
    let size: Int
    private let resolved: MTLTexture
    private let pass: MTLRenderPassDescriptor

    init?(scene preview: PreviewScene, size: Int) {
        guard let gpu = PreviewGPU.shared, let scene = GPUScene(scene: preview, gpu: gpu) else { return nil }
        self.gpu = gpu
        self.scene = scene
        self.size = size
        renderer = PreviewRenderer(gpu: gpu)
        renderer.scene = scene
        let sampleCount = gpu.device.supportsTextureSampleCount(PreviewGPU.sampleCount) ? PreviewGPU.sampleCount : 1
        func texture(_ format: MTLPixelFormat, samples: Int) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
            descriptor.sampleCount = samples
            descriptor.usage = [.renderTarget]
            descriptor.storageMode = samples > 1 || format == PreviewGPU.depthFormat ? .private : .shared
            return gpu.device.makeTexture(descriptor: descriptor)
        }
        guard let resolved = texture(PreviewGPU.colorFormat, samples: 1) else { return nil }
        self.resolved = resolved
        pass = MTLRenderPassDescriptor()
        if sampleCount > 1 {
            pass.colorAttachments[0].texture = texture(PreviewGPU.colorFormat, samples: sampleCount)
            pass.colorAttachments[0].resolveTexture = resolved
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = resolved
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.depthAttachment.texture = texture(PreviewGPU.depthFormat, samples: sampleCount)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
    }

    var gpuBytes: Int { scene.gpuBytes }

    func draw(_ frame: FrameState, camera: GCodePreview.Camera?) {
        renderer.frame = frame
        renderer.camera = camera
        guard let commands = gpu.queue.makeCommandBuffer() else { return }
        renderer.encode(into: commands, pass: pass, size: CGSize(width: size, height: size))
        commands.commit()
        commands.waitUntilCompleted()
    }

    func pixels() throws -> [UInt8] {
        var bgra = [UInt8](repeating: 0, count: size * size * 4)
        resolved.getBytes(&bgra, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        for i in stride(from: 0, to: bgra.count, by: 4) { bgra.swapAt(i, i + 2) }
        return bgra
    }
}

#if canImport(ViewportKitRenderFFI)
@MainActor
final class WGPUOffscreen: OffscreenRenderer {
    let name = "wgpu"
    let context: WGPUContext
    let scene: WGPUScene
    let target: WGPUTarget
    let size: Int

    init(scene preview: PreviewScene, size: Int) throws {
        guard let context = WGPUContext.shared else { throw WGPURendererError(VKR_ERR_UNAVAILABLE) }
        self.context = context
        scene = try WGPUScene(scene: preview, context: context)
        target = try WGPUTarget.offscreen(context: context, width: UInt32(size), height: UInt32(size))
        self.size = size
    }

    var gpuBytes: Int { scene.gpuBytes }

    func draw(_ frame: FrameState, camera: GCodePreview.Camera?) {
        let drawable = CGSize(width: size, height: size)
        var palette = VKRGCodePalette(colors: frame.colors, visibleFeatures: frame.visibleFeatures)
        let background = SIMD4(palette.background.0, palette.background.1, palette.background.2, palette.background.3)
        var input = VKRFrame(scene: scene.scene, camera: camera, size: drawable, background: background)
        var state = VKRGCodeState(scene: scene.scene, frame: frame, camera: camera, size: drawable)
        do {
            try target.draw(context: context, scene: scene, frame: &input, state: &state, palette: &palette)
            try WGPURendererError.check(vkr_context_wait_idle(context.handle))
        } catch {
            Issue.record(error)
        }
    }

    func pixels() throws -> [UInt8] { try target.pixels(context: context) }
}
#endif

/// Distinct colours per line type, a five-stop gradient, and a mid-grey bed over a dark
/// background, in linear sRGB.
func testColors(_ scene: PreviewScene) -> ResolvedColors {
    func hue(_ i: Int) -> SIMD4<Float> {
        let h = Float(i) * 0.137
        let r = 0.5 + 0.5 * cos(2 * .pi * h), g = 0.5 + 0.5 * cos(2 * .pi * (h - 1 / 3.0)), b = 0.5 + 0.5 * cos(2 * .pi * (h - 2 / 3.0))
        return SIMD4(r * r, g * g, b * b, 1)
    }
    return ResolvedColors(
        features: (0..<256).map(hue),
        gradient: [SIMD4(0.02, 0.05, 0.6, 1), SIMD4(0.0, 0.4, 0.5, 1), SIMD4(0.1, 0.7, 0.1, 1), SIMD4(0.9, 0.6, 0.0, 1), SIMD4(0.8, 0.05, 0.02, 1)],
        tools: (0..<16).map { hue($0 * 3 + 1) },
        travel: SIMD4(0.1, 0.3, 1, 1), marker: SIMD4(1, 1, 1, 1), bed: SIMD4(0.12, 0.12, 0.13, 1), background: SIMD4(0.02, 0.02, 0.025, 1))
}

/// How far apart two RGBA images are.
struct ImageDifference: CustomStringConvertible {
    /// Mean absolute difference per channel, 0–255.
    var mean: Double
    /// Pixels where any channel differs by more than `threshold`.
    var differing: Int
    var total: Int
    var threshold: Int

    init(_ a: [UInt8], _ b: [UInt8], threshold: Int = 24) {
        precondition(a.count == b.count)
        var sum = 0, differing = 0
        for i in stride(from: 0, to: a.count, by: 4) {
            var worst = 0
            for c in 0..<3 {
                let d = abs(Int(a[i + c]) - Int(b[i + c]))
                sum += d
                worst = max(worst, d)
            }
            if worst > threshold { differing += 1 }
        }
        mean = Double(sum) / Double(a.count / 4 * 3)
        self.differing = differing
        total = a.count / 4
        self.threshold = threshold
    }

    var differingFraction: Double { Double(differing) / Double(total) }

    var description: String {
        "mean \(mean.formatted(.number.precision(.fractionLength(2)))) / 255, \(differing) of \(total) pixels off by more than \(threshold)"
    }
}

/// Writes an RGBA8 sRGB image as PNG (snapshots for review, when SK_SNAPSHOT_DIR is set).
func writePNG(_ pixels: [UInt8], size: Int, to url: URL) {
    let data = Data(pixels) as CFData
    guard let provider = CGDataProvider(data: data),
          let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

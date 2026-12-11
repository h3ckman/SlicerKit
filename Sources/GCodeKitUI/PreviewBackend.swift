// SPDX-License-Identifier: MPL-2.0
import GCodeKit
import OSLog
import SwiftUI

@_spi(Benchmarks)
extension GCodePreview {
    /// Which GPU renderer draws G-code previews.
    ///
    /// ``metal`` is GCodeKitUI's own Metal renderer. ``wgpu`` is SlicerKit's shared renderer
    /// on wgpu (`gpu/` in the repository), the same one Android and the web use; it draws
    /// through Metal here. The two draw the same picture from the same 28 bytes a move. Until
    /// the wgpu renderer matches the Metal one on the preview benchmarks, it's opt-in, and
    /// only present when the package was built with its binary.
    public enum Renderer: String, Sendable, CaseIterable {
        case metal
        case wgpu

        /// Whether this renderer can draw on this device, in this build.
        public var isAvailable: Bool {
            switch self {
            case .metal: PreviewGPU.shared != nil
            case .wgpu:
                #if canImport(ViewportKitRenderFFI)
                WGPUContext.shared != nil
                #else
                false
                #endif
            }
        }

        /// The GPU and API the renderer uses, such as "Apple M3 Max (Metal)"; nil when it's
        /// unavailable.
        public var deviceDescription: String? {
            switch self {
            case .metal: PreviewGPU.shared.map { "\($0.device.name) (Metal)" }
            case .wgpu:
                #if canImport(ViewportKitRenderFFI)
                WGPUContext.shared?.description
                #else
                nil
                #endif
            }
        }

        /// The renderer that draws when this one is asked for: itself, or Metal when it's
        /// unavailable.
        var effective: Renderer {
            self == .wgpu && !isAvailable ? .metal : self
        }
    }
}

extension Logger {
    static let preview = Logger(subsystem: "SlicerKit", category: "GCodePreview")
}

/// A document's GPU buffers in one of the renderers, made once off the main actor.
enum LoadedScene: @unchecked Sendable {
    case metal(GPUScene)
    #if canImport(ViewportKitRenderFFI)
    case wgpu(WGPUScene)
    #endif

    /// Uploads `document` for `renderer`; nil when the GPU refuses it.
    static func load(_ document: GCodeDocument, renderer: GCodePreview.Renderer) -> LoadedScene? {
        let scene = PreviewScene(document: document)
        switch renderer {
        case .metal:
            return PreviewGPU.shared.flatMap { GPUScene(scene: scene, gpu: $0) }.map(LoadedScene.metal)
        case .wgpu:
            #if canImport(ViewportKitRenderFFI)
            guard let context = WGPUContext.shared else { return nil }
            do {
                return .wgpu(try WGPUScene(scene: scene, context: context))
            } catch {
                Logger.preview.error("The wgpu renderer couldn't load the toolpath: \(error)")
                return nil
            }
            #else
            return nil
            #endif
        }
    }

    var scene: PreviewScene {
        switch self {
        case .metal(let loaded): loaded.scene
        #if canImport(ViewportKitRenderFFI)
        case .wgpu(let loaded): loaded.scene
        #endif
        }
    }

    var renderer: GCodePreview.Renderer {
        switch self {
        case .metal: .metal
        #if canImport(ViewportKitRenderFFI)
        case .wgpu: .wgpu
        #endif
        }
    }

    /// Bytes on the GPU for this document.
    var gpuBytes: Int {
        switch self {
        case .metal(let loaded): loaded.gpuBytes
        #if canImport(ViewportKitRenderFFI)
        case .wgpu(let loaded): loaded.gpuBytes
        #endif
        }
    }

    @MainActor
    func makeRenderer() -> any CanvasRenderer {
        switch self {
        case .metal: PreviewRenderer(gpu: PreviewGPU.shared!)
        #if canImport(ViewportKitRenderFFI)
        case .wgpu(let loaded): WGPUPreviewRenderer(context: loaded.context)
        #endif
        }
    }
}

struct RendererKey: EnvironmentKey {
    static let defaultValue = GCodePreview.Renderer.metal
}

extension EnvironmentValues {
    var gcodePreviewRenderer: GCodePreview.Renderer {
        get { self[RendererKey.self] }
        set { self[RendererKey.self] = newValue }
    }
}

@_spi(Benchmarks)
extension View {
    /// Picks the renderer of G-code previews in this view. Metal is the default; a renderer
    /// that's unavailable falls back to Metal.
    public func gcodePreviewRenderer(_ renderer: GCodePreview.Renderer) -> some View {
        environment(\.gcodePreviewRenderer, renderer)
    }
}

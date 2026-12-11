// SPDX-License-Identifier: MPL-2.0
#if canImport(ViewportKitRenderFFI)
import Foundation
import GCodeKit
@testable import GCodeKitUI
import Metal
import simd
import ViewportKitRenderFFI
import Testing

@Suite("wgpu renderer")
@MainActor
struct WGPURendererTests {
    @Test("ViewportKit's G-code records match GCodeKitUI's: 28 bytes a move, the palette, the state")
    func layouts() {
        #expect(MemoryLayout<VKRGCodeSegment>.size == MemoryLayout<GPUSegment>.stride)
        #expect(MemoryLayout<VKRGCodeSegment>.size + MemoryLayout<Toolpath.Point>.stride == 28)
        #expect(MemoryLayout<VKRGCodePalette>.size == 4752)
        #expect(MemoryLayout<VKRGCodeState>.size == 48)
        #expect(MemoryLayout<VKRFrame>.size == 144)
    }

    @Test("A frame carries the Metal renderer's camera, move range, marker, and coloring")
    func frameInputs() {
        let document = squareTower()
        let scene = PreviewScene(document: document)
        var frame = FrameState()
        frame.visibleMoves = 3..<9
        frame.currentMove = 8
        frame.coloring = .speed
        frame.showsTravelMoves = true
        let camera = GCodePreview.Camera(target: SIMD3(20, 20, 0.4), yaw: 0.6, pitch: 0.5, distance: 70)
        let size = CGSize(width: 300, height: 200)
        let state = VKRGCodeState(scene: scene, frame: frame, camera: camera, size: size)
        #expect(state.first_move == 3 && state.move_count == 6)
        #expect(state.coloring == VKR_GCODE_COLORING_SPEED && state.show_travel == 1)
        #expect(state.range_min == 30 && state.range_max == 100)
        let input = VKRFrame(scene: scene, camera: camera, size: size, background: SIMD4(0.1, 0.2, 0.3, 1))
        let expected = FrameCamera(scene: scene, camera: camera, size: size)
        let view = withUnsafeBytes(of: input.view) { $0.load(as: simd_float4x4.self) }
        let projection = withUnsafeBytes(of: input.projection) { $0.load(as: simd_float4x4.self) }
        #expect(view == expected.view && projection == expected.projection)
        #expect(input.background == (0.1, 0.2, 0.3, 1))
        let tip = document.toolpath.points[9]
        #expect(state.marker.0 == tip.x && state.marker.1 == tip.y && state.marker.2 == tip.z && state.marker.3 > 0)

        var colors = testColors(scene)
        colors.features[2] = SIMD4(0.25, 0.5, 0.75, 1)
        var visible = [UInt8](repeating: 1, count: 256)
        visible[7] = 0
        let palette = VKRGCodePalette(colors: colors, visibleFeatures: visible)
        #expect(palette.features.2 == (0.25, 0.5, 0.75, 1))
        #expect(palette.visible.7 == 0 && palette.visible.6 == 1)
        #expect(palette.background == (0.02, 0.02, 0.025, 1))
    }

    @Test("Draws the same picture as the Metal renderer",
          .enabled(if: PreviewGPU.shared != nil && WGPUContext.shared != nil, "needs Metal and a wgpu device"))
    func parity() throws {
        let size = 192
        let document = squareTower(layers: 8)
        let scene = PreviewScene(document: document)
        let metal = try #require(MetalOffscreen(scene: scene, size: size))
        let wgpu = try WGPUOffscreen(scene: scene, size: size)
        #expect(wgpu.gpuBytes == metal.gpuBytes, "the same 28 bytes a move, and the same grid")

        let oblique = GCodePreview.Camera(target: SIMD3(20, 20, 0.8), yaw: 0.6, pitch: 0.5, distance: 45)
        var base = FrameState()
        base.visibleMoves = 0..<document.moves.count
        base.colors = testColors(scene)
        var speed = base
        speed.coloring = .speed
        speed.showsTravelMoves = true
        var scrubbed = base
        scrubbed.visibleMoves = 0..<(document.layers[4].moveRange.lowerBound + 4)
        scrubbed.currentMove = scrubbed.visibleMoves.upperBound - 1
        scrubbed.coloring = .fanSpeed
        var hidden = base
        hidden.visibleFeatures[1] = 0
        let cases: [(String, FrameState, GCodePreview.Camera?)] = [
            ("home", base, nil),
            ("oblique", base, oblique),
            ("speed-travel", speed, oblique),
            ("scrubbed-marker", scrubbed, oblique),
            ("hidden-feature", hidden, oblique),
            ("top", base, oblique.facing(.top)),
        ]
        let snapshots = ProcessInfo.processInfo.environment["SK_SNAPSHOT_DIR"].map(URL.init(fileURLWithPath:))
        if let snapshots { try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true) }
        for (name, frame, camera) in cases {
            metal.draw(frame, camera: camera)
            wgpu.draw(frame, camera: camera)
            let a = try metal.pixels(), b = try wgpu.pixels()
            let difference = ImageDifference(a, b)
            print("parity \(name): \(difference)")
            if let snapshots {
                writePNG(a, size: size, to: snapshots.appendingPathComponent("\(name)-metal.png"))
                writePNG(b, size: size, to: snapshots.appendingPathComponent("\(name)-wgpu.png"))
            }
            // Edges rasterize a little differently across the two MSAA resolves; the
            // picture must not.
            #expect(difference.mean < 2, "\(name): \(difference)")
            #expect(difference.differingFraction < 0.02, "\(name): \(difference)")
        }
    }
}
#endif

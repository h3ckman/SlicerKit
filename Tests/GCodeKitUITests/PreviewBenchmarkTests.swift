// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit
@_spi(Benchmarks) @testable import GCodeKitUI
import Testing

/// The preview benchmarks of `docs/benchmarks.md`, offscreen, for both renderers on the same
/// machine: first frame, scrubbing a layer per frame, orbiting with every layer showing, and
/// GPU memory. Each frame is waited for, so a frame's time is its CPU and GPU time together.
///
/// Off by default (it takes a while): `SK_PREVIEW_BENCHMARK=16` runs the 16-mini plate
/// (any number of copies of the sample's mini works), and `SK_BENCHMARK_RESULTS=<folder>`
/// keeps a JSON result per renderer.
@Suite("Preview benchmark")
@MainActor
struct PreviewBenchmarkTests {
    nonisolated static let copies = ProcessInfo.processInfo.environment["SK_PREVIEW_BENCHMARK"].flatMap(Int.init)

    @Test("Metal and wgpu on the same plate", .enabled(if: copies != nil && PreviewGPU.shared != nil))
    func compare() throws {
        let copies = try #require(Self.copies)
        let clock = ContinuousClock()
        let text = try Self.plate(copies: copies)
        let parseStart = clock.now
        let document = GCodeDocument(data: text)
        let parse = clock.now - parseStart
        print("BENCHMARK plate: \(copies) minis, \(document.moves.count) moves, \(document.layers.count) layers, \(text.count) bytes, parsed in \(parse)")

        var renderers: [(String, () throws -> any OffscreenRenderer)] = [
            ("Metal", { try #require(MetalOffscreen(scene: PreviewScene(document: document), size: Self.size)) }),
        ]
        #if canImport(ViewportKitRenderFFI)
        if WGPUContext.shared != nil {
            renderers.append(("wgpu", { try WGPUOffscreen(scene: PreviewScene(document: document), size: Self.size) }))
        }
        #endif
        for (name, make) in renderers {
            let result = try Self.measure(name: name, document: document, make: make)
            print("BENCHMARK \(result.summary)")
            if let folder = ProcessInfo.processInfo.environment["SK_BENCHMARK_RESULTS"] {
                let url = URL(fileURLWithPath: folder).appendingPathComponent("preview-\(name.lowercased())-\(copies).json")
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(result).write(to: url)
            }
        }
    }

    /// A square drawable about the size of a phone's: the frame's pixel count is what matters.
    static let size = 1800

    struct Result: Codable {
        var date = Date.now.formatted(.iso8601)
        var renderer: String
        var device: String
        var moves: Int
        var pixels: Int
        var firstFrameMilliseconds: Double
        var gpuBytes: Int
        var scrub: Stats
        var orbit: Stats

        struct Stats: Codable {
            var frames: Int
            var medianMilliseconds: Double
            var p95Milliseconds: Double
        }

        var summary: String {
            func ms(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
            return "\(renderer) on \(device): first frame \(ms(firstFrameMilliseconds)) ms, GPU buffers \(gpuBytes / 1_000_000) MB, "
                + "scrub \(ms(scrub.medianMilliseconds)) / \(ms(scrub.p95Milliseconds)) ms, "
                + "orbit \(ms(orbit.medianMilliseconds)) / \(ms(orbit.p95Milliseconds)) ms (median / p95)"
        }
    }

    static func measure(name: String, document: GCodeDocument, make: () throws -> any OffscreenRenderer) throws -> Result {
        let clock = ContinuousClock()
        func milliseconds(_ duration: Duration) -> Double {
            Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        }
        func stats(_ times: [Double]) -> Result.Stats {
            let sorted = times.sorted()
            return Result.Stats(frames: sorted.count, medianMilliseconds: sorted[sorted.count / 2],
                                p95Milliseconds: sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))])
        }

        // First frame: the scene (columns and GPU buffers) and one finished frame.
        let start = clock.now
        let renderer = try make()
        let scene = PreviewScene(document: document)
        var frame = FrameState()
        frame.colors = testColors(scene)
        frame.visibleMoves = 0..<scene.moveCount
        renderer.draw(frame, camera: nil)
        let firstFrame = milliseconds(clock.now - start)

        // Scrub the top layer down and up, one layer per frame.
        let count = scene.layers.count
        var scrub: [Double] = []
        for step in 0..<240 {
            let phase = step % (2 * count)
            let top = phase < count ? count - 1 - phase : phase - count
            frame.visibleMoves = scene.visibleMoves(layers: 0...max(top, 0), move: nil)
            let t = clock.now
            renderer.draw(frame, camera: nil)
            scrub.append(milliseconds(clock.now - t))
        }

        // Orbit with every layer showing.
        frame.visibleMoves = 0..<scene.moveCount
        var camera = GCodePreview.Camera.fitting(scene.bounds, aspectRatio: 1)
        var orbit: [Double] = []
        for _ in 0..<120 {
            camera.yaw += 0.03
            let t = clock.now
            renderer.draw(frame, camera: camera)
            orbit.append(milliseconds(clock.now - t))
        }
        let device = GCodePreview.Renderer(rawValue: name.lowercased())?.deviceDescription ?? "?"
        return Result(renderer: name, device: device, moves: scene.moveCount, pixels: size * size, firstFrameMilliseconds: firstFrame,
                      gpuBytes: renderer.gpuBytes, scrub: stats(scrub), orbit: stats(orbit))
    }

    /// The sample's benchmark plate: copies of its mini in a grid on the bed, layer by layer
    /// (as `Examples/SlicingModels`' Preview Benchmark writes it).
    static func plate(copies: Int) throws -> Data {
        let mini = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/SlicingModels/SlicingModels/Resources/Mini.gcode")
        let document = GCodeDocument(data: try Data(contentsOf: mini))
        let columns = Int(Double(copies).squareRoot().rounded(.up))
        let spacing: Float = 210 / Float(columns)
        let center = SIMD2<Float>(110, 110)
        var text = "; generated by SlicerKit's preview benchmark from OrcaSlicer 2.5.3 output\nM83\n"
        text.reserveCapacity(document.moves.count * copies * 30)
        for layer in document.layers {
            text += ";LAYER_CHANGE\n;Z:\(layer.z)\n;HEIGHT:\(layer.height)\n"
            for copy in 0..<copies {
                let offset = SIMD2(Float(copy % columns) + 0.5, Float(copy / columns) + 0.5) * spacing + 5 - center
                var feature = GCodeDocument.Feature.unknown
                var width: Float = -1
                for move in layer.moves where move.kind != .retraction {
                    if move.kind == .extrusion, move.feature != feature {
                        feature = move.feature
                        text += ";TYPE:\(feature.rawValue)\n"
                    }
                    if move.kind == .extrusion, move.width != width {
                        width = move.width
                        text += ";WIDTH:\(width)\n"
                    }
                    let x = move.end.x + offset.x, y = move.end.y + offset.y
                    let f = Int(move.feedRate ?? 3000)
                    if move.kind == .extrusion {
                        text += "G1 X\(x) Y\(y) Z\(move.end.z) E\(move.extrusion) F\(f)\n"
                    } else {
                        text += "G0 X\(x) Y\(y) Z\(move.end.z) F\(f)\n"
                    }
                }
            }
        }
        return Data(text.utf8)
    }
}

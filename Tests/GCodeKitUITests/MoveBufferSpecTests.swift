// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit
@testable import GCodeKitUI
import Testing

/// GCodeKit's move buffer against ViewportKit's spec ("The G-code move buffer"): the vectors
/// in `Fixtures/viewportkit-gcode-moves.json` are a copy of ViewportKit's
/// `spec/gcode/moves.json`, which the GPU workflow checks against ViewportKit's.
@Suite("Move buffer spec")
struct MoveBufferSpecTests {
    struct Vectors: Decodable {
        struct Case: Decodable {
            struct Move: Decodable {
                var start: [Float], end: [Float]
                var kind: UInt8, feature: UInt8, tool: UInt8, fan: UInt8
                var width: Float, height: Float, speed: Float
            }
            struct Bytes: Decodable { var points: String, segment: String }
            struct Values: Decodable { var speed: Float, fan: Float, height: Float, width: Float, flow: Float }
            var name: String
            var move: Move
            var bytes: Bytes
            var draws: String
            var values: Values?
        }
        var cases: [Case]
    }

    static func vectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/viewportkit-gcode-moves.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    static func hex<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { $0.map { String(format: "%02x", $0) }.joined() }
    }

    @Test("Each move packs to the spec's 28 bytes and reads the spec's colour values")
    func vectors() throws {
        let vectors = try Self.vectors()
        #expect(vectors.cases.count >= 10)
        for c in vectors.cases {
            let m = c.move
            let start = Toolpath.Point(x: m.start[0], y: m.start[1], z: m.start[2])
            let end = Toolpath.Point(x: m.end[0], y: m.end[1], z: m.end[2])
            let toolpath = Toolpath(
                points: [start, end], kinds: [m.kind], features: [m.feature], featureTable: [], widths: [m.width],
                heights: [m.height], feedRates: [m.speed * 60], extrusions: [0], fanSpeeds: [m.fan], tools: [m.tool],
                lines: [1])
            let segment = GPUSegment(toolpath, at: 0)
            #expect(MemoryLayout<GPUSegment>.stride == 16 && MemoryLayout<Toolpath.Point>.stride == 12)
            #expect(Self.hex(segment) == c.bytes.segment, "\(c.name): segment")
            #expect(toolpath.points.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } == c.bytes.points,
                    "\(c.name): points")
            if let values = c.values {
                func close(_ a: Float, _ b: Float) -> Bool { abs(a - b) <= 1e-5 * max(abs(a), abs(b), 1) }
                #expect(close(segment.speed, values.speed), "\(c.name): speed")
                #expect(close(Float(segment.fan) / 255, values.fan), "\(c.name): fan")
                #expect(close(PreviewScene.flow(segment), values.flow), "\(c.name): flow \(PreviewScene.flow(segment))")
            }
        }
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import Testing

private struct Ball: Sendable {
    var size: Double
    /// From pole to pole; there are twice as many columns around it.
    var rings: Int
    var overrides: [SettingKey: String] = [:]
    var measured: Double
}

/// The memory a slice is said to need, against what slices really took: the app's footprint at its
/// highest, on a Mac with six threads (docs/engines/prusa-build-notes.md has the table). Too low, and iOS
/// ends the app halfway through a slice. Far too high, and an app refuses a print that fits.
@Suite("Memory for a slice with PrusaSlicer")
struct PrusaMemoryTests {
    private func estimate(_ model: Plate.Model, _ overrides: [SettingKey: String] = [:]) async throws -> Double {
        var configuration = try await Prusa.configuration(Prusa.coreOne())
        configuration.overrides = overrides
        let session = try SlicingSession(engine: Prusa.engine, plate: Plate(models: [model]), configuration: configuration)
        let estimate = try await session.estimate()
        #expect(estimate.isFromEngine)
        return Double(estimate.peakMemory) / 1_048_576
    }

    /// A ball with bumps, `rings` from pole to pole.
    private func ball(_ size: Double, rings: Int) -> Plate.Model {
        let columns = 2 * rings, radius = size / 2
        var vertices: [SIMD3<Float>] = [[0, 0, Float(-radius)]], indices: [UInt32] = []
        for ring in 1..<rings {
            for column in 0..<columns {
                let down = Double.pi * Double(ring) / Double(rings), around = 2 * Double.pi * Double(column) / Double(columns)
                let r = radius * (1 + 0.03 * sin(9 * down) * sin(8 * around))
                vertices.append([Float(r * sin(down) * cos(around)), Float(r * sin(down) * sin(around)), Float(-r * cos(down))])
            }
        }
        vertices.append([0, 0, Float(radius)])
        let top = UInt32(vertices.count - 1)
        func index(_ ring: Int, _ column: Int) -> UInt32 { UInt32(1 + (ring - 1) * columns + column % columns) }
        for column in 0..<columns {
            indices += [0, index(1, column + 1), index(1, column), top, index(rings - 1, column), index(rings - 1, column + 1)]
            for ring in 1..<(rings - 1) {
                indices += [index(ring, column), index(ring, column + 1), index(ring + 1, column + 1)]
                indices += [index(ring, column), index(ring + 1, column + 1), index(ring + 1, column)]
            }
        }
        return Plate.Model(mesh: Plate.Mesh(vertices: vertices, indices: indices), name: "ball")
    }

    @Test("The estimate is what a slice takes, or up to twice as much", arguments: [
        Ball(size: 100, rings: 12, measured: 259), Ball(size: 100, rings: 40, measured: 435), Ball(size: 50, rings: 40, measured: 219),
        Ball(size: 100, rings: 200, measured: 633), Ball(size: 150, rings: 200, measured: 1117),
        Ball(size: 100, rings: 200, overrides: ["layer_height": "0.1"], measured: 1037),
        Ball(size: 100, rings: 200, overrides: ["support_material": "everywhere", "support_material_style": "organic"], measured: 845),
    ])
    fileprivate func balls(_ slice: Ball) async throws {
        let estimate = try await estimate(ball(slice.size, rings: slice.rings), slice.overrides)
        #expect(estimate >= slice.measured && estimate <= 2 * slice.measured, "\(estimate) MB for a slice that takes \(slice.measured)")
    }

    @Test("A part with a shell that's inside out needs as much as one that's right")
    func insideOut() async throws {
        let left = Prusa.box([0, 0, 0], [60, 60, 60]), right = Prusa.box([80, 0, 0], [140, 60, 60])
        func estimate(turned: Bool) async throws -> Double {
            let shift = UInt32(left.vertices.count)
            var second = right.indices.map { $0 + shift }
            if turned { for face in stride(from: 0, to: second.count, by: 3) { second.swapAt(face, face + 1) } }
            let mesh = Plate.Mesh(vertices: left.vertices + right.vertices, indices: left.indices + second)
            return try await self.estimate(Plate.Model(mesh: mesh, name: "pair"))
        }
        let whole = try await estimate(turned: false), turned = try await estimate(turned: true)
        #expect(abs(turned - whole) < 1, "\(turned) MB, and \(whole) MB when both face out")
    }

    @Test("Flat sides take little, whatever the size", arguments: [(50, 121.0), (100, 161), (200, 308)])
    func cubes(size: Float, measured: Double) async throws {
        let estimate = try await estimate(Prusa.cube(size))
        #expect(estimate >= measured && estimate <= 2 * measured, "\(estimate) MB for a slice that takes \(measured)")
    }
}

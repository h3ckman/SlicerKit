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

/// A square top on a thin leg: a small part that needs large supports.
private struct Table: Sendable {
    var width: Float
    var height: Float
    var copies = 1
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

    /// A square top, 2.5 mm thick, on a leg that ends 2 mm below its upper side.
    private func table(width: Float, height: Float) -> Plate.Mesh {
        let half = width / 2
        let leg = Prusa.box([-3, -3, 0], [3, 3, height]), top = Prusa.box([-half, -half, height - 0.5], [half, half, height + 2])
        let shift = UInt32(leg.vertices.count)
        return Plate.Mesh(vertices: leg.vertices + top.vertices, indices: leg.indices + top.indices.map { $0 + shift })
    }

    @Test("Large organic supports under a small part", arguments: [
        Table(width: 40, height: 30, measured: 209), Table(width: 40, height: 120, measured: 249), Table(width: 80, height: 60, measured: 602),
        Table(width: 80, height: 120, measured: 640), Table(width: 120, height: 60, measured: 1180), Table(width: 180, height: 200, measured: 2610),
        Table(width: 60, height: 60, copies: 6, measured: 1327),
        Table(width: 80, height: 60, overrides: ["layer_height": "0.1"], measured: 1149),
        Table(width: 80, height: 60, overrides: ["layer_height": "0.3"], measured: 406),
    ])
    fileprivate func tables(_ slice: Table) async throws {
        var overrides = slice.overrides
        overrides["support_material"] = "everywhere"
        overrides["support_material_style"] = "organic"
        let estimate = try await estimate(Plate.Model(mesh: table(width: slice.width, height: slice.height), name: "table", copies: slice.copies), overrides)
        #expect(estimate >= slice.measured && estimate <= 2 * slice.measured, "\(estimate) MB for a slice that takes \(slice.measured)")
    }

    @Test("A part, its mirror image and its inside-out copy need the same, with supports too", arguments: ["cube", "table"])
    func mirrored(shape: String) async throws {
        let mesh = shape == "cube" ? Prusa.box([-50, -50, 0], [50, 50, 100]) : table(width: 80, height: 60)
        var turned = mesh.indices
        for face in stride(from: 0, to: turned.count, by: 3) { turned.swapAt(face, face + 1) }
        let supports: [SettingKey: String] = ["support_material": "everywhere", "support_material_style": "organic"]
        let mirror = Plate.Transform(scale: [-1, 1, 1])
        let part = try await estimate(Plate.Model(mesh: mesh, name: shape, transform: .identity), supports)
        for (what, copy) in [("mirrored", Plate.Model(mesh: mesh, name: shape, transform: mirror)),
                             ("inside out", Plate.Model(mesh: Plate.Mesh(vertices: mesh.vertices, indices: turned), name: shape)),
                             ("both", Plate.Model(mesh: Plate.Mesh(vertices: mesh.vertices, indices: turned), name: shape, transform: mirror))] {
            let other = try await estimate(copy, supports)
            #expect(abs(other - part) < 1, "\(what): \(other) MB, and \(part) MB as it is")
        }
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

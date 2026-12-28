// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import Testing

/// A part that was sliced to see what it takes.
private struct Slice: Sendable, CustomTestStringConvertible {
    enum Shape {
        /// `rings` from pole to pole and twice as many columns around, with wide, flat bumps.
        case ball(rings: Int)
        /// The same with noise of up to 0.2 mm on every point, as on a 3D scan.
        case scan(rings: Int)
        case cube
        /// A square top on a thin leg: a small part that needs large supports.
        case table(height: Float)
    }

    var shape: Shape
    var size: Double
    var copies = 1
    var overrides: [SettingKey: String] = [:]
    /// Megabytes that the slice took.
    var takes: Double

    init(_ shape: Shape, _ size: Double, copies: Int = 1, _ overrides: [SettingKey: String] = [:], takes: Double) {
        (self.shape, self.size, self.copies, self.overrides, self.takes) = (shape, size, copies, overrides, takes)
    }

    var testDescription: String {
        "\(copies) × \(shape), \(size) mm \(overrides.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))"
    }
}

private let organic: [SettingKey: String] = ["support_material": "everywhere", "support_material_style": "organic"]

/// The slices of the table in docs/engines/prusa-build-notes.md, with its numbers.
private let measured: [Slice] = [
    Slice(.ball(rings: 40), 20, takes: 107), Slice(.ball(rings: 40), 50, takes: 218), Slice(.ball(rings: 200), 50, takes: 325),
    Slice(.ball(rings: 500), 50, takes: 714), Slice(.ball(rings: 12), 100, takes: 260), Slice(.ball(rings: 40), 100, takes: 427),
    Slice(.ball(rings: 40), 100, ["perimeters": "6"], takes: 624), Slice(.ball(rings: 200), 100, takes: 616),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.1"], takes: 1089), Slice(.ball(rings: 200), 150, takes: 1105),
    Slice(.ball(rings: 40), 60, copies: 9, takes: 1150),
    Slice(.cube, 50, takes: 83), Slice(.cube, 100, takes: 125), Slice(.cube, 200, takes: 281),
    // Infill patterns
    Slice(.cube, 100, ["fill_pattern": "line"], takes: 124), Slice(.cube, 100, ["fill_pattern": "cubic"], takes: 128),
    Slice(.cube, 100, ["fill_pattern": "triangles"], takes: 128), Slice(.cube, 100, ["fill_pattern": "concentric"], takes: 125),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric"], takes: 873),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric", "fill_density": "60%"], takes: 2050),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "5%"], takes: 97),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "60%"], takes: 1699),
    Slice(.cube, 100, ["fill_pattern": "honeycomb"], takes: 537), Slice(.cube, 150, ["fill_pattern": "honeycomb"], takes: 1766),
    Slice(.cube, 200, ["fill_pattern": "honeycomb"], takes: 3629),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "5%"], takes: 142),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "60%"], takes: 1668),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "layer_height": "0.1"], takes: 645),
    Slice(.cube, 100, ["fill_pattern": "gyroid"], takes: 1652), Slice(.cube, 150, ["fill_pattern": "gyroid"], takes: 4687),
    Slice(.cube, 200, ["fill_pattern": "gyroid"], takes: 8906),
    Slice(.ball(rings: 40), 60, copies: 9, ["fill_pattern": "gyroid"], takes: 2055),
    Slice(.cube, 100, ["fill_pattern": "3dhoneycomb"], takes: 897), Slice(.cube, 100, ["fill_pattern": "hilbertcurve"], takes: 483),
    Slice(.cube, 100, ["fill_pattern": "archimedeanchords"], takes: 593),
    Slice(.cube, 100, ["fill_pattern": "octagramspiral"], takes: 197),
    Slice(.cube, 200, ["fill_pattern": "3dhoneycomb"], takes: 5323), Slice(.cube, 200, ["fill_pattern": "hilbertcurve"], takes: 3186),
    Slice(.cube, 200, ["fill_pattern": "archimedeanchords"], takes: 2873),
    Slice(.cube, 200, ["fill_pattern": "octagramspiral"], takes: 534),
    // Fine texture
    Slice(.scan(rings: 300), 40, takes: 612), Slice(.scan(rings: 200), 60, takes: 613), Slice(.scan(rings: 400), 60, takes: 1068),
    Slice(.scan(rings: 200), 60, ["perimeters": "6"], takes: 809), Slice(.scan(rings: 200), 60, ["fill_pattern": "gyroid"], takes: 750),
    Slice(.scan(rings: 260), 100, takes: 1449), Slice(.scan(rings: 400), 100, takes: 1847),
    Slice(.scan(rings: 400), 100, ["layer_height": "0.1"], takes: 3097),
    // Supports
    Slice(.ball(rings: 200), 100, organic, takes: 749), Slice(.ball(rings: 100), 150, organic, takes: 1262),
    Slice(.ball(rings: 40), 60, copies: 9, organic, takes: 1255),
    Slice(.table(height: 30), 40, organic, takes: 211), Slice(.table(height: 120), 40, organic, takes: 255),
    Slice(.table(height: 60), 80, organic, takes: 602), Slice(.table(height: 120), 80, organic, takes: 640),
    Slice(.table(height: 60), 120, organic, takes: 1039), Slice(.table(height: 200), 180, organic, takes: 2595),
    Slice(.table(height: 60), 60, copies: 6, organic, takes: 1662),
    Slice(.table(height: 60), 80, organic.merging(["layer_height": "0.1"]) { $1 }, takes: 1168),
    Slice(.table(height: 60), 80, organic.merging(["layer_height": "0.3"]) { $1 }, takes: 416),
    Slice(.table(height: 60), 80, ["support_material": "everywhere", "support_material_style": "snug"], takes: 93),
]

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

    private func mesh(_ slice: Slice) -> Plate.Mesh {
        switch slice.shape {
        case .ball(let rings): ball(slice.size, rings: rings)
        case .scan(let rings): ball(slice.size, rings: rings, noise: 0.2)
        case .cube: Prusa.box([0, 0, 0], SIMD3(repeating: Float(slice.size)))
        case .table(let height): table(width: Float(slice.size), height: height)
        }
    }

    private func ball(_ size: Double, rings: Int, noise: Double = 0) -> Plate.Mesh {
        var random: UInt32 = 1
        let columns = 2 * rings, radius = size / 2
        var vertices: [SIMD3<Float>] = [[0, 0, Float(-radius)]], indices: [UInt32] = []
        for ring in 1..<rings {
            for column in 0..<columns {
                let down = Double.pi * Double(ring) / Double(rings), around = 2 * Double.pi * Double(column) / Double(columns)
                random = random &* 1_664_525 &+ 1_013_904_223
                let r = radius * (1 + 0.03 * sin(9 * down) * sin(8 * around)) + noise * (Double((random >> 8) % 2001) / 1000 - 1)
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
        return Plate.Mesh(vertices: vertices, indices: indices)
    }

    /// Below 300 MB no phone refuses a plate, so there it may be more than twice as much.
    @Test("The estimate is what a slice takes, or up to twice as much", arguments: measured)
    fileprivate func slices(_ slice: Slice) async throws {
        let estimate = try await estimate(Plate.Model(mesh: mesh(slice), name: "part", copies: slice.copies), slice.overrides)
        #expect(estimate >= slice.takes && estimate <= max(300, 2 * slice.takes), "\(Int(estimate)) MB for a slice that takes \(Int(slice.takes))")
    }

    /// A square top, 2.5 mm thick, on a leg that ends 2 mm below its upper side.
    private func table(width: Float, height: Float) -> Plate.Mesh {
        let half = width / 2
        let leg = Prusa.box([-3, -3, 0], [3, 3, height]), top = Prusa.box([-half, -half, height - 0.5], [half, half, height + 2])
        let shift = UInt32(leg.vertices.count)
        return Plate.Mesh(vertices: leg.vertices + top.vertices, indices: leg.indices + top.indices.map { $0 + shift })
    }

    @Test("A part, its mirror image and its inside-out copy need the same, with supports too", arguments: ["cube", "table"])
    func mirrored(shape: String) async throws {
        let mesh = shape == "cube" ? Prusa.box([-50, -50, 0], [50, 50, 100]) : table(width: 80, height: 60)
        var turned = mesh.indices
        for face in stride(from: 0, to: turned.count, by: 3) { turned.swapAt(face, face + 1) }
        let mirror = Plate.Transform(scale: [-1, 1, 1])
        let part = try await estimate(Plate.Model(mesh: mesh, name: shape, transform: .identity), organic)
        for (what, copy) in [("mirrored", Plate.Model(mesh: mesh, name: shape, transform: mirror)),
                             ("inside out", Plate.Model(mesh: Plate.Mesh(vertices: mesh.vertices, indices: turned), name: shape)),
                             ("both", Plate.Model(mesh: Plate.Mesh(vertices: mesh.vertices, indices: turned), name: shape, transform: mirror))] {
            let other = try await estimate(copy, organic)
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
}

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
private let snug: [SettingKey: String] = ["support_material": "everywhere", "support_material_style": "snug"]
/// A scarf seam along whole walls, the inner ones too.
private let scarf: [SettingKey: String] = [
    "scarf_seam_placement": "everywhere", "scarf_seam_on_inner_perimeters": "1", "scarf_seam_entire_loop": "1", "scarf_seam_only_on_smooth": "0",
]
private let ironed: [SettingKey: String] = ["ironing": "1", "ironing_type": "solid"]
private let hilbert: [SettingKey: String] = ["top_fill_pattern": "hilbertcurve", "bottom_fill_pattern": "hilbertcurve"]

private func + (settings: [SettingKey: String], more: [SettingKey: String]) -> [SettingKey: String] {
    settings.merging(more) { $1 }
}

/// The slices of the table in docs/engines/prusa-build-notes.md, with its numbers: the highest of
/// each slice's runs.
private let measured: [Slice] = [
    Slice(.ball(rings: 40), 20, takes: 107), Slice(.ball(rings: 40), 50, takes: 219), Slice(.ball(rings: 200), 50, takes: 331),
    Slice(.ball(rings: 500), 50, takes: 714), Slice(.ball(rings: 12), 100, takes: 260), Slice(.ball(rings: 40), 100, takes: 435),
    Slice(.ball(rings: 40), 100, ["perimeters": "6"], takes: 624), Slice(.ball(rings: 200), 100, takes: 668),
    Slice(.ball(rings: 200), 100, ["perimeters": "10"], takes: 1336),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.1"], takes: 1089),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.07", "first_layer_height": "0.2"], takes: 1506),
    Slice(.ball(rings: 200), 150, takes: 1151), Slice(.ball(rings: 40), 60, copies: 9, takes: 1192),
    Slice(.cube, 50, takes: 121), Slice(.cube, 100, takes: 161), Slice(.cube, 200, takes: 308),
    // Infill patterns
    Slice(.cube, 100, ["fill_pattern": "line"], takes: 124), Slice(.cube, 100, ["fill_pattern": "cubic"], takes: 133),
    Slice(.cube, 100, ["fill_pattern": "triangles"], takes: 132), Slice(.cube, 100, ["fill_pattern": "concentric"], takes: 127),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric"], takes: 911),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric", "fill_density": "60%"], takes: 2270),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "5%"], takes: 99),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "60%"], takes: 1710),
    Slice(.cube, 100, ["fill_pattern": "honeycomb"], takes: 537), Slice(.cube, 150, ["fill_pattern": "honeycomb"], takes: 1769),
    Slice(.cube, 200, ["fill_pattern": "honeycomb"], takes: 3629),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "5%"], takes: 142),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "60%"], takes: 1703),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "layer_height": "0.1"], takes: 655),
    Slice(.cube, 100, ["fill_pattern": "gyroid"], takes: 1698), Slice(.cube, 150, ["fill_pattern": "gyroid"], takes: 4687),
    Slice(.cube, 200, ["fill_pattern": "gyroid"], takes: 11036),
    Slice(.ball(rings: 40), 60, copies: 9, ["fill_pattern": "gyroid"], takes: 2066),
    Slice(.cube, 100, ["fill_pattern": "3dhoneycomb"], takes: 897), Slice(.cube, 100, ["fill_pattern": "hilbertcurve"], takes: 505),
    Slice(.cube, 100, ["fill_pattern": "archimedeanchords"], takes: 600),
    Slice(.cube, 20, copies: 40, ["fill_pattern": "archimedeanchords"], takes: 493),
    Slice(.cube, 10, copies: 100, ["fill_pattern": "archimedeanchords", "fill_density": "30%"], takes: 349),
    Slice(.cube, 100, ["fill_pattern": "octagramspiral"], takes: 197),
    Slice(.cube, 200, ["fill_pattern": "3dhoneycomb"], takes: 5323), Slice(.cube, 200, ["fill_pattern": "hilbertcurve"], takes: 3186),
    Slice(.cube, 200, ["fill_pattern": "archimedeanchords"], takes: 2873),
    Slice(.cube, 200, ["fill_pattern": "octagramspiral"], takes: 534),
    // Solid layers, their patterns, and ironing
    Slice(.cube, 200, ["fill_pattern": "rectilinear", "fill_density": "100%"], takes: 969),
    Slice(.cube, 200, ["solid_infill_every_layers": "2"], takes: 552),
    Slice(.ball(rings: 200), 100, ["top_solid_layers": "12", "bottom_solid_layers": "12"], takes: 855),
    Slice(.ball(rings: 200), 150, ["top_solid_layers": "12", "bottom_solid_layers": "12"], takes: 1654),
    Slice(.cube, 100, hilbert, takes: 219), Slice(.cube, 200, hilbert, takes: 575), Slice(.cube, 50, copies: 9, hilbert, takes: 335),
    Slice(.ball(rings: 200), 100, ironed, takes: 1217), Slice(.ball(rings: 200), 150, ironed, takes: 2164),
    Slice(.ball(rings: 40), 60, copies: 9, ironed, takes: 2788),
    Slice(.ball(rings: 200), 100, ironed + ["layer_height": "0.1"], takes: 1881),
    Slice(.ball(rings: 200), 100, ironed + ["ironing_spacing": "0.2"], takes: 887),
    // Fuzzy skin and scarf seams
    Slice(.cube, 100, ["fuzzy_skin": "external"], takes: 354),
    Slice(.cube, 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.4"], takes: 588),
    Slice(.cube, 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.2"], takes: 1034),
    Slice(.cube, 200, ["fuzzy_skin": "external"], takes: 1167),
    Slice(.cube, 60, copies: 4, ["fuzzy_skin": "external", "layer_height": "0.1"], takes: 892),
    Slice(.ball(rings: 200), 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.3"], takes: 936),
    Slice(.scan(rings: 200), 60, ["fuzzy_skin": "external"], takes: 564),
    Slice(.cube, 100, scarf, takes: 348), Slice(.cube, 100, scarf + ["scarf_seam_on_inner_perimeters": "0"], takes: 234),
    Slice(.cube, 100, scarf + ["scarf_seam_max_segment_length": "0.5"], takes: 631), Slice(.cube, 200, scarf, takes: 1409),
    Slice(.cube, 40, copies: 16, scarf + ["scarf_seam_entire_loop": "0"], takes: 256), Slice(.ball(rings: 40), 100, scarf, takes: 600),
    // Fine texture, and outlines that aren't smoothed
    Slice(.scan(rings: 300), 40, takes: 612), Slice(.scan(rings: 200), 60, takes: 613), Slice(.scan(rings: 400), 60, takes: 1093),
    Slice(.scan(rings: 200), 60, ["perimeters": "6"], takes: 851), Slice(.scan(rings: 200), 60, ["fill_pattern": "gyroid"], takes: 751),
    Slice(.scan(rings: 260), 100, takes: 1539), Slice(.scan(rings: 400), 100, takes: 1847),
    Slice(.scan(rings: 400), 100, ["layer_height": "0.1"], takes: 3186),
    Slice(.ball(rings: 40), 100, ["gcode_resolution": "0"], takes: 520), Slice(.ball(rings: 500), 100, ["gcode_resolution": "0"], takes: 1355),
    Slice(.ball(rings: 200), 150, ["gcode_resolution": "0"], takes: 1473), Slice(.scan(rings: 200), 60, ["gcode_resolution": "0"], takes: 909),
    Slice(.scan(rings: 400), 100, ["gcode_resolution": "0"], takes: 3023),
    // Supports
    Slice(.ball(rings: 200), 100, organic, takes: 845), Slice(.ball(rings: 100), 150, organic, takes: 1264),
    Slice(.ball(rings: 40), 60, copies: 9, organic, takes: 1358),
    Slice(.table(height: 30), 40, organic, takes: 211), Slice(.table(height: 120), 40, organic, takes: 255),
    Slice(.table(height: 60), 80, organic, takes: 617), Slice(.table(height: 120), 80, organic, takes: 640),
    Slice(.table(height: 60), 120, organic, takes: 1180), Slice(.table(height: 200), 180, organic, takes: 2629),
    Slice(.table(height: 60), 60, copies: 6, organic, takes: 1662),
    Slice(.table(height: 60), 80, organic + ["layer_height": "0.1"], takes: 1168),
    Slice(.table(height: 60), 80, organic + ["layer_height": "0.3"], takes: 416),
    Slice(.table(height: 60), 100, organic + ["support_tree_angle": "20", "support_tree_angle_slow": "15"], takes: 1203),
    Slice(.table(height: 60), 100, organic + ["support_tree_branch_diameter_double_wall": "1"], takes: 1116),
    Slice(.table(height: 60), 100, organic + ["support_tree_branch_distance": "0.5", "support_tree_top_rate": "60%"], takes: 1085),
    Slice(.table(height: 60), 80, snug, takes: 98), Slice(.table(height: 200), 180, snug, takes: 202),
    Slice(.table(height: 200), 180, snug + ["support_material_style": "grid", "support_material_spacing": "0.5"], takes: 273),
    Slice(.ball(rings: 100), 100, snug, takes: 568), Slice(.ball(rings: 200), 150, snug, takes: 1116),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb"], takes: 280),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb", "layer_height": "0.1"], takes: 295),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb", "support_material_spacing": "1"], takes: 773),
    Slice(.table(height: 200), 180, snug + ["support_material_pattern": "honeycomb"], takes: 2701),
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

    /// Below 300 MB no phone refuses a plate, so there it may be more than 2.25 times as much.
    @Test("The estimate is the most that a slice took, or up to 2.25 times as much", arguments: measured)
    fileprivate func slices(_ slice: Slice) async throws {
        let estimate = try await estimate(Plate.Model(mesh: mesh(slice), name: "part", copies: slice.copies), slice.overrides)
        #expect(estimate >= slice.takes && estimate <= max(300, 2.25 * slice.takes), "\(Int(estimate)) MB for a slice that takes \(Int(slice.takes))")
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

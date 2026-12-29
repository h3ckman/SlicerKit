// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
@testable import SlicerKit
import Testing

/// A part that was sliced to see what it takes.
private struct Slice: Sendable, CustomTestStringConvertible {
    enum Shape {
        /// `rings` from pole to pole and twice as many columns around, with wide, flat bumps.
        case ball(rings: Int)
        /// The same with noise of up to 0.2 mm on every point, as on a 3D scan.
        case scan(rings: Int)
        case cube
        /// Solid, as high as it's wide, with this many sides, like a round part from a CAD app.
        case cylinder(sides: Int)
        /// A square top on a thin leg: a small part that needs large supports.
        case table(height: Float)
        /// A cube that's open at the top, with walls and a floor this thick.
        case box(walls: Float)
        /// A cube with a closed, cube-shaped cavity that leaves walls this thick.
        case chest(walls: Float)
        /// A ball with 40 rings, pressed flat to this height: gentle slopes everywhere.
        case lens(height: Float)
        /// The ball with 40 rings, and a cavity that leaves a wall this thick.
        case hollow(wall: Double)
        /// Two cubes in one mesh, half their size apart. One can be inside out, as in a broken file.
        case pair(isTurned: Bool)
        /// A square panel, this high, with as many small features along each side, or a tenth as many slots along one.
        case panel(Feature, across: Int, height: Float)
        /// The same, standing on an edge, so its holes go through sideways.
        case wall(Feature, across: Int, thickness: Float)
        /// A panel with a wall around it, 2 mm thick and this high, like a housing with a grille.
        case tray(Feature, across: Int, height: Float)
        /// The same upside down, so the pierced floor is on top.
        case lid(Feature, across: Int, height: Float)
        /// Two plates at a right angle, this thick.
        case bracket(thickness: Float)
        /// A square heat sink, this high: a back 10 mm thick, with fins along its whole width that are as
        /// thick as the gaps between them.
        case comb(fins: Int, height: Float)
    }

    /// Squares, posts and slots have four corners, the others 24, which lie on the hexagons' sides.
    enum Feature: String, CustomStringConvertible {
        /// 2 mm wide, all the way through.
        case holes
        /// Holes that are 2 mm squares, as in a grille.
        case squares
        /// 2 mm wide holes, with 4 mm between the end of one and the start of the next.
        case slots
        /// The same with round ends.
        case roundSlots
        /// Holes with six sides, four fifths as wide as there's room for.
        case hexagons
        /// 2 mm wide, on the lower half of the panel.
        case pins
        /// 2 mm squares, on the lower half of the panel.
        case posts
        /// As wide as there's room for, with six arms, on the lower half of the panel.
        case letters

        var description: String { rawValue }

        var isThrough: Bool { [.holes, .squares, .slots, .roundSlots, .hexagons].contains(self) }
    }

    var shape: Shape
    var size: Double
    var copies = 1
    /// The CORE One's, in millimeters.
    var nozzle = 0.4
    var overrides: [SettingKey: String] = [:]
    var threads = 6
    /// Megabytes that the slice took.
    var takes: Double

    init(_ shape: Shape, _ size: Double, copies: Int = 1, nozzle: Double = 0.4, _ overrides: [SettingKey: String] = [:], threads: Int = 6, takes: Double) {
        (self.shape, self.size, self.copies, self.nozzle) = (shape, size, copies, nozzle)
        (self.overrides, self.threads, self.takes) = (overrides, threads, takes)
    }

    var testDescription: String {
        let conditions = (nozzle == 0.4 ? [] : ["nozzle \(nozzle) mm"]) + (threads == 6 ? [] : ["threads: \(threads)"])
        return (["\(copies) × \(shape), \(size) mm"] + conditions + overrides.map { "\($0.key)=\($0.value)" }.sorted()).joined(separator: " ")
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

/// Lines back and forth on tops and bottoms, instead of all in one direction as in the profiles.
private let plainTops: [SettingKey: String] = ["top_fill_pattern": "rectilinear", "bottom_fill_pattern": "rectilinear"]
/// PrusaSlicer turns every outline outward, so holes and cavities are solid in the slice.
private let closed: [SettingKey: String] = ["slicing_mode": "close_holes"]
private let thick: [SettingKey: String] = ["top_solid_layers": "12", "bottom_solid_layers": "12"]
private let narrow = Dictionary(uniqueKeysWithValues: ["infill", "solid_infill", "top_infill", "support_material"].map { (SettingKey(rawValue: "\($0)_extrusion_width"), "0.3") })

private func solid(_ pattern: String) -> [SettingKey: String] { ["fill_density": "100%", "fill_pattern": pattern] }
private func dense(_ pattern: String) -> [SettingKey: String] { ["fill_density": "40%", "fill_pattern": pattern] }

private func + (settings: [SettingKey: String], more: [SettingKey: String]) -> [SettingKey: String] {
    settings.merging(more) { $1 }
}

/// The slices of the tables in docs/engines/prusa-build-notes.md, with their numbers: the highest of
/// each slice's runs.
private let measured: [Slice] = [
    // Small holes, pins and letters
    Slice(.panel(.holes, across: 40, height: 4), 200, takes: 2984), Slice(.panel(.holes, across: 20, height: 4), 200, takes: 691),
    Slice(.panel(.pins, across: 40, height: 8), 200, takes: 994), Slice(.panel(.letters, across: 20, height: 4), 200, takes: 675),
    Slice(.panel(.letters, across: 40, height: 4), 200, takes: 2076), Slice(.panel(.holes, across: 4, height: 4), 20, copies: 64, takes: 734),
    Slice(.panel(.holes, across: 40, height: 4), 200, solid("rectilinear"), takes: 2816),
    Slice(.panel(.holes, across: 40, height: 4), 200, ["perimeters": "4"], takes: 2599),
    Slice(.panel(.holes, across: 40, height: 20), 200, takes: 9683),
    Slice(.panel(.holes, across: 20, height: 10), 100, ["fill_pattern": "gyroid"], takes: 1089),
    Slice(.panel(.holes, across: 20, height: 4), 100, nozzle: 0.25, takes: 1255),
    Slice(.panel(.pins, across: 20, height: 20), 100, ["layer_height": "0.1"], takes: 1119),
    Slice(.panel(.holes, across: 20, height: 5), 200, ironed, takes: 898),
    Slice(.panel(.holes, across: 10, height: 100), 50, takes: 2689), Slice(.scan(rings: 100), 40, copies: 9, takes: 934),
    Slice(.panel(.holes, across: 20, height: 4), 200, ["gcode_resolution": "0"], takes: 724),
    Slice(.panel(.slots, across: 40, height: 4), 200, takes: 462),
    Slice(.panel(.squares, across: 40, height: 4), 200, takes: 3265), Slice(.panel(.squares, across: 30, height: 4), 200, takes: 1004),
    Slice(.panel(.squares, across: 20, height: 4), 200, takes: 520), Slice(.panel(.squares, across: 40, height: 1), 200, takes: 2549),
    Slice(.panel(.holes, across: 40, height: 1), 200, takes: 1495),
    Slice(.panel(.roundSlots, across: 40, height: 3), 200, takes: 499), Slice(.panel(.hexagons, across: 25, height: 4), 200, takes: 928),
    Slice(.panel(.posts, across: 30, height: 20), 150, takes: 746), Slice(.wall(.squares, across: 25, thickness: 3), 125, takes: 301),
    Slice(.bracket(thickness: 6), 80, takes: 161), Slice(.tray(.squares, across: 25, height: 30), 125, takes: 836),
    Slice(.panel(.holes, across: 40, height: 4), 200, ironed, takes: 3436), Slice(.panel(.squares, across: 40, height: 4), 200, ["ironing": "1", "ironing_type": "top"], takes: 3371),
    Slice(.panel(.squares, across: 40, height: 1), 200, threads: 2, takes: 1378),
    Slice(.panel(.squares, across: 40, height: 1), 200, threads: 1, takes: 1824),
    Slice(.lid(.squares, across: 25, height: 30), 125, organic, takes: 1323), Slice(.lid(.holes, across: 25, height: 30), 125, snug, takes: 1179),
    Slice(.panel(.squares, across: 40, height: 4), 200, plainTops, takes: 2154), Slice(.panel(.squares, across: 40, height: 1), 200, plainTops, takes: 806),
    // More walls than fit, and sharp inner corners in the outline itself
    Slice(.panel(.squares, across: 4, height: 30), 100, takes: 220),
    Slice(.panel(.holes, across: 4, height: 30), 100, ["perimeters": "20"], takes: 869),
    Slice(.panel(.holes, across: 4, height: 30), 100, ["perimeters": "99"], takes: 1466),
    Slice(.panel(.holes, across: 10, height: 30), 100, ["perimeters": "99"], takes: 2857),
    Slice(.ball(rings: 200), 100, ["perimeters": "99"], takes: 2508), Slice(.cube, 100, ["perimeters": "99"], takes: 278),
    Slice(.scan(rings: 200), 60, ["perimeters": "99"], takes: 1175),
    Slice(.ball(rings: 25), 100, ["perimeters": "99"], takes: 2048), Slice(.ball(rings: 40), 100, ["perimeters": "99"], takes: 1919),
    Slice(.ball(rings: 60), 100, ["perimeters": "99"], takes: 2011), Slice(.ball(rings: 40), 60, ["perimeters": "99"], takes: 810),
    Slice(.ball(rings: 40), 100, ["perimeters": "20"], takes: 887),
    Slice(.comb(fins: 40, height: 100), 100, ["fill_density": "0%"], takes: 394), Slice(.comb(fins: 20, height: 100), 100, takes: 612),
    Slice(.ball(rings: 40), 20, takes: 170), Slice(.ball(rings: 40), 50, takes: 221), Slice(.ball(rings: 200), 50, takes: 368),
    Slice(.ball(rings: 500), 50, takes: 822), Slice(.ball(rings: 12), 100, takes: 280), Slice(.ball(rings: 40), 100, takes: 385),
    Slice(.ball(rings: 40), 100, ["perimeters": "6"], takes: 444), Slice(.ball(rings: 200), 100, takes: 637),
    Slice(.ball(rings: 200), 100, ["perimeters": "10"], takes: 949),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.1"], takes: 1013),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.07", "first_layer_height": "0.2"], takes: 1214),
    Slice(.ball(rings: 200), 150, takes: 1023), Slice(.ball(rings: 40), 60, copies: 9, takes: 847),
    Slice(.cube, 50, takes: 162), Slice(.cube, 100, takes: 144), Slice(.cube, 200, takes: 260),
    // Infill patterns
    Slice(.cube, 100, ["fill_pattern": "line"], takes: 165), Slice(.cube, 100, ["fill_pattern": "cubic"], takes: 182),
    Slice(.cube, 100, ["fill_pattern": "triangles"], takes: 204), Slice(.cube, 100, ["fill_pattern": "concentric"], takes: 171),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric"], takes: 827),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric", "fill_density": "60%"], takes: 1240),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "5%"], takes: 160),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "60%"], takes: 1307),
    Slice(.cube, 100, ["fill_pattern": "honeycomb"], takes: 488), Slice(.cube, 150, ["fill_pattern": "honeycomb"], takes: 1343),
    Slice(.cube, 200, ["fill_pattern": "honeycomb"], takes: 2549),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "5%"], takes: 192),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "60%"], takes: 1244),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "layer_height": "0.1"], takes: 510),
    Slice(.cube, 100, ["fill_pattern": "gyroid"], takes: 1223), Slice(.cube, 150, ["fill_pattern": "gyroid"], takes: 3051),
    Slice(.cube, 200, ["fill_pattern": "gyroid"], takes: 8805),
    Slice(.ball(rings: 40), 60, copies: 9, ["fill_pattern": "gyroid"], takes: 1603),
    Slice(.cube, 100, ["fill_pattern": "3dhoneycomb"], takes: 677), Slice(.cube, 100, ["fill_pattern": "hilbertcurve"], takes: 418),
    Slice(.cube, 100, ["fill_pattern": "archimedeanchords"], takes: 428),
    Slice(.cube, 20, copies: 40, ["fill_pattern": "archimedeanchords"], takes: 445),
    Slice(.cube, 10, copies: 100, ["fill_pattern": "archimedeanchords", "fill_density": "30%"], takes: 313),
    Slice(.cube, 100, ["fill_pattern": "octagramspiral"], takes: 229),
    Slice(.cube, 200, ["fill_pattern": "3dhoneycomb"], takes: 4340), Slice(.cube, 200, ["fill_pattern": "hilbertcurve"], takes: 2303),
    Slice(.cube, 200, ["fill_pattern": "archimedeanchords"], takes: 1561),
    Slice(.cube, 200, ["fill_pattern": "octagramspiral"], takes: 478),
    // Solid layers, their patterns, and ironing
    Slice(.cube, 200, ["fill_pattern": "rectilinear", "fill_density": "100%"], takes: 736),
    Slice(.cube, 200, ["solid_infill_every_layers": "2"], takes: 437),
    Slice(.ball(rings: 200), 100, ["top_solid_layers": "12", "bottom_solid_layers": "12"], takes: 768),
    Slice(.ball(rings: 200), 150, ["top_solid_layers": "12", "bottom_solid_layers": "12"], takes: 1335),
    Slice(.cube, 100, hilbert, takes: 304), Slice(.cube, 200, hilbert, takes: 463), Slice(.cube, 50, copies: 9, hilbert, takes: 329),
    Slice(.ball(rings: 200), 100, ironed, takes: 1054), Slice(.ball(rings: 200), 150, ironed, takes: 1816),
    Slice(.ball(rings: 40), 60, copies: 9, ironed, takes: 2393),
    Slice(.ball(rings: 200), 100, ironed + ["layer_height": "0.1"], takes: 1714),
    Slice(.ball(rings: 200), 100, ironed + ["ironing_spacing": "0.2"], takes: 769),
    // Fuzzy skin and scarf seams
    Slice(.cube, 100, ["fuzzy_skin": "external"], takes: 298),
    Slice(.cube, 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.4"], takes: 492),
    Slice(.cube, 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.2"], takes: 831),
    Slice(.cube, 200, ["fuzzy_skin": "external"], takes: 825),
    Slice(.cube, 60, copies: 4, ["fuzzy_skin": "external", "layer_height": "0.1"], takes: 831),
    Slice(.ball(rings: 200), 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.3"], takes: 908),
    Slice(.scan(rings: 200), 60, ["fuzzy_skin": "external"], takes: 635),
    Slice(.cube, 100, scarf, takes: 421), Slice(.cube, 100, scarf + ["scarf_seam_on_inner_perimeters": "0"], takes: 268),
    Slice(.cube, 100, scarf + ["scarf_seam_max_segment_length": "0.5"], takes: 780), Slice(.cube, 200, scarf, takes: 1414),
    Slice(.cube, 40, copies: 16, scarf + ["scarf_seam_entire_loop": "0"], takes: 281), Slice(.ball(rings: 40), 100, scarf, takes: 571),
    // Fine texture, and outlines that aren't smoothed
    Slice(.scan(rings: 300), 40, takes: 618), Slice(.scan(rings: 200), 60, takes: 563), Slice(.scan(rings: 400), 60, takes: 1069),
    Slice(.scan(rings: 200), 60, ["perimeters": "6"], takes: 722), Slice(.scan(rings: 200), 60, ["fill_pattern": "gyroid"], takes: 692),
    Slice(.scan(rings: 260), 100, takes: 1236), Slice(.scan(rings: 400), 100, takes: 1503),
    Slice(.scan(rings: 400), 100, ["layer_height": "0.1"], takes: 2831),
    Slice(.ball(rings: 40), 100, ["gcode_resolution": "0"], takes: 447), Slice(.ball(rings: 500), 100, ["gcode_resolution": "0"], takes: 1284),
    Slice(.ball(rings: 200), 150, ["gcode_resolution": "0"], takes: 1214), Slice(.scan(rings: 200), 60, ["gcode_resolution": "0"], takes: 870),
    Slice(.scan(rings: 400), 100, ["gcode_resolution": "0"], takes: 2898),
    // Supports
    Slice(.ball(rings: 200), 100, organic, takes: 745), Slice(.ball(rings: 100), 150, organic, takes: 951),
    Slice(.ball(rings: 40), 60, copies: 9, organic, takes: 950),
    Slice(.table(height: 30), 40, organic, takes: 231), Slice(.table(height: 120), 40, organic, takes: 262),
    Slice(.table(height: 60), 80, organic, takes: 525), Slice(.table(height: 120), 80, organic, takes: 540),
    Slice(.table(height: 60), 120, organic, takes: 980), Slice(.table(height: 200), 180, organic, takes: 1907),
    Slice(.table(height: 60), 60, copies: 6, organic, takes: 1468),
    Slice(.table(height: 60), 80, organic + ["layer_height": "0.1"], takes: 994),
    Slice(.table(height: 60), 80, organic + ["layer_height": "0.3"], takes: 381),
    Slice(.table(height: 60), 100, organic + ["support_tree_angle": "20", "support_tree_angle_slow": "15"], takes: 990),
    Slice(.table(height: 60), 100, organic + ["support_tree_branch_diameter_double_wall": "1"], takes: 831),
    Slice(.table(height: 60), 100, organic + ["support_tree_branch_distance": "0.5", "support_tree_top_rate": "60%"], takes: 925),
    Slice(.table(height: 60), 80, snug, takes: 154), Slice(.table(height: 200), 180, snug, takes: 211),
    Slice(.table(height: 200), 180, snug + ["support_material_style": "grid", "support_material_spacing": "0.5"], takes: 265),
    Slice(.ball(rings: 100), 100, snug, takes: 504), Slice(.ball(rings: 200), 150, snug, takes: 1016),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb"], takes: 280),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb", "layer_height": "0.1"], takes: 312),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb", "support_material_spacing": "1"], takes: 680),
    Slice(.table(height: 200), 180, snug + ["support_material_pattern": "honeycomb"], takes: 2173),
    // Many short infill lines: in thin walls, in small parts, and in every pattern
    Slice(.box(walls: 3), 200, takes: 315), Slice(.box(walls: 3), 200, ["fill_density": "100%"], takes: 1169),
    Slice(.box(walls: 3), 100, ["fill_density": "100%"], takes: 421), Slice(.cube, 20, copies: 64, ["fill_density": "100%"], takes: 680),
    Slice(.ball(rings: 40), 100, ["fill_density": "100%"], takes: 562), Slice(.cube, 100, ["top_solid_layers": "500"], takes: 300),
    Slice(.box(walls: 3), 200, ["fill_pattern": "honeycomb"], takes: 572), Slice(.box(walls: 3), 200, ["fill_pattern": "gyroid"], takes: 548),
    Slice(.box(walls: 3), 100, solid("rectilinear"), takes: 388), Slice(.box(walls: 3), 200, dense("rectilinear"), takes: 673),
    Slice(.box(walls: 3), 100, solid("alignedrectilinear"), takes: 376), Slice(.box(walls: 3), 200, dense("alignedrectilinear"), takes: 706),
    Slice(.box(walls: 3), 100, solid("zigzag"), takes: 398), Slice(.box(walls: 3), 200, dense("zigzag"), takes: 687),
    Slice(.box(walls: 3), 100, solid("line"), takes: 421), Slice(.box(walls: 3), 200, dense("line"), takes: 637),
    Slice(.box(walls: 3), 100, solid("triangles"), takes: 721), Slice(.box(walls: 3), 200, dense("triangles"), takes: 1134),
    Slice(.box(walls: 3), 100, solid("stars"), takes: 564), Slice(.box(walls: 3), 200, dense("stars"), takes: 1339),
    Slice(.box(walls: 3), 100, solid("cubic"), takes: 626),
    Slice(.box(walls: 3), 100, solid("adaptivecubic"), takes: 462),
    Slice(.box(walls: 3), 100, solid("concentric"), takes: 177), Slice(.box(walls: 3), 200, dense("concentric"), takes: 206),
    Slice(.box(walls: 3), 100, solid("supportcubic"), takes: 215), Slice(.box(walls: 3), 200, dense("supportcubic"), takes: 314),
    Slice(.box(walls: 3), 100, solid("lightning"), takes: 302), Slice(.box(walls: 3), 200, dense("lightning"), takes: 368),
    Slice(.box(walls: 3), 200, dense("honeycomb"), takes: 1848),
    Slice(.box(walls: 3), 100, solid("3dhoneycomb"), takes: 1461), Slice(.box(walls: 3), 200, dense("3dhoneycomb"), takes: 1441),
    Slice(.box(walls: 3), 100, solid("gyroid"), takes: 964), Slice(.box(walls: 3), 200, dense("gyroid"), takes: 1487),
    Slice(.box(walls: 3), 100, solid("hilbertcurve"), takes: 1409), Slice(.box(walls: 3), 200, dense("hilbertcurve"), takes: 1549),
    Slice(.box(walls: 3), 100, solid("octagramspiral"), takes: 718), Slice(.box(walls: 3), 200, dense("octagramspiral"), takes: 902),
    // The patterns of straight lines in solid parts and round ones
    Slice(.cube, 200, ["fill_pattern": "line"], takes: 302), Slice(.cube, 200, solid("line"), takes: 689),
    Slice(.cube, 200, ["fill_pattern": "cubic"], takes: 308), Slice(.cube, 200, solid("cubic"), takes: 2194),
    Slice(.cube, 200, ["fill_pattern": "triangles"], takes: 320), Slice(.cube, 200, solid("triangles"), takes: 2931),
    Slice(.cube, 200, ["fill_pattern": "stars"], takes: 287), Slice(.cube, 200, solid("stars"), takes: 1537),
    Slice(.cube, 200, ["fill_pattern": "adaptivecubic"], takes: 322), Slice(.cube, 200, solid("adaptivecubic"), takes: 1895),
    Slice(.cube, 200, ["fill_pattern": "lightning"], takes: 371), Slice(.cube, 200, solid("lightning"), takes: 1225),
    Slice(.cube, 200, ["fill_pattern": "supportcubic"], takes: 214), Slice(.cube, 200, solid("supportcubic"), takes: 366),
    Slice(.ball(rings: 40), 100, dense("line"), takes: 391), Slice(.ball(rings: 40), 100, dense("cubic"), takes: 438),
    Slice(.ball(rings: 40), 100, dense("triangles"), takes: 435), Slice(.ball(rings: 40), 100, dense("stars"), takes: 401),
    Slice(.ball(rings: 40), 100, dense("adaptivecubic"), takes: 440), Slice(.ball(rings: 40), 100, dense("supportcubic"), takes: 397),
    Slice(.ball(rings: 40), 100, dense("lightning"), takes: 448),
    // Ironing of whole layers
    Slice(.box(walls: 1.2), 100, ironed, takes: 1236), Slice(.cube, 200, ironed + ["fill_density": "100%"], takes: 4082),
    Slice(.ball(rings: 40), 100, ironed + ["fill_density": "100%"], takes: 900),
    Slice(.cube, 100, ironed + ["solid_infill_every_layers": "1"], takes: 783), Slice(.cube, 100, ironed + ["top_solid_layers": "500"], takes: 843),
    Slice(.cube, 8, copies: 100, ironed + ["solid_infill_below_area": "70"], takes: 677),
    Slice(.hollow(wall: 3), 100, ironed, takes: 1280), Slice(.hollow(wall: 1.2), 100, ironed, takes: 1288),
    // A cavity, and a shell that's inside out by mistake
    Slice(.hollow(wall: 3), 100, takes: 611), Slice(.hollow(wall: 3), 100, ["fill_pattern": "gyroid"], takes: 562),
    Slice(.pair(isTurned: false), 60, ["fill_pattern": "gyroid"], takes: 487), Slice(.pair(isTurned: true), 60, ["fill_pattern": "gyroid"], takes: 552),
    // Small areas made solid
    Slice(.cube, 20, copies: 64, ["solid_infill_below_area": "500"], takes: 668),
    Slice(.cube, 8, copies: 100, ["solid_infill_below_area": "70"], takes: 277),
    // Holes and cavities that the slicing mode fills up
    Slice(.chest(walls: 3), 100, ["fill_pattern": "gyroid"], takes: 248), Slice(.chest(walls: 3), 100, ["fill_pattern": "gyroid"] + closed, takes: 1219),
    Slice(.box(walls: 3), 100, ["fill_pattern": "gyroid"] + closed, takes: 1208), Slice(.hollow(wall: 3), 100, ["fill_pattern": "gyroid"] + closed, takes: 880),
    // Solid layers under slopes
    Slice(.ball(rings: 12), 100, thick, takes: 356), Slice(.ball(rings: 12), 150, thick, takes: 578), Slice(.ball(rings: 12), 150, takes: 350),
    Slice(.ball(rings: 40), 100, thick, takes: 446), Slice(.lens(height: 30), 150, takes: 365), Slice(.lens(height: 30), 150, thick, takes: 386),
    Slice(.lens(height: 30), 150, ["ironing": "1", "ironing_type": "top"], takes: 507), Slice(.lens(height: 30), 150, ironed, takes: 816),
    // Lines that are narrower or wider than the profile's
    Slice(.cube, 200, ["fill_pattern": "honeycomb"] + narrow, takes: 5482), Slice(.cube, 100, ["fill_pattern": "gyroid"] + narrow, takes: 2335),
    Slice(.box(walls: 3), 200, ["fill_density": "100%"] + narrow, takes: 2225), Slice(.cube, 100, hilbert + narrow, takes: 298),
    Slice(.cube, 100, ["top_solid_layers": "500"] + narrow, takes: 416), Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb"] + narrow, takes: 324),
    Slice(.cube, 200, ["fill_pattern": "honeycomb", "infill_extrusion_width": "0.7"], takes: 1256),
    Slice(.cube, 100, ["fill_pattern": "gyroid", "infill_extrusion_width": "0.7"], takes: 659),
    // Places too narrow for infill, supports close to the bed, and gentle slopes with another nozzle
    Slice(.box(walls: 1.2), 100, ["fill_density": "100%"], takes: 186), Slice(.box(walls: 2), 150, ["fill_density": "100%"], takes: 204),
    Slice(.lens(height: 10), 200, organic, takes: 613), Slice(.lens(height: 15), 120, nozzle: 0.25, takes: 400),
    Slice(.lens(height: 15), 120, nozzle: 0.25, ironed, takes: 771), Slice(.lens(height: 60), 200, thick, takes: 613),
    Slice(.ball(rings: 40), 120, ["solid_infill_every_layers": "3"], takes: 449), Slice(.hollow(wall: 2), 90, ironed + closed, takes: 731),
    Slice(.box(walls: 3), 200, dense("cubic"), takes: 1154),
    // Many lines that cross each other, in one part and in copies of it
    Slice(.box(walls: 3), 200, solid("triangles"), takes: 4827), Slice(.box(walls: 3), 200, solid("stars"), takes: 2829),
    Slice(.box(walls: 3), 200, solid("cubic"), takes: 3634), Slice(.box(walls: 3), 200, solid("adaptivecubic"), takes: 1695),
    Slice(.box(walls: 3), 200, ["fill_density": "70%", "fill_pattern": "triangles"], takes: 2621),
    Slice(.box(walls: 3), 150, solid("triangles"), takes: 1754), Slice(.box(walls: 3), 100, copies: 4, solid("triangles"), takes: 1748),
    Slice(.cube, 20, copies: 64, solid("triangles"), takes: 725), Slice(.cube, 100, nozzle: 0.25, solid("triangles"), takes: 1843),
    Slice(.cube, 100, copies: 2, nozzle: 0.25, solid("triangles"), takes: 2527), Slice(.cube, 100, copies: 4, nozzle: 0.25, solid("triangles"), takes: 3450),
    Slice(.box(walls: 3), 100, nozzle: 0.25, solid("triangles"), takes: 3665),
    Slice(.box(walls: 3), 100, nozzle: 0.25, ["fill_density": "70%", "fill_pattern": "triangles"], takes: 1600),
    Slice(.box(walls: 6), 200, nozzle: 0.8, solid("triangles"), takes: 961),
    // Other nozzles
    Slice(.box(walls: 3), 100, nozzle: 0.25, takes: 326), Slice(.box(walls: 3), 100, nozzle: 0.25, ["fill_density": "100%"], takes: 854),
    Slice(.box(walls: 3), 100, nozzle: 0.25, ["fill_pattern": "gyroid"], takes: 509),
    Slice(.box(walls: 3), 100, nozzle: 0.25, dense("honeycomb"), takes: 1727), Slice(.box(walls: 3), 100, nozzle: 0.25, dense("3dhoneycomb"), takes: 1403),
    Slice(.box(walls: 3), 100, nozzle: 0.25, dense("hilbertcurve"), takes: 1580),
    Slice(.box(walls: 3), 100, nozzle: 0.25, dense("octagramspiral"), takes: 826), Slice(.box(walls: 0.75), 100, nozzle: 0.25, ironed, takes: 2169),
    Slice(.cube, 100, nozzle: 0.25, ["fill_density": "100%"], takes: 718), Slice(.cube, 100, nozzle: 0.25, ["fill_pattern": "gyroid"], takes: 4521),
    Slice(.cube, 60, nozzle: 0.25, dense("honeycomb"), takes: 2324), Slice(.ball(rings: 200), 60, nozzle: 0.25, takes: 715),
    Slice(.box(walls: 6), 200, nozzle: 0.8, ["fill_density": "100%"], takes: 511),
    Slice(.box(walls: 6), 200, nozzle: 0.8, ["fill_pattern": "gyroid"], takes: 272),
    Slice(.box(walls: 6), 200, nozzle: 0.8, dense("honeycomb"), takes: 762), Slice(.box(walls: 6), 200, nozzle: 0.8, dense("hilbertcurve"), takes: 767),
    Slice(.box(walls: 6), 200, nozzle: 0.8, dense("octagramspiral"), takes: 528), Slice(.box(walls: 2.4), 150, nozzle: 0.8, ironed, takes: 1274),
    Slice(.cube, 200, nozzle: 0.8, ["fill_density": "100%"], takes: 356), Slice(.cube, 200, nozzle: 0.8, ["fill_pattern": "gyroid"], takes: 1268),
    Slice(.ball(rings: 200), 150, nozzle: 0.8, takes: 509),
    Slice(.box(walls: 3), 100, solid("archimedeanchords"), takes: 417), Slice(.box(walls: 3), 200, dense("archimedeanchords"), takes: 907),
    Slice(.panel(.letters, across: 20, height: 3), 100, nozzle: 0.25, takes: 577), Slice(.cylinder(sides: 100), 100, takes: 274),
    Slice(.ball(rings: 60), 80, ["perimeters": "3", "fill_pattern": "gyroid", "fill_density": "25%"], takes: 946),
    Slice(.cube, 120, ["fill_pattern": "honeycomb", "fill_density": "25%"], takes: 1594),
    Slice(.box(walls: 5), 150, ["fill_pattern": "stars", "fill_density": "60%"], takes: 971), Slice(.tray(.hexagons, across: 20, height: 25), 120, takes: 559),
    Slice(.scan(rings: 150), 80, organic, takes: 815), Slice(.lens(height: 20), 100, ["ironing": "1", "ironing_type": "top", "layer_height": "0.1"], takes: 439),
    Slice(.bracket(thickness: 10), 120, ["fill_density": "100%"], takes: 372),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "hilbertcurve", "fill_density": "20%"], takes: 879),
    Slice(.hollow(wall: 4), 120, ["fill_pattern": "cubic", "fill_density": "30%"], takes: 727),
    Slice(.cube, 30, copies: 25, ["fill_pattern": "gyroid", "fuzzy_skin": "external"], takes: 1305),
    Slice(.table(height: 80), 90, snug + ["support_material_style": "grid", "support_material_spacing": "1"], takes: 183),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "honeycomb", "fill_density": "20%"], takes: 868),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "gyroid", "fill_density": "20%"], takes: 628),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "3dhoneycomb", "fill_density": "20%"], takes: 602),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "octagramspiral", "fill_density": "20%"], takes: 538),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "archimedeanchords", "fill_density": "20%"], takes: 629),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "stars", "fill_density": "20%"], takes: 537),
    Slice(.comb(fins: 12, height: 50), 120, ["fill_pattern": "grid", "fill_density": "20%"], takes: 335),
    Slice(.box(walls: 5), 150, ["fill_pattern": "hilbertcurve"], takes: 537), Slice(.ball(rings: 40), 80, solid("concentric"), takes: 1005),
    Slice(.cube, 150, ["fill_pattern": "archimedeanchords", "fill_density": "8%"], takes: 626),
    Slice(.comb(fins: 12, height: 50), 120, dense("supportcubic"), takes: 384), Slice(.comb(fins: 12, height: 50), 120, dense("lightning"), takes: 331),
    Slice(.table(height: 60), 120, snug + ["support_material_pattern": "honeycomb", "layer_height": "0.3"], takes: 539),
    Slice(.table(height: 150), 60, organic + ["layer_height": "0.15"], takes: 521), Slice(.lens(height: 15), 150, organic, takes: 548),
    Slice(.scan(rings: 150), 80, ["perimeters": "12"], takes: 1137), Slice(.ball(rings: 40), 80, ironed + ["layer_height": "0.3"], takes: 549),
    Slice(.box(walls: 2), 120, ironed + ["layer_height": "0.1"], takes: 305), Slice(.cube, 80, scarf + ["layer_height": "0.1"], takes: 492),
    Slice(.comb(fins: 12, height: 50), 120, ["fuzzy_skin": "external"], takes: 790),
    Slice(.cylinder(sides: 60), 60, ["fill_pattern": "concentric", "fill_density": "50%"], takes: 373),
    Slice(.panel(.roundSlots, across: 20, height: 10), 150, ["perimeters": "20"], takes: 435), Slice(.box(walls: 4), 100, dense("concentric"), takes: 231),
    Slice(.lens(height: 25), 120, dense("supportcubic"), takes: 353), Slice(.comb(fins: 12, height: 50), 120, dense("cubic"), takes: 1072),
    Slice(.comb(fins: 12, height: 50), 120, dense("adaptivecubic"), takes: 692),
    Slice(.tray(.hexagons, across: 15, height: 30), 100, dense("triangles"), takes: 457),
    Slice(.table(height: 100), 100, snug + ["support_material_style": "grid", "layer_height": "0.3"], takes: 183),
    Slice(.table(height: 40), 150, snug + ["support_material_pattern": "honeycomb", "support_material_spacing": "1.5"], takes: 566),
    Slice(.ball(rings: 40), 60, copies: 4, ["fill_pattern": "honeycomb"], takes: 659),
    Slice(.cylinder(sides: 24), 80, ["fill_pattern": "gyroid", "fill_density": "30%", "layer_height": "0.1"], takes: 2170),
    Slice(.bracket(thickness: 6), 150, dense("hilbertcurve"), takes: 569), Slice(.hollow(wall: 3), 100, ["fill_pattern": "lightning"] , takes: 622),
    Slice(.lens(height: 12), 100, hilbert, takes: 384), Slice(.box(walls: 2), 80, ["fuzzy_skin": "all"], takes: 371),
    Slice(.panel(.holes, across: 12, height: 12), 120, dense("stars"), takes: 699), Slice(.comb(fins: 6, height: 80), 150, dense("triangles"), takes: 1388),
    Slice(.comb(fins: 16, height: 40), 200, ["fill_pattern": "cubic", "fill_density": "25%"], takes: 997),
    Slice(.comb(fins: 8, height: 60), 100, dense("honeycomb"), takes: 1286), Slice(.tray(.slots, across: 10, height: 40), 180, dense("hilbertcurve"), takes: 344),
    Slice(.panel(.squares, across: 6, height: 40), 150, solid("triangles"), takes: 706), Slice(.box(walls: 10), 120, dense("cubic"), takes: 464),
    Slice(.hollow(wall: 8), 120, dense("triangles"), takes: 758), Slice(.cylinder(sides: 60), 150, ["fill_pattern": "stars", "fill_density": "50%"], takes: 500),
    Slice(.cube, 80, nozzle: 0.25, dense("cubic"), takes: 409), Slice(.lens(height: 40), 150, ["fill_pattern": "adaptivecubic", "fill_density": "30%"], takes: 446),
    Slice(.comb(fins: 10, height: 60), 150, nozzle: 0.8, dense("adaptivecubic"), takes: 313),
    Slice(.bracket(thickness: 15), 150, ["fill_pattern": "gyroid", "layer_height": "0.15"], takes: 840),
    Slice(.lens(height: 15), 120, ["top_solid_layers": "8"], takes: 306),
    Slice(.scan(rings: 100), 90, ["fill_pattern": "octagramspiral", "fill_density": "30%"], takes: 662),
]

/// The slices whose estimate is more than 2.25 times what they take: panels with many holes, or with more
/// walls than fit around a few, signs with small letters, many thin fins, cylinders with many walls, and
/// dense honeycomb or adaptive cubic infill in thin walls. The notes name them.
private let tooHigh: [Slice] = [
    Slice(.panel(.squares, across: 30, height: 5), 200, ["solid_infill_every_layers": "2"], takes: 1453),
    Slice(.panel(.squares, across: 4, height: 30), 100, ["perimeters": "20"], takes: 943),
    Slice(.panel(.squares, across: 4, height: 30), 100, ["perimeters": "99"], takes: 1557), Slice(.box(walls: 3), 200, dense("adaptivecubic"), takes: 547),
    Slice(.box(walls: 3), 100, solid("honeycomb"), takes: 763), Slice(.panel(.letters, across: 10, height: 6), 60, copies: 9, takes: 654),
    Slice(.panel(.squares, across: 10, height: 30), 100, ["perimeters": "99"], takes: 2699), Slice(.comb(fins: 40, height: 100), 100, takes: 390),
    Slice(.cylinder(sides: 100), 100, ["perimeters": "20"], takes: 560), Slice(.cylinder(sides: 100), 100, ["perimeters": "99"], takes: 1470),
    Slice(.panel(.holes, across: 30, height: 6), 150, ["perimeters": "3"], takes: 2343),
]

/// The memory that iOS counts against an app's limit.
private enum Footprint {
    /// This process's memory now, and its highest so far, in megabytes.
    static func read() throws -> (now: Double, highest: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        try #require(result == KERN_SUCCESS)
        return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
    }
}

/// The memory a slice is said to need, against what slices really took: the app's footprint at its
/// highest, on a Mac with six threads unless a row says otherwise (docs/engines/prusa-build-notes.md has
/// the table). Too low, and iOS ends the app halfway through a slice. Far too high, and an app warns about
/// a print that fits.
@Suite("Memory for a slice with PrusaSlicer")
struct PrusaMemoryTests {
    private func estimate(_ model: Plate.Model, _ overrides: [SettingKey: String] = [:]) async throws -> Double {
        var configuration = try await Prusa.configuration(Prusa.coreOne())
        configuration.overrides = overrides
        return try await estimate(model, configuration)
    }

    private func estimate(_ model: Plate.Model, _ configuration: SlicingSession.Configuration) async throws -> Double {
        let session = try SlicingSession(engine: Prusa.engine, plate: Plate(models: [model]), configuration: configuration)
        let estimate = try await session.estimate()
        #expect(estimate.isFromEngine)
        return Double(estimate.peakMemory) / 1_048_576
    }

    private func configuration(_ slice: Slice) async throws -> SlicingSession.Configuration {
        let printers = try await Prusa.library.printers(vendor: "Prusa", model: "CORE One")
        var configuration = try await Prusa.configuration(#require(printers.first { $0.nozzleDiameter == slice.nozzle }))
        configuration.overrides = slice.overrides
        configuration.maximumThreadCount = slice.threads
        return configuration
    }

    private func mesh(_ slice: Slice) -> Plate.Mesh {
        switch slice.shape {
        case .ball(let rings): ball(slice.size, rings: rings)
        case .scan(let rings): ball(slice.size, rings: rings, noise: 0.2)
        case .cube: Prusa.box([0, 0, 0], SIMD3(repeating: Float(slice.size)))
        case .cylinder(let sides): cylinder(Float(slice.size), sides: sides)
        case .table(let height): table(width: Float(slice.size), height: height)
        case .box(let walls): openBox(Float(slice.size), walls: walls)
        case .chest(let walls):
            joined(Prusa.box([0, 0, 0], SIMD3(repeating: Float(slice.size))),
                   turned(Prusa.box(SIMD3(repeating: walls), SIMD3(repeating: Float(slice.size) - walls))))
        case .lens(let height): flat(ball(slice.size, rings: 40), height: height / Float(slice.size))
        case .hollow(let wall): joined(ball(slice.size, rings: 40), turned(ball(slice.size - 2 * wall, rings: 40)))
        case .pair(let isTurned): pair(Float(slice.size), isTurned: isTurned)
        case .panel(let feature, let across, let height): panel(Float(slice.size), feature, across: across, height: height)
        case .wall(let feature, let across, let thickness):
            upright(panel(Float(slice.size), feature, across: across, height: thickness))
        case .tray(let feature, let across, let height): tray(Float(slice.size), feature, across: across, height: height)
        case .lid(let feature, let across, let height):
            turned(tray(Float(slice.size), feature, across: across, height: height), height: height)
        case .bracket(let thickness):
            joined(Prusa.box([0, 0, 0], [Float(slice.size), Float(slice.size), thickness]),
                   Prusa.box([0, 0, 0], [thickness, Float(slice.size), Float(slice.size)]))
        case .comb(let fins, let height): comb(Float(slice.size), fins: fins, height: height)
        }
    }

    private func comb(_ size: Float, fins: Int, height: Float) -> Plate.Mesh {
        let fin = size / Float(2 * fins - 1)
        return (0..<fins).reduce(Prusa.box([0, 0, 0], [size, 10, height])) { mesh, index in
            let start = 2 * Float(index) * fin
            return joined(mesh, Prusa.box([start, 0, 0], [start + fin, size, height]))
        }
    }

    private func cylinder(_ size: Float, sides: Int) -> Plate.Mesh {
        let edge = (0..<sides).map { side -> SIMD2<Float> in
            let turn = 2 * Float.pi * Float(side) / Float(sides)
            return SIMD2(cos(turn), sin(turn)) * size / 2
        }
        let vertices: [SIMD3<Float>] = [[0, 0, 0], [0, 0, size]] + edge.flatMap { [SIMD3($0, 0), SIMD3($0, size)] }
        let indices = (0..<UInt32(sides)).flatMap { side -> [UInt32] in
            let low = 2 + 2 * side, next = 2 + 2 * ((side + 1) % UInt32(sides))
            return [0, next, low, 1, low + 1, next + 1, low, next, next + 1, low, next + 1, low + 1]
        }
        return Plate.Mesh(vertices: vertices, indices: indices)
    }

    private func joined(_ first: Plate.Mesh, _ second: Plate.Mesh) -> Plate.Mesh {
        let shift = UInt32(first.vertices.count)
        return Plate.Mesh(vertices: first.vertices + second.vertices, indices: first.indices + second.indices.map { $0 + shift })
    }

    private func flat(_ mesh: Plate.Mesh, height: Float) -> Plate.Mesh {
        Plate.Mesh(vertices: mesh.vertices.map { [$0.x, $0.y, $0.z * height] }, indices: mesh.indices)
    }

    /// The same surface, facing the other way.
    private func turned(_ mesh: Plate.Mesh) -> Plate.Mesh {
        var indices = mesh.indices
        for face in stride(from: 0, to: indices.count, by: 3) { indices.swapAt(face, face + 1) }
        return Plate.Mesh(vertices: mesh.vertices, indices: indices)
    }

    private func pair(_ size: Float, isTurned: Bool) -> Plate.Mesh {
        let left = Prusa.box([0, 0, 0], SIMD3(repeating: size))
        let right = Prusa.box([1.5 * size, 0, 0], [2.5 * size, size, size])
        return joined(left, isTurned ? turned(right) : right)
    }

    private func upright(_ mesh: Plate.Mesh) -> Plate.Mesh {
        Plate.Mesh(vertices: mesh.vertices.map { [$0.x, -$0.z, $0.y] }, indices: mesh.indices)
    }

    private func turned(_ mesh: Plate.Mesh, height: Float) -> Plate.Mesh {
        Plate.Mesh(vertices: mesh.vertices.map { [$0.x, -$0.y, height - $0.z] }, indices: mesh.indices)
    }

    /// The floor is 3 mm thick.
    private func tray(_ size: Float, _ feature: Slice.Feature, across: Int, height: Float) -> Plate.Mesh {
        let sides: [(SIMD3<Float>, SIMD3<Float>)] = [([-2, -2, 0], [size + 2, 0, height]), ([-2, size, 0], [size + 2, size + 2, height]),
                                                     ([-2, 0, 0], [0, size, height]), ([size, 0, 0], [size + 2, size, height])]
        return sides.reduce(panel(size, feature, across: across, height: 3)) { joined($0, Prusa.box($1.0, $1.1)) }
    }

    private func panel(_ size: Float, _ feature: Slice.Feature, across: Int, height: Float) -> Plate.Mesh {
        let isSquare = [.squares, .posts, .slots].contains(feature), isSlot = [.slots, .roundSlots].contains(feature)
        let corners = isSquare ? 4 : 24, floor = feature.isThrough ? 0 : height / 2
        let pitch = (x: size / Float(across), y: size / Float(isSlot ? across / 10 : across))
        var vertices: [SIMD3<Float>] = [], indices: [UInt32] = [], known: [SIMD3<Int32>: UInt32] = [:]
        // Neighbors share the points between them.
        func point(_ x: Float, _ y: Float, _ z: Float) -> UInt32 {
            let key = SIMD3<Int32>(Int32((x * 1000).rounded()), Int32((y * 1000).rounded()), Int32((z * 1000).rounded()))
            if let index = known[key] { return index }
            vertices.append(SIMD3(Float(key.x), Float(key.y), Float(key.z)) / 1000)
            known[key] = UInt32(vertices.count - 1)
            return UInt32(vertices.count - 1)
        }
        func square(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) { indices += [a, b, c, a, c, d] }
        for cell in 0..<(across * Int((size / pitch.y).rounded())) {
            let middle = (x: (Float(cell % across) + 0.5) * pitch.x, y: (Float(cell / across) + 0.5) * pitch.y)
            func direction(_ corner: Int) -> (x: Float, y: Float) {
                let angle = 2 * Float.pi * (Float(corner % corners) + (isSquare ? 0.5 : 0)) / Float(corners)
                return (cos(angle), sin(angle))
            }
            /// On a rectangle that reaches this far from the middle.
            func rectangle(_ corner: Int, _ x: Float, _ y: Float, _ z: Float) -> UInt32 {
                let toward = direction(corner), scale = 1 / max(abs(toward.x), abs(toward.y))
                return point(middle.x + x * scale * toward.x, middle.y + y * scale * toward.y, z)
            }
            for corner in 0..<corners {
                func edge(_ next: Int, _ z: Float) -> UInt32 { rectangle(corner + next, pitch.x / 2, pitch.y / 2, z) }
                func rim(_ next: Int, _ z: Float) -> UInt32 {
                    switch feature {
                    case .squares, .posts: return rectangle(corner + next, 1, 1, z)
                    case .slots: return rectangle(corner + next, 1, pitch.y / 2 - 2, z)
                    case .roundSlots:
                        let toward = direction(corner + next), side = (corner + next) % corners
                        let end: Float = [0, 12].contains(side) ? 0 : side < 12 ? pitch.y / 2 - 3 : 3 - pitch.y / 2
                        return point(middle.x + toward.x, middle.y + toward.y + end, z)
                    case .holes, .pins, .letters, .hexagons:
                        let toward = direction(corner + next), isArm = (corner + next) % 4 < 2
                        let fromSide = 2 * Float.pi * Float((corner + next) % 4 - 2) / Float(corners)
                        let radius: Float = switch feature {
                        case .letters: pitch.x * (isArm ? 0.42 : 0.18)
                        case .hexagons: pitch.x * 0.4 / cos(fromSide)
                        default: 1
                        }
                        return point(middle.x + radius * toward.x, middle.y + radius * toward.y, z)
                    }
                }
                let base = feature.isThrough ? height : floor
                square(rim(0, base), edge(0, base), edge(1, base), rim(1, base))
                square(rim(0, 0), rim(1, 0), edge(1, 0), edge(0, 0))
                if feature.isThrough {
                    square(rim(0, 0), rim(0, height), rim(1, height), rim(1, 0))
                } else {
                    square(rim(0, floor), rim(1, floor), rim(1, height), rim(0, height))
                    indices += [point(middle.x, middle.y, height), rim(0, height), rim(1, height)]
                    indices += [point(middle.x, middle.y, 0), rim(1, 0), rim(0, 0)]
                }
                let ends = (vertices[Int(edge(0, 0))], vertices[Int(edge(1, 0))])
                let isOutside = [(ends.0.x, ends.1.x), (ends.0.y, ends.1.y)].contains { $0 == $1 && ($0 < 0.001 || $0 > size - 0.001) }
                if isOutside { square(edge(0, 0), edge(1, 0), edge(1, base), edge(0, base)) }
            }
        }
        return Plate.Mesh(vertices: vertices, indices: indices)
    }

    private func openBox(_ size: Float, walls: Float) -> Plate.Mesh {
        func corners(_ low: Float, _ high: Float, _ z: Float) -> [SIMD3<Float>] { [[low, low, z], [high, low, z], [high, high, z], [low, high, z]] }
        // Rings of four corners each: outside from the bed up, then inside from the rim down.
        let vertices = corners(0, size, 0) + corners(0, size, size) + corners(walls, size - walls, size) + corners(walls, size - walls, walls)
        var indices: [UInt32] = [0, 2, 1, 0, 3, 2, 12, 13, 14, 12, 14, 15]
        for ring in UInt32(0)..<3 {
            for side in UInt32(0)..<4 {
                let a = 4 * ring + side, b = 4 * ring + (side + 1) % 4
                indices += [a, b, b + 4, a, b + 4, a + 4]
            }
        }
        return Plate.Mesh(vertices: vertices, indices: indices)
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

    /// The description of the slice for ``takes()``.
    private static let wanted = ProcessInfo.processInfo.environment["PRUSA_MEMORY"]

    /// Prints what one slice takes, to fit the estimate to. The highest footprint is of the whole
    /// process, so there's one slice for each process, with nothing else running. Working out the
    /// printers takes 200 to 300 MB here before the slice starts, and that isn't the slice's. For a slice
    /// that takes less, it prints the highest of the readings during the slice instead.
    /// docs/engines/prusa-build-notes.md says how to run it.
    @Test("What a slice takes", .enabled(if: wanted != nil))
    func takes() async throws {
        let wanted = try #require(Self.wanted), all = measured + tooHigh
        let alike = all.map(\.testDescription).filter { $0.contains(wanted) }.joined(separator: "\n")
        let slice = try #require(all.first { $0.testDescription == wanted }, "No slice is called \"\(wanted)\". Those that have it in their name:\n\(alike)")
        let configuration = try await configuration(slice)
        let model = Plate.Model(mesh: mesh(slice), name: "part", copies: slice.copies)
        let estimate = try await estimate(model, configuration)
        let before = try Footprint.read()
        let output = try Prusa.folder().appendingPathComponent("plate.gcode")
        defer { try? FileManager.default.removeItem(at: output.deletingLastPathComponent()) }
        let readings = Task.detached(priority: .high) {
            var highest = 0.0
            while !Task.isCancelled {
                highest = max(highest, try Footprint.read().now)
                try? await Task.sleep(for: .milliseconds(1))
            }
            return highest
        }
        let start = ContinuousClock.now
        _ = try await SlicingSession.slice(Plate(models: [model]), with: Prusa.engine, configuration: configuration, to: output)
        let peak = try Footprint.read().highest
        readings.cancel()
        let highest = try await peak > before.highest ? peak : readings.value
        print("MEMORY \(slice.testDescription): \(Int(highest)) MB, estimate \(Int(estimate)) MB "
            + "(before: \(Int(before.now)) MB, highest \(Int(before.highest)) MB), \(ContinuousClock.now - start)")
    }

    /// The megabytes that the app may use for the slice that ``wanted`` describes, for ``limited()``.
    private static let limit = ProcessInfo.processInfo.environment["PRUSA_LIMIT"].flatMap(Double.init)

    /// Prints how a slice ends when the app may use only so much, the most that it took, and for how long
    /// and how far along it was over the limit. As with ``takes()``, there's one slice for each process.
    @Test("What a slice does under a limit", .enabled(if: limit != nil))
    func limited() async throws {
        let wanted = try #require(Self.wanted), limit = try #require(Self.limit)
        let slice = try #require((measured + tooHigh).first { $0.testDescription == wanted }, "No slice is called \"\(wanted)\"")
        let configuration = try await configuration(slice)
        let model = Plate.Model(mesh: mesh(slice), name: "part", copies: slice.copies)
        let output = try Prusa.folder().appendingPathComponent("plate.gcode")
        defer { try? FileManager.default.removeItem(at: output.deletingLastPathComponent()) }
        let before = try Footprint.read().now
        let session = try SlicingSession(engine: Prusa.engine, plate: Plate(models: [model]), configuration: configuration, memoryReading: {
            (try? Footprint.read()).map { Int64(max(0, limit - ($0.now - before)) * 1_048_576) }
        })
        let readings = Task.detached(priority: .high) {
            var readings: [(taken: Double, time: ContinuousClock.Instant)] = []
            while !Task.isCancelled {
                readings.append((try Footprint.read().now - before, .now))
                try? await Task.sleep(for: .milliseconds(1))
            }
            return readings
        }
        let start = ContinuousClock.now
        try session.process(requests: [.gcode(to: output)])
        var progress = 0.0, end = "through", writes: ContinuousClock.Instant?
        loop: for try await event in session.outputs {
            switch event {
            case .requestProgress(_, let fraction):
                progress = fraction
                if fraction >= 0.9 && writes == nil { writes = .now }
            case .requestError(_, SlicingSession.Error.insufficientMemory): end = "stopped at \(Int((progress * 100).rounded()))%"
            case .requestError(_, let error): throw error
            case .processingComplete, .processingCancelled: break loop
            default: continue
            }
        }
        readings.cancel()
        let all = try await readings.value
        func seconds(_ time: ContinuousClock.Instant) -> String {
            guard let writes, time >= writes else { return String(format: "%.2f s after the start", (time - start) / .seconds(1)) }
            return String(format: "%.2f s into the G-code", (time - writes) / .seconds(1))
        }
        var over = "never over"
        if let first = all.first(where: { $0.taken > limit }), let last = all.last(where: { $0.taken > limit }) {
            over = "over for \(Int((last.time - first.time) / .milliseconds(1))) ms from \(seconds(first.time))"
        }
        print("LIMIT \(slice.testDescription): \(end), took \(Int(all.map(\.taken).max() ?? 0)) MB of \(Int(limit)) MB, \(over)")
    }

    /// Below 300 MB no app needs to warn, so there it may be more than 2.25 times as much.
    @Test("The estimate is the most that a slice took, or up to 2.25 times as much", arguments: measured)
    fileprivate func slices(_ slice: Slice) async throws {
        let estimate = try await estimate(Plate.Model(mesh: mesh(slice), name: "part", copies: slice.copies), configuration(slice))
        #expect(estimate >= slice.takes && estimate <= max(300, 2.25 * slice.takes), "\(Int(estimate)) MB for a slice that takes \(Int(slice.takes))")
    }

    @Test("Where the estimate is known to be too high, it's enough, and at most 4 times as much", arguments: tooHigh)
    fileprivate func enough(_ slice: Slice) async throws {
        let estimate = try await estimate(Plate.Model(mesh: mesh(slice), name: "part", copies: slice.copies), configuration(slice))
        #expect(estimate >= slice.takes && estimate <= 4 * slice.takes, "\(Int(estimate)) MB for a slice that takes \(Int(slice.takes))")
    }

    /// PrusaSlicer has one table for each layer that it fills at the moment, and three of this panel's
    /// layers have a large one. The estimate counts one more than there are threads.
    @Test("With one thread, a panel with many holes needs less")
    func fewerThreads() async throws {
        func estimate(threads: Int) async throws -> Double {
            let slice = Slice(.panel(.squares, across: 40, height: 4), 200, threads: threads, takes: 0)
            return try await self.estimate(Plate.Model(mesh: mesh(slice), name: "part"), configuration(slice))
        }
        let one = try await estimate(threads: 1), two = try await estimate(threads: 2), six = try await estimate(threads: 6)
        #expect(one < 0.9 * two && two == six, "\(one) MB, \(two) MB and \(six) MB")
    }

    /// People set far more walls than fit to make a part solid. An estimate can't be cancelled, so its time
    /// mustn't grow with them. The fastest of five counts, taken in turn, since other tests run beside this one.
    @Test("Walls that don't fit change neither the estimate nor its time")
    func moreWallsThanFit() async throws {
        let panel = Plate.Model(mesh: panel(200, .squares, across: 40, height: 4), name: "panel")
        func estimate(walls: Int) async throws -> (megabytes: Double, time: Duration) {
            let start = ContinuousClock.now
            return (try await self.estimate(panel, ["perimeters": "\(walls)"]), ContinuousClock.now - start)
        }
        _ = try await estimate(walls: 2)        // reads the profiles
        var some: [Duration] = [], many: [Duration] = []
        for _ in 1...5 {
            let few = try await estimate(walls: 99), most = try await estimate(walls: 10_000)
            #expect(most.megabytes == few.megabytes)
            some.append(few.time)
            many.append(most.time)
        }
        // On a Mac, 99 walls take 0.19 s and 10,000 take 0.15 s. Going through every wall at each corner takes
        // 1.4 s for 10,000, seven times as long as for 99.
        let fastest = try #require(some.min())
        #expect(try #require(many.min()) < fastest * 3, "\(many) with 10,000 walls, \(some) with 99")
    }

    @Test("A scarf seam along walls that don't fit takes nothing")
    func scarfOnWallsThatDontFit() async throws {
        let some = try await estimate(Prusa.cube(20), scarf + ["perimeters": "99"])
        let many = try await estimate(Prusa.cube(20), scarf + ["perimeters": "1000"])
        #expect(many == some)
    }

    /// A square top, 2.5 mm thick, on a leg that ends 2 mm below its upper side.
    private func table(width: Float, height: Float) -> Plate.Mesh {
        let half = width / 2
        let leg = Prusa.box([-3, -3, 0], [3, 3, height]), top = Prusa.box([-half, -half, height - 0.5], [half, half, height + 2])
        return joined(leg, top)
    }

    @Test("A part, its mirror image and its inside-out copy need the same, with supports too", arguments: ["cube", "table"])
    func mirrored(shape: String) async throws {
        let mesh = shape == "cube" ? Prusa.box([-50, -50, 0], [50, 50, 100]) : table(width: 80, height: 60)
        let turned = turned(mesh)
        let mirror = Plate.Transform(scale: [-1, 1, 1])
        let part = try await estimate(Plate.Model(mesh: mesh, name: shape, transform: .identity), organic)
        for (what, copy) in [("mirrored", Plate.Model(mesh: mesh, name: shape, transform: mirror)),
                             ("inside out", Plate.Model(mesh: turned, name: shape)),
                             ("both", Plate.Model(mesh: turned, name: shape, transform: mirror))] {
            let other = try await estimate(copy, organic)
            #expect(abs(other - part) < 1, "\(what): \(other) MB, and \(part) MB as it is")
        }
    }

    /// The XL's print profile says 15%, and its tool profile for a 0.6 mm nozzle 20%.
    @Test("A tool's own infill density counts, as it does in the slice")
    func toolSetting() async throws {
        let printers = try await Prusa.library.printers(vendor: "Prusa", model: "XL")
        let printer = try #require(printers.first { $0.nozzleDiameter == 0.6 })
        let configuration = try await Prusa.configuration(printer), settings = try await Prusa.resolved(configuration)
        try #require(settings["fill_density"] == "15%" && settings["tool.fill_density"] == "20%")
        // An override replaces the tool's value too.
        var same = configuration, sparse = configuration
        same.overrides = ["fill_density": "20%"]
        sparse.overrides = ["fill_density": "15%"]
        let part = Prusa.cube(100), small = Prusa.cube(30)
        let own = try await estimate(part, configuration)
        #expect(try await own == estimate(part, same))
        #expect(try await own > estimate(part, sparse))

        func filament(_ configuration: SlicingSession.Configuration) async throws -> Double {
            try await Prusa.slice([small], configuration).document.moves.reduce(0) { $0 + max(0, Double($1.extrusion)) }
        }
        let used = try await filament(configuration), usedWithSame = try await filament(same), usedWithSparse = try await filament(sparse)
        #expect(abs(used - usedWithSame) < 0.1 && used > usedWithSparse + 1, "\(used) mm, \(usedWithSame) mm with 20%, \(usedWithSparse) mm with 15%")
    }

    @Test("With holes closed, a box needs as much as the solid cube it becomes", arguments: ["box", "chest"])
    func closedHoles(shape: String) async throws {
        let gyroid = ["fill_pattern": "gyroid"] + closed
        let size: Float = 100, box = openBox(size, walls: 3)
        let chest = joined(Prusa.box([0, 0, 0], SIMD3(repeating: size)), turned(Prusa.box([3, 3, 3], SIMD3(repeating: size - 3))))
        let cube = try await estimate(Prusa.cube(size), gyroid)
        let filled = try await estimate(Plate.Model(mesh: shape == "box" ? box : chest, name: shape), gyroid)
        #expect(abs(filled - cube) < 0.02 * cube, "\(filled) MB, and \(cube) MB for the cube")
    }

    /// PrusaSlicer's coordinates have 32 bits of a millionth of a millimeter, which end at 2,147 mm.
    /// These boxes lie across an end.
    @Test("A mesh far from the middle needs as much as the same one there", arguments: [2_100, -2_200, 6_400] as [Float])
    func farAway(distance: Float) async throws {
        let far = Prusa.box(SIMD3(repeating: distance), SIMD3(repeating: distance + 100))
        let near = try await estimate(Prusa.cube(100)), away = try await estimate(Plate.Model(mesh: far, name: "far"))
        #expect(abs(away - near) < 0.02 * near, "\(away) MB, and \(near) MB in the middle")
    }

    @Test("A part that's larger than any printer needs more than one that fits")
    func tooLarge() async throws {
        let fits = try await estimate(Prusa.cube(200)), tooLarge = try await estimate(Prusa.cube(10_000))
        #expect(tooLarge > 10 * fits, "\(tooLarge) MB, and \(fits) MB for the cube that fits")
    }

    @Test("A part with a shell that's inside out needs as much as one that's right")
    func insideOut() async throws {
        let whole = try await estimate(Plate.Model(mesh: pair(60, isTurned: false), name: "pair"))
        let turned = try await estimate(Plate.Model(mesh: pair(60, isTurned: true), name: "pair"))
        #expect(abs(turned - whole) < 1, "\(turned) MB, and \(whole) MB when both face out")
        // Seen as a whole, the two would have no area, like a part that's ironed whole.
        let wholeIroned = try await estimate(Plate.Model(mesh: pair(60, isTurned: false), name: "pair"), ironed)
        let turnedIroned = try await estimate(Plate.Model(mesh: pair(60, isTurned: true), name: "pair"), ironed)
        #expect(abs(turnedIroned - wholeIroned) < 1, "ironed: \(turnedIroned) MB, and \(wholeIroned) MB when both face out")
    }
}

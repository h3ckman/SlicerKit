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
    Slice(.panel(.holes, across: 40, height: 4), 200, takes: 3408), Slice(.panel(.holes, across: 20, height: 4), 200, takes: 747),
    Slice(.panel(.pins, across: 40, height: 8), 200, takes: 1369), Slice(.panel(.letters, across: 20, height: 4), 200, takes: 752),
    Slice(.panel(.letters, across: 40, height: 4), 200, takes: 2693), Slice(.panel(.holes, across: 4, height: 4), 20, copies: 64, takes: 1100),
    Slice(.panel(.holes, across: 40, height: 4), 200, solid("rectilinear"), takes: 3366),
    Slice(.panel(.holes, across: 40, height: 4), 200, ["perimeters": "4"], takes: 3851),
    Slice(.panel(.holes, across: 40, height: 20), 200, takes: 12803),
    Slice(.panel(.holes, across: 20, height: 10), 100, ["fill_pattern": "gyroid"], takes: 1498),
    Slice(.panel(.holes, across: 20, height: 4), 100, nozzle: 0.25, takes: 1426),
    Slice(.panel(.pins, across: 20, height: 20), 100, ["layer_height": "0.1"], takes: 1544),
    Slice(.panel(.holes, across: 20, height: 5), 200, ironed, takes: 976),
    Slice(.panel(.holes, across: 10, height: 100), 50, takes: 3044), Slice(.scan(rings: 100), 40, copies: 9, takes: 1330),
    Slice(.panel(.holes, across: 20, height: 4), 200, ["gcode_resolution": "0"], takes: 903),
    Slice(.panel(.slots, across: 40, height: 4), 200, takes: 451),
    Slice(.panel(.squares, across: 40, height: 4), 200, takes: 3655), Slice(.panel(.squares, across: 30, height: 4), 200, takes: 1273),
    Slice(.panel(.squares, across: 20, height: 4), 200, takes: 597), Slice(.panel(.squares, across: 40, height: 1), 200, takes: 2619),
    Slice(.panel(.holes, across: 40, height: 1), 200, takes: 1484),
    Slice(.panel(.roundSlots, across: 40, height: 3), 200, takes: 503), Slice(.panel(.hexagons, across: 25, height: 4), 200, takes: 1086),
    Slice(.panel(.posts, across: 30, height: 20), 150, takes: 768), Slice(.wall(.squares, across: 25, thickness: 3), 125, takes: 321),
    Slice(.bracket(thickness: 6), 80, takes: 150), Slice(.tray(.squares, across: 25, height: 30), 125, takes: 939),
    Slice(.panel(.holes, across: 40, height: 4), 200, ironed, takes: 3710), Slice(.panel(.squares, across: 40, height: 4), 200, ["ironing": "1", "ironing_type": "top"], takes: 3659),
    Slice(.panel(.squares, across: 40, height: 1), 200, threads: 2, takes: 1710),
    Slice(.panel(.squares, across: 40, height: 1), 200, threads: 1, takes: 1827),
    Slice(.panel(.squares, across: 30, height: 5), 200, ["solid_infill_every_layers": "2"], takes: 1888),
    Slice(.lid(.squares, across: 25, height: 30), 125, organic, takes: 1738), Slice(.lid(.holes, across: 25, height: 30), 125, snug, takes: 1187),
    Slice(.panel(.squares, across: 40, height: 4), 200, plainTops, takes: 2440), Slice(.panel(.squares, across: 40, height: 1), 200, plainTops, takes: 918),
    // More walls than fit, and sharp inner corners in the outline itself
    Slice(.panel(.squares, across: 4, height: 30), 100, takes: 280),
    Slice(.panel(.squares, across: 4, height: 30), 100, ["perimeters": "20"], takes: 1497),
    Slice(.panel(.squares, across: 4, height: 30), 100, ["perimeters": "99"], takes: 2406),
    Slice(.panel(.holes, across: 4, height: 30), 100, ["perimeters": "20"], takes: 1282),
    Slice(.panel(.holes, across: 4, height: 30), 100, ["perimeters": "99"], takes: 1879),
    Slice(.panel(.holes, across: 10, height: 30), 100, ["perimeters": "99"], takes: 3603),
    Slice(.ball(rings: 200), 100, ["perimeters": "99"], takes: 4681), Slice(.cube, 100, ["perimeters": "99"], takes: 357),
    Slice(.scan(rings: 200), 60, ["perimeters": "99"], takes: 2316),
    Slice(.ball(rings: 25), 100, ["perimeters": "99"], takes: 3286), Slice(.ball(rings: 40), 100, ["perimeters": "99"], takes: 3880),
    Slice(.ball(rings: 60), 100, ["perimeters": "99"], takes: 4365), Slice(.ball(rings: 40), 60, ["perimeters": "99"], takes: 1325),
    Slice(.ball(rings: 40), 100, ["perimeters": "20"], takes: 1362),
    Slice(.comb(fins: 40, height: 100), 100, ["fill_density": "0%"], takes: 451), Slice(.comb(fins: 20, height: 100), 100, takes: 700),
    Slice(.ball(rings: 40), 20, takes: 182), Slice(.ball(rings: 40), 50, takes: 257), Slice(.ball(rings: 200), 50, takes: 439),
    Slice(.ball(rings: 500), 50, takes: 817), Slice(.ball(rings: 12), 100, takes: 323), Slice(.ball(rings: 40), 100, takes: 466),
    Slice(.ball(rings: 40), 100, ["perimeters": "6"], takes: 703), Slice(.ball(rings: 200), 100, takes: 756),
    Slice(.ball(rings: 200), 100, ["perimeters": "10"], takes: 1434),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.1"], takes: 1185),
    Slice(.ball(rings: 200), 100, ["layer_height": "0.07", "first_layer_height": "0.2"], takes: 1649),
    Slice(.ball(rings: 200), 150, takes: 1223), Slice(.ball(rings: 40), 60, copies: 9, takes: 1221),
    Slice(.cube, 50, takes: 148), Slice(.cube, 100, takes: 214), Slice(.cube, 200, takes: 357),
    // Infill patterns
    Slice(.cube, 100, ["fill_pattern": "line"], takes: 169), Slice(.cube, 100, ["fill_pattern": "cubic"], takes: 210),
    Slice(.cube, 100, ["fill_pattern": "triangles"], takes: 193), Slice(.cube, 100, ["fill_pattern": "concentric"], takes: 179),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric"], takes: 1029),
    Slice(.ball(rings: 200), 100, ["fill_pattern": "concentric", "fill_density": "60%"], takes: 2307),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "5%"], takes: 150),
    Slice(.cube, 60, ["fill_pattern": "honeycomb", "fill_density": "60%"], takes: 1751),
    Slice(.cube, 100, ["fill_pattern": "honeycomb"], takes: 629), Slice(.cube, 150, ["fill_pattern": "honeycomb"], takes: 1845),
    Slice(.cube, 200, ["fill_pattern": "honeycomb"], takes: 3698),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "5%"], takes: 248),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "fill_density": "60%"], takes: 1739),
    Slice(.cube, 60, ["fill_pattern": "gyroid", "layer_height": "0.1"], takes: 748),
    Slice(.cube, 100, ["fill_pattern": "gyroid"], takes: 1709), Slice(.cube, 150, ["fill_pattern": "gyroid"], takes: 4799),
    Slice(.cube, 200, ["fill_pattern": "gyroid"], takes: 11978),
    Slice(.ball(rings: 40), 60, copies: 9, ["fill_pattern": "gyroid"], takes: 2236),
    Slice(.cube, 100, ["fill_pattern": "3dhoneycomb"], takes: 933), Slice(.cube, 100, ["fill_pattern": "hilbertcurve"], takes: 553),
    Slice(.cube, 100, ["fill_pattern": "archimedeanchords"], takes: 651),
    Slice(.cube, 20, copies: 40, ["fill_pattern": "archimedeanchords"], takes: 562),
    Slice(.cube, 10, copies: 100, ["fill_pattern": "archimedeanchords", "fill_density": "30%"], takes: 461),
    Slice(.cube, 100, ["fill_pattern": "octagramspiral"], takes: 283),
    Slice(.cube, 200, ["fill_pattern": "3dhoneycomb"], takes: 6525), Slice(.cube, 200, ["fill_pattern": "hilbertcurve"], takes: 3282),
    Slice(.cube, 200, ["fill_pattern": "archimedeanchords"], takes: 2980),
    Slice(.cube, 200, ["fill_pattern": "octagramspiral"], takes: 636),
    // Solid layers, their patterns, and ironing
    Slice(.cube, 200, ["fill_pattern": "rectilinear", "fill_density": "100%"], takes: 1008),
    Slice(.cube, 200, ["solid_infill_every_layers": "2"], takes: 625),
    Slice(.ball(rings: 200), 100, ["top_solid_layers": "12", "bottom_solid_layers": "12"], takes: 938),
    Slice(.ball(rings: 200), 150, ["top_solid_layers": "12", "bottom_solid_layers": "12"], takes: 1654),
    Slice(.cube, 100, hilbert, takes: 306), Slice(.cube, 200, hilbert, takes: 641), Slice(.cube, 50, copies: 9, hilbert, takes: 404),
    Slice(.ball(rings: 200), 100, ironed, takes: 1306), Slice(.ball(rings: 200), 150, ironed, takes: 2380),
    Slice(.ball(rings: 40), 60, copies: 9, ironed, takes: 3013),
    Slice(.ball(rings: 200), 100, ironed + ["layer_height": "0.1"], takes: 2077),
    Slice(.ball(rings: 200), 100, ironed + ["ironing_spacing": "0.2"], takes: 994),
    // Fuzzy skin and scarf seams
    Slice(.cube, 100, ["fuzzy_skin": "external"], takes: 456),
    Slice(.cube, 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.4"], takes: 630),
    Slice(.cube, 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.2"], takes: 1166),
    Slice(.cube, 200, ["fuzzy_skin": "external"], takes: 1229),
    Slice(.cube, 60, copies: 4, ["fuzzy_skin": "external", "layer_height": "0.1"], takes: 1052),
    Slice(.ball(rings: 200), 100, ["fuzzy_skin": "external", "fuzzy_skin_point_dist": "0.3"], takes: 1023),
    Slice(.scan(rings: 200), 60, ["fuzzy_skin": "external"], takes: 713),
    Slice(.cube, 100, scarf, takes: 433), Slice(.cube, 100, scarf + ["scarf_seam_on_inner_perimeters": "0"], takes: 303),
    Slice(.cube, 100, scarf + ["scarf_seam_max_segment_length": "0.5"], takes: 711), Slice(.cube, 200, scarf, takes: 1498),
    Slice(.cube, 40, copies: 16, scarf + ["scarf_seam_entire_loop": "0"], takes: 309), Slice(.ball(rings: 40), 100, scarf, takes: 706),
    // Fine texture, and outlines that aren't smoothed
    Slice(.scan(rings: 300), 40, takes: 704), Slice(.scan(rings: 200), 60, takes: 706), Slice(.scan(rings: 400), 60, takes: 1211),
    Slice(.scan(rings: 200), 60, ["perimeters": "6"], takes: 989), Slice(.scan(rings: 200), 60, ["fill_pattern": "gyroid"], takes: 838),
    Slice(.scan(rings: 260), 100, takes: 1642), Slice(.scan(rings: 400), 100, takes: 1930),
    Slice(.scan(rings: 400), 100, ["layer_height": "0.1"], takes: 3412),
    Slice(.ball(rings: 40), 100, ["gcode_resolution": "0"], takes: 642), Slice(.ball(rings: 500), 100, ["gcode_resolution": "0"], takes: 1520),
    Slice(.ball(rings: 200), 150, ["gcode_resolution": "0"], takes: 1692), Slice(.scan(rings: 200), 60, ["gcode_resolution": "0"], takes: 1063),
    Slice(.scan(rings: 400), 100, ["gcode_resolution": "0"], takes: 3390),
    // Supports
    Slice(.ball(rings: 200), 100, organic, takes: 907), Slice(.ball(rings: 100), 150, organic, takes: 1384),
    Slice(.ball(rings: 40), 60, copies: 9, organic, takes: 1443),
    Slice(.table(height: 30), 40, organic, takes: 260), Slice(.table(height: 120), 40, organic, takes: 311),
    Slice(.table(height: 60), 80, organic, takes: 703), Slice(.table(height: 120), 80, organic, takes: 725),
    Slice(.table(height: 60), 120, organic, takes: 1281), Slice(.table(height: 200), 180, organic, takes: 2684),
    Slice(.table(height: 60), 60, copies: 6, organic, takes: 1778),
    Slice(.table(height: 60), 80, organic + ["layer_height": "0.1"], takes: 1270),
    Slice(.table(height: 60), 80, organic + ["layer_height": "0.3"], takes: 480),
    Slice(.table(height: 60), 100, organic + ["support_tree_angle": "20", "support_tree_angle_slow": "15"], takes: 1330),
    Slice(.table(height: 60), 100, organic + ["support_tree_branch_diameter_double_wall": "1"], takes: 1232),
    Slice(.table(height: 60), 100, organic + ["support_tree_branch_distance": "0.5", "support_tree_top_rate": "60%"], takes: 1228),
    Slice(.table(height: 60), 80, snug, takes: 161), Slice(.table(height: 200), 180, snug, takes: 283),
    Slice(.table(height: 200), 180, snug + ["support_material_style": "grid", "support_material_spacing": "0.5"], takes: 372),
    Slice(.ball(rings: 100), 100, snug, takes: 656), Slice(.ball(rings: 200), 150, snug, takes: 1303),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb"], takes: 341),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb", "layer_height": "0.1"], takes: 379),
    Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb", "support_material_spacing": "1"], takes: 831),
    Slice(.table(height: 200), 180, snug + ["support_material_pattern": "honeycomb"], takes: 2867),
    // Many short infill lines: in thin walls, in small parts, and in every pattern
    Slice(.box(walls: 3), 200, takes: 434), Slice(.box(walls: 3), 200, ["fill_density": "100%"], takes: 1690),
    Slice(.box(walls: 3), 100, ["fill_density": "100%"], takes: 552), Slice(.cube, 20, copies: 64, ["fill_density": "100%"], takes: 868),
    Slice(.ball(rings: 40), 100, ["fill_density": "100%"], takes: 660), Slice(.cube, 100, ["top_solid_layers": "500"], takes: 373),
    Slice(.box(walls: 3), 200, ["fill_pattern": "honeycomb"], takes: 678), Slice(.box(walls: 3), 200, ["fill_pattern": "gyroid"], takes: 780),
    Slice(.box(walls: 3), 100, solid("rectilinear"), takes: 525), Slice(.box(walls: 3), 200, dense("rectilinear"), takes: 861),
    Slice(.box(walls: 3), 100, solid("alignedrectilinear"), takes: 530), Slice(.box(walls: 3), 200, dense("alignedrectilinear"), takes: 885),
    Slice(.box(walls: 3), 100, solid("zigzag"), takes: 537), Slice(.box(walls: 3), 200, dense("zigzag"), takes: 881),
    Slice(.box(walls: 3), 100, solid("line"), takes: 538), Slice(.box(walls: 3), 200, dense("line"), takes: 850),
    Slice(.box(walls: 3), 100, solid("triangles"), takes: 851), Slice(.box(walls: 3), 200, dense("triangles"), takes: 1414),
    Slice(.box(walls: 3), 100, solid("stars"), takes: 675), Slice(.box(walls: 3), 200, dense("stars"), takes: 1576),
    Slice(.box(walls: 3), 100, solid("cubic"), takes: 773),
    Slice(.box(walls: 3), 100, solid("adaptivecubic"), takes: 572), Slice(.box(walls: 3), 200, dense("adaptivecubic"), takes: 711),
    Slice(.box(walls: 3), 100, solid("concentric"), takes: 204), Slice(.box(walls: 3), 200, dense("concentric"), takes: 209),
    Slice(.box(walls: 3), 100, solid("supportcubic"), takes: 272), Slice(.box(walls: 3), 200, dense("supportcubic"), takes: 350),
    Slice(.box(walls: 3), 100, solid("lightning"), takes: 275), Slice(.box(walls: 3), 200, dense("lightning"), takes: 394),
    Slice(.box(walls: 3), 100, solid("honeycomb"), takes: 1567), Slice(.box(walls: 3), 200, dense("honeycomb"), takes: 2361),
    Slice(.box(walls: 3), 100, solid("3dhoneycomb"), takes: 2189), Slice(.box(walls: 3), 200, dense("3dhoneycomb"), takes: 1929),
    Slice(.box(walls: 3), 100, solid("gyroid"), takes: 1399), Slice(.box(walls: 3), 200, dense("gyroid"), takes: 2042),
    Slice(.box(walls: 3), 100, solid("hilbertcurve"), takes: 1772), Slice(.box(walls: 3), 200, dense("hilbertcurve"), takes: 1907),
    Slice(.box(walls: 3), 100, solid("octagramspiral"), takes: 927), Slice(.box(walls: 3), 200, dense("octagramspiral"), takes: 1221),
    // The patterns of straight lines in solid parts and round ones
    Slice(.cube, 200, ["fill_pattern": "line"], takes: 334), Slice(.cube, 200, solid("line"), takes: 976),
    Slice(.cube, 200, ["fill_pattern": "cubic"], takes: 369), Slice(.cube, 200, solid("cubic"), takes: 2526),
    Slice(.cube, 200, ["fill_pattern": "triangles"], takes: 385), Slice(.cube, 200, solid("triangles"), takes: 3263),
    Slice(.cube, 200, ["fill_pattern": "stars"], takes: 388), Slice(.cube, 200, solid("stars"), takes: 1833),
    Slice(.cube, 200, ["fill_pattern": "adaptivecubic"], takes: 379), Slice(.cube, 200, solid("adaptivecubic"), takes: 2299),
    Slice(.cube, 200, ["fill_pattern": "lightning"], takes: 429), Slice(.cube, 200, solid("lightning"), takes: 1718),
    Slice(.cube, 200, ["fill_pattern": "supportcubic"], takes: 254), Slice(.cube, 200, solid("supportcubic"), takes: 417),
    Slice(.ball(rings: 40), 100, dense("line"), takes: 485), Slice(.ball(rings: 40), 100, dense("cubic"), takes: 511),
    Slice(.ball(rings: 40), 100, dense("triangles"), takes: 540), Slice(.ball(rings: 40), 100, dense("stars"), takes: 498),
    Slice(.ball(rings: 40), 100, dense("adaptivecubic"), takes: 571), Slice(.ball(rings: 40), 100, dense("supportcubic"), takes: 521),
    Slice(.ball(rings: 40), 100, dense("lightning"), takes: 550),
    // Ironing of whole layers
    Slice(.box(walls: 1.2), 100, ironed, takes: 1626), Slice(.cube, 200, ironed + ["fill_density": "100%"], takes: 4927),
    Slice(.ball(rings: 40), 100, ironed + ["fill_density": "100%"], takes: 1203),
    Slice(.cube, 100, ironed + ["solid_infill_every_layers": "1"], takes: 1053), Slice(.cube, 100, ironed + ["top_solid_layers": "500"], takes: 1059),
    Slice(.cube, 8, copies: 100, ironed + ["solid_infill_below_area": "70"], takes: 852),
    Slice(.hollow(wall: 3), 100, ironed, takes: 1846), Slice(.hollow(wall: 1.2), 100, ironed, takes: 1596),
    // A cavity, and a shell that's inside out by mistake
    Slice(.hollow(wall: 3), 100, takes: 698), Slice(.hollow(wall: 3), 100, ["fill_pattern": "gyroid"], takes: 733),
    Slice(.pair(isTurned: false), 60, ["fill_pattern": "gyroid"], takes: 732), Slice(.pair(isTurned: true), 60, ["fill_pattern": "gyroid"], takes: 733),
    // Small areas made solid
    Slice(.cube, 20, copies: 64, ["solid_infill_below_area": "500"], takes: 838),
    Slice(.cube, 8, copies: 100, ["solid_infill_below_area": "70"], takes: 358),
    // Holes and cavities that the slicing mode fills up
    Slice(.chest(walls: 3), 100, ["fill_pattern": "gyroid"], takes: 312), Slice(.chest(walls: 3), 100, ["fill_pattern": "gyroid"] + closed, takes: 1759),
    Slice(.box(walls: 3), 100, ["fill_pattern": "gyroid"] + closed, takes: 1748), Slice(.hollow(wall: 3), 100, ["fill_pattern": "gyroid"] + closed, takes: 1212),
    // Solid layers under slopes
    Slice(.ball(rings: 12), 100, thick, takes: 444), Slice(.ball(rings: 12), 150, thick, takes: 734), Slice(.ball(rings: 12), 150, takes: 466),
    Slice(.ball(rings: 40), 100, thick, takes: 575), Slice(.lens(height: 30), 150, takes: 466), Slice(.lens(height: 30), 150, thick, takes: 523),
    Slice(.lens(height: 30), 150, ["ironing": "1", "ironing_type": "top"], takes: 605), Slice(.lens(height: 30), 150, ironed, takes: 1056),
    // Lines that are narrower or wider than the profile's
    Slice(.cube, 200, ["fill_pattern": "honeycomb"] + narrow, takes: 7767), Slice(.cube, 100, ["fill_pattern": "gyroid"] + narrow, takes: 3575),
    Slice(.box(walls: 3), 200, ["fill_density": "100%"] + narrow, takes: 3085), Slice(.cube, 100, hilbert + narrow, takes: 362),
    Slice(.cube, 100, ["top_solid_layers": "500"] + narrow, takes: 490), Slice(.table(height: 60), 100, snug + ["support_material_pattern": "honeycomb"] + narrow, takes: 396),
    Slice(.cube, 200, ["fill_pattern": "honeycomb", "infill_extrusion_width": "0.7"], takes: 1786),
    Slice(.cube, 100, ["fill_pattern": "gyroid", "infill_extrusion_width": "0.7"], takes: 934),
    // Places too narrow for infill, supports close to the bed, and gentle slopes with another nozzle
    Slice(.box(walls: 1.2), 100, ["fill_density": "100%"], takes: 190), Slice(.box(walls: 2), 150, ["fill_density": "100%"], takes: 228),
    Slice(.lens(height: 10), 200, organic, takes: 732), Slice(.lens(height: 15), 120, nozzle: 0.25, takes: 499),
    Slice(.lens(height: 15), 120, nozzle: 0.25, ironed, takes: 1019), Slice(.lens(height: 60), 200, thick, takes: 889),
    Slice(.ball(rings: 40), 120, ["solid_infill_every_layers": "3"], takes: 594), Slice(.hollow(wall: 2), 90, ironed + closed, takes: 961),
    Slice(.box(walls: 3), 200, dense("cubic"), takes: 1409),
    // Many lines that cross each other, in one part and in copies of it
    Slice(.box(walls: 3), 200, solid("triangles"), takes: 5459), Slice(.box(walls: 3), 200, solid("stars"), takes: 3376),
    Slice(.box(walls: 3), 200, solid("cubic"), takes: 4142), Slice(.box(walls: 3), 200, solid("adaptivecubic"), takes: 2114),
    Slice(.box(walls: 3), 200, ["fill_density": "70%", "fill_pattern": "triangles"], takes: 2981),
    Slice(.box(walls: 3), 150, solid("triangles"), takes: 2103), Slice(.box(walls: 3), 100, copies: 4, solid("triangles"), takes: 2283),
    Slice(.cube, 20, copies: 64, solid("triangles"), takes: 969), Slice(.cube, 100, nozzle: 0.25, solid("triangles"), takes: 2062),
    Slice(.cube, 100, copies: 2, nozzle: 0.25, solid("triangles"), takes: 2873), Slice(.cube, 100, copies: 4, nozzle: 0.25, solid("triangles"), takes: 4347),
    Slice(.box(walls: 3), 100, nozzle: 0.25, solid("triangles"), takes: 4113),
    Slice(.box(walls: 3), 100, nozzle: 0.25, ["fill_density": "70%", "fill_pattern": "triangles"], takes: 1895),
    Slice(.box(walls: 6), 200, nozzle: 0.8, solid("triangles"), takes: 1084),
    // Other nozzles
    Slice(.box(walls: 3), 100, nozzle: 0.25, takes: 405), Slice(.box(walls: 3), 100, nozzle: 0.25, ["fill_density": "100%"], takes: 1220),
    Slice(.box(walls: 3), 100, nozzle: 0.25, ["fill_pattern": "gyroid"], takes: 757),
    Slice(.box(walls: 3), 100, nozzle: 0.25, dense("honeycomb"), takes: 2172), Slice(.box(walls: 3), 100, nozzle: 0.25, dense("3dhoneycomb"), takes: 1982),
    Slice(.box(walls: 3), 100, nozzle: 0.25, dense("hilbertcurve"), takes: 2030),
    Slice(.box(walls: 3), 100, nozzle: 0.25, dense("octagramspiral"), takes: 1034), Slice(.box(walls: 0.75), 100, nozzle: 0.25, ironed, takes: 2683),
    Slice(.cube, 100, nozzle: 0.25, ["fill_density": "100%"], takes: 925), Slice(.cube, 100, nozzle: 0.25, ["fill_pattern": "gyroid"], takes: 4990),
    Slice(.cube, 60, nozzle: 0.25, dense("honeycomb"), takes: 3303), Slice(.ball(rings: 200), 60, nozzle: 0.25, takes: 686),
    Slice(.box(walls: 6), 200, nozzle: 0.8, ["fill_density": "100%"], takes: 588),
    Slice(.box(walls: 6), 200, nozzle: 0.8, ["fill_pattern": "gyroid"], takes: 363),
    Slice(.box(walls: 6), 200, nozzle: 0.8, dense("honeycomb"), takes: 832), Slice(.box(walls: 6), 200, nozzle: 0.8, dense("hilbertcurve"), takes: 854),
    Slice(.box(walls: 6), 200, nozzle: 0.8, dense("octagramspiral"), takes: 588), Slice(.box(walls: 2.4), 150, nozzle: 0.8, ironed, takes: 1749),
    Slice(.cube, 200, nozzle: 0.8, ["fill_density": "100%"], takes: 445), Slice(.cube, 200, nozzle: 0.8, ["fill_pattern": "gyroid"], takes: 1956),
    Slice(.ball(rings: 200), 150, nozzle: 0.8, takes: 573),
]

/// The slices whose estimate is more than 2.25 times too high, or nearly: a long spiral in thin walls,
/// signs with small letters, many square holes with more walls than fit, many thin fins, and cylinders.
/// The notes name them.
private let tooHigh: [Slice] = [
    Slice(.box(walls: 3), 100, solid("archimedeanchords"), takes: 596), Slice(.box(walls: 3), 200, dense("archimedeanchords"), takes: 1163),
    Slice(.panel(.letters, across: 20, height: 3), 100, nozzle: 0.25, takes: 674), Slice(.panel(.letters, across: 10, height: 6), 60, copies: 9, takes: 857),
    Slice(.panel(.squares, across: 10, height: 30), 100, ["perimeters": "99"], takes: 3538), Slice(.comb(fins: 40, height: 100), 100, takes: 528),
    Slice(.cylinder(sides: 100), 100, takes: 273), Slice(.cylinder(sides: 100), 100, ["perimeters": "20"], takes: 708),
    Slice(.cylinder(sides: 100), 100, ["perimeters": "99"], takes: 2264),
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

    /// Prints how a slice ends when the app may use only so much, and the most that it took. As with
    /// ``takes()``, there's one slice for each process.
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
            var highest = 0.0
            while !Task.isCancelled {
                highest = max(highest, try Footprint.read().now - before)
                try? await Task.sleep(for: .milliseconds(1))
            }
            return highest
        }
        try session.process(requests: [.gcode(to: output)])
        var progress = 0.0, end = "through"
        loop: for try await event in session.outputs {
            switch event {
            case .requestProgress(_, let fraction): progress = fraction
            case .requestError(_, SlicingSession.Error.insufficientMemory): end = "stopped at \(Int((progress * 100).rounded()))%"
            case .requestError(_, let error): throw error
            case .processingComplete, .processingCancelled: break loop
            default: continue
            }
        }
        readings.cancel()
        let highest = try await readings.value
        print("LIMIT \(slice.testDescription): \(end), took \(Int(highest)) MB of \(Int(limit)) MB")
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
    /// mustn't grow with them.
    @Test("Walls that don't fit change neither the estimate nor its time")
    func moreWallsThanFit() async throws {
        let panel = Plate.Model(mesh: panel(200, .squares, across: 40, height: 4), name: "panel")
        func estimate(walls: Int) async throws -> (megabytes: Double, time: Duration) {
            let start = ContinuousClock.now
            return (try await self.estimate(panel, ["perimeters": "\(walls)"]), ContinuousClock.now - start)
        }
        _ = try await estimate(walls: 2)        // reads the profiles
        let some = try await estimate(walls: 99), many = try await estimate(walls: 10_000)
        #expect(many.megabytes == some.megabytes)
        #expect(many.time < some.time * 2 + .seconds(1), "\(many.time) with 10,000 walls, \(some.time) with 99")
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

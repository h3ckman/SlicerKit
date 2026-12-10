// SPDX-License-Identifier: MPL-2.0
import Foundation

extension GCodeDocument {
    /// What a printed line is for: an outer wall, sparse infill, support, and so on.
    ///
    /// Slicers name their line types differently (OrcaSlicer's *Outer wall* is PrusaSlicer's
    /// *External perimeter* and Cura's `WALL-OUTER`); GCodeKit maps the names it knows onto
    /// the values below, so a preview colors the same line the same way whichever slicer
    /// wrote it. A name it doesn't know keeps the slicer's own text as its raw value.
    ///
    /// Extensible: compare against the known values, and expect new ones over time.
    public struct Feature: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public var description: String { rawValue }

        /// The outermost perimeter, the surface you see.
        public static let outerWall = Feature(rawValue: "outerWall")
        /// Perimeters inside the outer wall.
        public static let innerWall = Feature(rawValue: "innerWall")
        /// Walls printed over air, usually slower.
        public static let overhangWall = Feature(rawValue: "overhangWall")
        /// The infill pattern inside a part.
        public static let sparseInfill = Feature(rawValue: "sparseInfill")
        /// Fully solid layers inside a part, above and below sparse infill.
        public static let solidInfill = Feature(rawValue: "solidInfill")
        /// The solid layers that form the top of a part.
        public static let topSurface = Feature(rawValue: "topSurface")
        /// The solid layers that form the bottom of a part.
        public static let bottomSurface = Feature(rawValue: "bottomSurface")
        /// Lines spanning air between two supports, on the outside of a part.
        public static let bridge = Feature(rawValue: "bridge")
        /// Bridges inside a part, over sparse infill.
        public static let internalBridge = Feature(rawValue: "internalBridge")
        /// Thin lines that fill gaps between walls.
        public static let gapFill = Feature(rawValue: "gapFill")
        /// A second pass over top surfaces that smooths them.
        public static let ironing = Feature(rawValue: "ironing")
        /// A loop around the parts that primes the nozzle.
        public static let skirt = Feature(rawValue: "skirt")
        /// Lines around the first layer that help it stick.
        public static let brim = Feature(rawValue: "brim")
        /// Support structures.
        public static let support = Feature(rawValue: "support")
        /// The dense layers where support touches the part.
        public static let supportInterface = Feature(rawValue: "supportInterface")
        /// Layers between support and the part that ease removal.
        public static let supportTransition = Feature(rawValue: "supportTransition")
        /// A tower that primes the nozzle after a tool or color change.
        public static let primeTower = Feature(rawValue: "primeTower")
        /// Moves from the printer's start, end, or other custom G-code.
        public static let custom = Feature(rawValue: "custom")
        /// The file doesn't say.
        public static let unknown = Feature(rawValue: "unknown")

        /// Every known feature, in the order slicers list them in a legend.
        public static let allKnown: [Feature] = [
            .outerWall, .innerWall, .overhangWall, .sparseInfill, .solidInfill, .topSurface,
            .bottomSurface, .bridge, .internalBridge, .gapFill, .ironing, .skirt, .brim,
            .support, .supportInterface, .supportTransition, .primeTower, .custom, .unknown,
        ]

        /// Maps a slicer's line-type comment (`;TYPE:Outer wall`, `;TYPE:External perimeter`,
        /// `;TYPE:WALL-OUTER`, `; FEATURE: Outer wall`) to a feature.
        public init(slicerName: String) {
            let name = slicerName.trimmingCharacters(in: .whitespaces)
            self = Self.names[name.lowercased()] ?? Feature(rawValue: name)
        }

        /// Lowercased slicer names: OrcaSlicer and Bambu Studio, PrusaSlicer, Cura.
        private static let names: [String: Feature] = [
            // OrcaSlicer, Bambu Studio
            "outer wall": .outerWall, "inner wall": .innerWall, "overhang wall": .overhangWall,
            "sparse infill": .sparseInfill, "internal solid infill": .solidInfill,
            "top surface": .topSurface, "bottom surface": .bottomSurface, "bridge": .bridge,
            "internal bridge": .internalBridge, "gap infill": .gapFill, "ironing": .ironing,
            "skirt": .skirt, "brim": .brim, "support": .support, "support interface": .supportInterface,
            "support transition": .supportTransition, "prime tower": .primeTower, "custom": .custom,
            "undefined": .unknown,
            // PrusaSlicer
            "external perimeter": .outerWall, "perimeter": .innerWall, "overhang perimeter": .overhangWall,
            "internal infill": .sparseInfill, "solid infill": .solidInfill, "top solid infill": .topSurface,
            "bridge infill": .bridge, "gap fill": .gapFill, "skirt/brim": .skirt,
            "support material": .support, "support material interface": .supportInterface,
            "wipe tower": .primeTower,
            // Cura
            "wall-outer": .outerWall, "wall-inner": .innerWall, "skin": .solidInfill, "fill": .sparseInfill,
            "support-interface": .supportInterface, "support-infill": .support, "support-roof": .supportInterface,
            "support-floor": .supportInterface, "prime-tower": .primeTower,
        ]
    }
}

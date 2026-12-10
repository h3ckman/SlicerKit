// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A parsed G-code file: its header metadata and its moves, grouped into layers.
///
/// GCodeKit reads G-code from any slicer. It understands the header comments that
/// OrcaSlicer, PrusaSlicer, and Cura write (print time, filament, layer height) and the
/// linear moves (`G0`, `G1`) that make up the toolpath.
///
/// ```swift
/// let document = try await GCodeDocument(contentsOf: url)
/// print(document.metadata.estimatedDuration, document.layers.count)
/// ```
///
/// - Note: This is the M0 skeleton. It reads the whole file into memory.
///   TODO(M1): stream large files off the cooperative pool; arcs (`G2`/`G3`), inch units
///   (`G20`), firmware retraction (`G10`/`G11`), feature types (`;TYPE:`, `; FEATURE:`)
///   mapped across dialects, and layer markers (`;LAYER_CHANGE`, `;LAYER:`).
public struct GCodeDocument: Sendable, Hashable {
    /// What the slicer wrote about the file in its comments.
    public var metadata: Metadata
    /// The toolpath, one entry per printed height, bottom first.
    public var layers: [Layer]

    /// Creates a document from G-code text.
    public init(string: String) {
        var parser = Parser()
        for line in string.split(whereSeparator: \.isNewline) {
            parser.consume(line)
        }
        self = parser.finish()
    }

    /// Reads and parses the G-code file at `url`.
    public init(contentsOf url: URL) async throws {
        let data = try Data(contentsOf: url)
        self.init(string: String(decoding: data, as: UTF8.self))
    }

    init(metadata: Metadata, layers: [Layer]) {
        self.metadata = metadata
        self.layers = layers
    }
}

extension GCodeDocument {
    /// The slicer whose comment conventions a file follows.
    ///
    /// Extensible: compare against the known values, and expect new ones over time.
    public struct Dialect: RawRepresentable, Hashable, Sendable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let orcaSlicer = Dialect(rawValue: "orcaslicer")
        public static let prusaSlicer = Dialect(rawValue: "prusaslicer")
        public static let cura = Dialect(rawValue: "cura")
        /// No known generator comment was found.
        public static let unknown = Dialect(rawValue: "unknown")
    }

    /// Facts a slicer records in comments. Each is `nil` when the file doesn't say.
    public struct Metadata: Sendable, Hashable {
        /// The generator, for example `"OrcaSlicer 2.4.2"` or `"Cura_SteamEngine 5.7.0"`.
        public var generator: String?
        public var dialect: Dialect = .unknown
        /// The slicer's estimate of the print time (normal mode).
        public var estimatedDuration: Duration?
        /// Filament length in millimeters, summed over every extruder.
        public var filamentMillimeters: Double?
        /// Filament weight in grams, summed over every extruder.
        public var filamentGrams: Double?
        /// Layer height in millimeters.
        public var layerHeight: Double?
        /// The number of layers the slicer reports (``GCodeDocument/layers`` counts them itself).
        public var layerCount: Int?

        public init() {}
    }

    /// The moves printed at one height.
    public struct Layer: Sendable, Hashable {
        /// Height of the nozzle above the bed, in millimeters.
        public var z: Double
        /// Distance from the layer below (from the bed for the first layer), in millimeters.
        public var height: Double
        /// The layer's moves in file order, including the travel that leads into it.
        public var moves: [Move]

        public init(z: Double, height: Double, moves: [Move]) {
            self.z = z
            self.height = height
            self.moves = moves
        }
    }

    /// One linear move (`G0` or `G1`).
    public struct Move: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            /// The head moves without extruding.
            case travel
            /// The head moves while extruding.
            case extrusion
            /// Filament moves without the head moving in X or Y: a retraction or a prime.
            case retraction
        }

        public var kind: Kind
        /// Where the move starts and ends, in millimeters (absolute machine coordinates).
        public var start: SIMD3<Double>
        public var end: SIMD3<Double>
        /// Filament pushed (positive) or pulled (negative) during the move, in millimeters.
        public var extrusion: Double
        /// Feed rate in effect, in millimeters per minute, if one was set.
        public var feedRate: Double?

        public init(kind: Kind, start: SIMD3<Double>, end: SIMD3<Double>, extrusion: Double, feedRate: Double?) {
            self.kind = kind
            self.start = start
            self.end = end
            self.extrusion = extrusion
            self.feedRate = feedRate
        }
    }
}

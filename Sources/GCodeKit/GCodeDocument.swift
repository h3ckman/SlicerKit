// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A parsed G-code file: its header metadata and its moves, grouped into layers.
///
/// GCodeKit reads G-code from any slicer. It understands the header comments that
/// OrcaSlicer, PrusaSlicer, Bambu Studio, and Cura write (print time, filament, layer
/// height), their line-type comments (``Feature``), line widths and layer markers, and the
/// moves that make up the toolpath (`G0`–`G3`, fan, tool changes).
///
/// ```swift
/// let document = try await GCodeDocument(contentsOf: url)
/// print(document.metadata.estimatedDuration, document.layers.count, document.moves.count)
/// ```
///
/// Moves are stored in compact columns (about 40 bytes each), so a full plate of a few
/// million moves takes a little over 100 MB; ``layers`` and ``moves`` are views into them.
public struct GCodeDocument: Sendable {
    /// What the slicer wrote about the file in its comments.
    public var metadata: Metadata
    /// The toolpath, one entry per printed layer, bottom first. Layers follow the slicer's
    /// layer markers (`;LAYER_CHANGE`, `;LAYER:`) when the file has them, otherwise the
    /// height of the extrusions. Moves before the first layer (start G-code) belong to it,
    /// and moves after the last (end G-code) to the last.
    public private(set) var layers: [Layer]
    /// Every move in file order, including those of start and end G-code.
    public var moves: Moves { Moves(toolpath, 0..<toolpath.count) }

    package let toolpath: Toolpath

    /// Creates a document from G-code text.
    public init(string: String) {
        var parser = Parser()
        var text = string
        text.withUTF8 { parser.consume($0) }
        self = parser.finish()
    }

    /// Creates a document from G-code bytes.
    public init(data: Data) {
        var parser = Parser()
        parser.reserve(forBytes: data.count)
        data.withUnsafeBytes { parser.consume($0.bindMemory(to: UInt8.self)) }
        self = parser.finish()
    }

    /// Reads and parses the G-code file at `url`, a chunk at a time.
    ///
    /// Large files take a while (a 40 MB file, about 1.3 million moves, parses in well under
    /// a second on a recent iPhone); cancel the task to stop early.
    ///
    /// - Throws: file errors, or `CancellationError` if the task is cancelled.
    public init(contentsOf url: URL) async throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var parser = Parser()
        if let size = try? handle.seekToEnd() {
            parser.reserve(forBytes: Int(size))
            try handle.seek(toOffset: 0)
        }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            chunk.withUnsafeBytes { parser.consume($0.bindMemory(to: UInt8.self)) }
        }
        self = parser.finish()
    }

    /// Reads only what a slicer writes about the file, not its moves: the comments in the
    /// first `headBytes` and the last `tailBytes` of the file. OrcaSlicer and PrusaSlicer
    /// write a header (time, layers, thumbnails) and a footer (filament, settings); Cura
    /// writes everything at the top. Much faster than parsing the whole file, for lists.
    ///
    /// Blocking file I/O: call it off the main actor. Synchronous so it can run inside a
    /// file-coordination block (`NSFileCoordinator`), which iCloud-backed folders need.
    ///
    /// - Returns: the same ``Metadata`` the full parse gives for files laid out that way.
    public static func metadata(
        contentsOf url: URL,
        headBytes: Int = 512 * 1024,
        tailBytes: Int = 256 * 1024
    ) throws -> Metadata {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = Int(try handle.seekToEnd())
        try handle.seek(toOffset: 0)
        if size <= headBytes + tailBytes {
            return metadata(head: try handle.readToEnd() ?? Data(), tail: nil)
        }
        let head = try handle.read(upToCount: headBytes) ?? Data()
        try handle.seek(toOffset: UInt64(size - tailBytes))
        return metadata(head: head, tail: try handle.readToEnd() ?? Data())
    }

    /// The metadata in the comments of a file's first and last bytes, or of the whole file
    /// when `tail` is `nil`. Lines cut off where `head` ends and `tail` starts are skipped.
    static func metadata(head: Data, tail: Data?) -> Metadata {
        var parser = Parser()
        func feed(_ data: Data, dropFirstLine: Bool, dropLastLine: Bool) {
            var lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            if dropFirstLine, !lines.isEmpty { lines.removeFirst() }
            if dropLastLine, !lines.isEmpty { lines.removeLast() }
            for line in lines {
                // Comments only: the moves in a slice of the file would be out of context.
                guard let semicolon = line.firstIndex(of: ";"),
                      line[..<semicolon].allSatisfy(\.isWhitespace) else { continue }
                parser.consume(line[semicolon...])
            }
        }
        guard let tail else {
            feed(head, dropFirstLine: false, dropLastLine: false)
            return parser.currentMetadata
        }
        feed(head, dropFirstLine: false, dropLastLine: true)
        parser.abandonThumbnail()  // one cut off by the head limit must not eat the tail
        feed(tail, dropFirstLine: true, dropLastLine: false)
        return parser.currentMetadata
    }

    init(metadata: Metadata, layers: [Layer], toolpath: Toolpath) {
        self.metadata = metadata
        self.layers = layers
        self.toolpath = toolpath
    }
}

extension GCodeDocument: Hashable {
    public static func == (lhs: GCodeDocument, rhs: GCodeDocument) -> Bool {
        lhs.metadata == rhs.metadata && lhs.layers == rhs.layers && lhs.moves == rhs.moves
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(metadata)
        hasher.combine(layers.count)
        hasher.combine(moves)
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
        /// Filament diameter in millimeters (the first extruder's).
        public var filamentDiameter: Double?
        /// Nozzle diameter in millimeters (the first extruder's).
        public var nozzleDiameter: Double?
        /// The bed's printable outline in millimeters, from `printable_area` or `bed_shape`.
        public var bedShape: [SIMD2<Double>]?
        /// The machine's printable height in millimeters, from `printable_height` or
        /// `max_print_height`.
        public var printableHeight: Double?
        /// Each filament's color as the slicer wrote it (`#RRGGBB`), one per tool.
        public var filamentColors: [String] = []
        /// Previews embedded by the slicer, in file order (often a small and a large one).
        public var thumbnails: [Thumbnail] = []

        /// The thumbnail with the most pixels, if any.
        public var largestThumbnail: Thumbnail? { thumbnails.max { $0.width * $0.height < $1.width * $1.height } }

        public init() {}
    }

    /// A preview image a slicer embedded in the file's comments.
    public struct Thumbnail: Sendable, Hashable {
        public enum Format: String, Sendable, Hashable {
            case png, jpeg
            /// The "Quite OK Image" format; PrusaSlicer writes it for some printers.
            case qoi
        }

        public var format: Format
        public var width: Int
        public var height: Int
        /// The encoded image, as stored in the file.
        public var data: Data

        public init(format: Format, width: Int, height: Int, data: Data) {
            self.format = format
            self.width = width
            self.height = height
            self.data = data
        }
    }

    /// The moves printed at one height.
    public struct Layer: Sendable, Hashable {
        /// Height of the nozzle above the bed, in millimeters.
        public var z: Double
        /// Distance from the layer below (from the bed for the first layer), in millimeters.
        public var height: Double
        /// The layer's moves in file order, including the travel that leads into it.
        public var moves: Moves
        /// Where the layer's moves sit in the document's ``GCodeDocument/moves``.
        public var moveRange: Range<Int> { moves.range }

        /// Creates a layer from moves of your own.
        public init(z: Double, height: Double, moves: [Move]) {
            self.z = z
            self.height = height
            let toolpath = Toolpath(moves: moves)
            self.moves = Moves(toolpath, 0..<toolpath.count)
        }

        init(z: Double, height: Double, moves: Moves) {
            self.z = z
            self.height = height
            self.moves = moves
        }
    }

    /// One straight move. Arcs (`G2`, `G3`) are split into short moves.
    public struct Move: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            /// The head moves without extruding (wipes, which retract while moving, included).
            case travel
            /// The head moves while extruding.
            case extrusion
            /// Filament moves without the head moving in X or Y: a retraction or a prime.
            case retraction
        }

        public var kind: Kind
        /// Where the move starts and ends, in millimeters, in machine coordinates (`G92`
        /// offsets are undone, so the toolpath is where the nozzle really goes).
        public var start: SIMD3<Float>
        public var end: SIMD3<Float>
        /// Filament pushed (positive) or pulled (negative) during the move, in millimeters.
        public var extrusion: Float
        /// Feed rate in effect, in millimeters per minute, if one was set.
        public var feedRate: Float?
        /// What the line is for, from the slicer's line-type comments.
        public var feature: Feature
        /// Width of the extruded line in millimeters: the slicer's `;WIDTH:` comment, or
        /// worked out from the filament pushed. Zero for moves that don't extrude.
        public var width: Float
        /// Height of the extruded line in millimeters: the slicer's `;HEIGHT:` comment, or
        /// the layer height. Zero for moves that don't extrude.
        public var height: Float
        /// The part-cooling fan, from 0 (off) to 1 (full).
        public var fanSpeed: Float
        /// The tool (extruder) in use, from `T` commands.
        public var tool: Int
        /// The 1-based line in the file the move comes from.
        public var line: Int

        public init(kind: Kind, start: SIMD3<Float>, end: SIMD3<Float>, extrusion: Float, feedRate: Float?,
                    feature: Feature = .unknown, width: Float = 0, height: Float = 0, fanSpeed: Float = 0,
                    tool: Int = 0, line: Int = 0) {
            self.kind = kind
            self.start = start
            self.end = end
            self.extrusion = extrusion
            self.feedRate = feedRate
            self.feature = feature
            self.width = width
            self.height = height
            self.fanSpeed = fanSpeed
            self.tool = tool
            self.line = line
        }

        /// Length of the move in millimeters.
        public var length: Float { let d = end - start; return (d * d).sum().squareRoot() }
    }
}

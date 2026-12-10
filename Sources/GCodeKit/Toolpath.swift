// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Every move of a document in columns, about 40 bytes per move, so a full plate of a few
/// million moves fits in a phone's memory. Moves are continuous: move `i` runs from
/// `points[i]` to `points[i + 1]`. Shared by ``GCodeDocument``, its layers, and GCodeKitUI
/// (which copies the columns into GPU buffers without going through ``GCodeDocument/Move``).
package final class Toolpath: Sendable {
    /// A position in millimeters, packed to 12 bytes (Metal's `packed_float3`).
    package struct Point: Sendable, Hashable {
        package var x: Float
        package var y: Float
        package var z: Float
        package init(x: Float, y: Float, z: Float) { self.x = x; self.y = y; self.z = z }
        package var simd: SIMD3<Float> { SIMD3(x, y, z) }
    }

    package let points: [Point]
    /// ``GCodeDocument/Move/Kind`` as `Toolpath.travel`, `.extrusion`, or `.retraction`.
    package let kinds: [UInt8]
    /// Index into `featureTable`.
    package let features: [UInt8]
    package let featureTable: [GCodeDocument.Feature]
    package let widths: [Float]
    package let heights: [Float]
    /// Millimeters per minute; NaN until the file sets one.
    package let feedRates: [Float]
    package let extrusions: [Float]
    /// 0–255.
    package let fanSpeeds: [UInt8]
    package let tools: [UInt8]
    /// 1-based line in the file.
    package let lines: [UInt32]

    package static let travel: UInt8 = 0
    package static let extrusion: UInt8 = 1
    package static let retraction: UInt8 = 2

    package var count: Int { kinds.count }

    package init(points: [Point], kinds: [UInt8], features: [UInt8], featureTable: [GCodeDocument.Feature],
                 widths: [Float], heights: [Float], feedRates: [Float], extrusions: [Float],
                 fanSpeeds: [UInt8], tools: [UInt8], lines: [UInt32]) {
        precondition(points.count == kinds.count + 1 || (points.isEmpty && kinds.isEmpty))
        self.points = points
        self.kinds = kinds
        self.features = features
        self.featureTable = featureTable
        self.widths = widths
        self.heights = heights
        self.feedRates = feedRates
        self.extrusions = extrusions
        self.fanSpeeds = fanSpeeds
        self.tools = tools
        self.lines = lines
    }

    /// Builds columns from moves (for ``GCodeDocument/Layer/init(z:height:moves:)``).
    /// A move that doesn't start where the previous one ended gets a zero-width travel before it.
    package convenience init(moves: [GCodeDocument.Move]) {
        var builder = Builder()
        for move in moves { builder.append(move) }
        self.init(builder)
    }

    /// Takes the builder's columns, trimmed to size: the parser reserves for the file size,
    /// which can overshoot by half.
    package convenience init(_ builder: Builder) {
        func fit<T>(_ column: [T]) -> [T] {
            column.capacity > column.count + column.count / 8 + 4096 ? column.withUnsafeBufferPointer { Array($0) } : column
        }
        self.init(points: fit(builder.points), kinds: fit(builder.kinds), features: fit(builder.features),
                  featureTable: builder.featureTable, widths: fit(builder.widths), heights: fit(builder.heights),
                  feedRates: fit(builder.feedRates), extrusions: fit(builder.extrusions), fanSpeeds: fit(builder.fanSpeeds),
                  tools: fit(builder.tools), lines: fit(builder.lines))
    }

    static let empty = Toolpath(points: [], kinds: [], features: [], featureTable: [], widths: [], heights: [],
                                feedRates: [], extrusions: [], fanSpeeds: [], tools: [], lines: [])

    func move(at index: Int) -> GCodeDocument.Move {
        let rate = feedRates[index]
        let kind: GCodeDocument.Move.Kind = switch kinds[index] {
        case Self.extrusion: .extrusion
        case Self.retraction: .retraction
        default: .travel
        }
        return GCodeDocument.Move(
            kind: kind,
            start: points[index].simd,
            end: points[index + 1].simd,
            extrusion: extrusions[index],
            feedRate: rate.isNaN ? nil : rate,
            feature: featureTable[Int(features[index])],
            width: widths[index],
            height: heights[index],
            fanSpeed: Float(fanSpeeds[index]) / 255,
            tool: Int(tools[index]),
            line: Int(lines[index])
        )
    }

    /// Whether two ranges hold the same moves, column by column.
    func movesEqual(_ range: Range<Int>, _ other: Toolpath, _ otherRange: Range<Int>) -> Bool {
        guard range.count == otherRange.count else { return false }
        if self === other, range == otherRange { return true }
        let delta = otherRange.lowerBound - range.lowerBound
        for i in range where move(at: i) != other.move(at: i + delta) { return false }
        return true
    }

    /// Accumulates columns while parsing.
    package struct Builder {
        package var points: [Point] = []
        var kinds: [UInt8] = []
        var features: [UInt8] = []
        var featureTable: [GCodeDocument.Feature] = []
        var featureIndex: [GCodeDocument.Feature: UInt8] = [:]
        var widths: [Float] = []
        var heights: [Float] = []
        var feedRates: [Float] = []
        var extrusions: [Float] = []
        var fanSpeeds: [UInt8] = []
        var tools: [UInt8] = []
        var lines: [UInt32] = []

        package init() {}

        var count: Int { kinds.count }

        mutating func reserve(_ moves: Int) {
            points.reserveCapacity(moves + 1)
            for column in [\Builder.widths, \.heights, \.feedRates, \.extrusions] as [WritableKeyPath<Builder, [Float]>] {
                self[keyPath: column].reserveCapacity(moves)
            }
            for column in [\Builder.kinds, \.features, \.fanSpeeds, \.tools] as [WritableKeyPath<Builder, [UInt8]>] {
                self[keyPath: column].reserveCapacity(moves)
            }
            lines.reserveCapacity(moves)
        }

        mutating func featureNumber(_ feature: GCodeDocument.Feature) -> UInt8 {
            if let number = featureIndex[feature] { return number }
            guard featureTable.count < 255 else { return featureNumber(.unknown) }
            let number = UInt8(featureTable.count)
            featureTable.append(feature)
            featureIndex[feature] = number
            return number
        }

        /// Appends a move from `start` to `end`. The parser's moves are continuous; a gap gets
        /// a zero-width travel so the columns stay continuous.
        // swiftlint:disable:next function_parameter_count
        mutating func append(kind: UInt8, from start: SIMD3<Float>, to end: SIMD3<Float>, extrusion: Float,
                             feedRate: Float, feature: UInt8, width: Float, height: Float, fan: UInt8, tool: UInt8,
                             line: UInt32) {
            if let last = points.last {
                if last.simd != start {
                    appendColumns(kind: Toolpath.travel, end: start, extrusion: 0, feedRate: .nan, feature: feature,
                                  width: 0, height: 0, fan: fan, tool: tool, line: line)
                }
            } else {
                points.append(Point(x: start.x, y: start.y, z: start.z))
            }
            appendColumns(kind: kind, end: end, extrusion: extrusion, feedRate: feedRate, feature: feature,
                          width: width, height: height, fan: fan, tool: tool, line: line)
        }

        mutating func append(_ move: GCodeDocument.Move) {
            let kind: UInt8 = switch move.kind {
            case .travel: Toolpath.travel
            case .extrusion: Toolpath.extrusion
            case .retraction: Toolpath.retraction
            }
            append(kind: kind, from: move.start, to: move.end, extrusion: move.extrusion, feedRate: move.feedRate ?? .nan,
                   feature: featureNumber(move.feature), width: move.width, height: move.height,
                   fan: UInt8(clamping: Int((move.fanSpeed * 255).rounded())), tool: UInt8(clamping: move.tool),
                   line: UInt32(clamping: move.line))
        }

        // swiftlint:disable:next function_parameter_count
        private mutating func appendColumns(kind: UInt8, end: SIMD3<Float>, extrusion: Float, feedRate: Float,
                                            feature: UInt8, width: Float, height: Float, fan: UInt8, tool: UInt8,
                                            line: UInt32) {
            points.append(Point(x: end.x, y: end.y, z: end.z))
            kinds.append(kind)
            features.append(feature)
            widths.append(width)
            heights.append(height)
            feedRates.append(feedRate)
            extrusions.append(extrusion)
            fanSpeeds.append(fan)
            tools.append(tool)
            lines.append(line)
        }
    }
}

extension GCodeDocument {
    /// Moves in file order: all of a document's, or one layer's. Indexed from zero, like an
    /// array; a layer's ``GCodeDocument/Layer/moveRange`` says where they sit in the document.
    public struct Moves: RandomAccessCollection, Sendable, Hashable {
        package let toolpath: Toolpath
        /// Where these moves sit in the document's ``GCodeDocument/moves``.
        package let range: Range<Int>

        package init(_ toolpath: Toolpath, _ range: Range<Int>) {
            self.toolpath = toolpath
            self.range = range
        }

        public var startIndex: Int { 0 }
        public var endIndex: Int { range.count }

        public subscript(position: Int) -> Move {
            precondition(position >= 0 && position < range.count, "move index out of range")
            return toolpath.move(at: range.lowerBound + position)
        }

        public static func == (lhs: Moves, rhs: Moves) -> Bool {
            lhs.toolpath.movesEqual(lhs.range, rhs.toolpath, rhs.range)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(count)
            if let first { hasher.combine(first) }
            if let last { hasher.combine(last) }
        }
    }
}

// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit
import simd

/// One move as the shaders read it: 16 bytes, next to the 12-byte points GCodeKit already
/// stores (`Toolpath.points`, copied to the GPU as is).
struct GPUSegment: Equatable {
    var width: Float
    var height: Float
    /// Millimeters per second.
    var speed: Float
    /// Kind (bits 0–7), feature-table index (8–15), tool (16–23), fan 0–255 (24–31).
    var info: UInt32

    var kind: UInt8 { UInt8(info & 0xFF) }
    var feature: UInt8 { UInt8((info >> 8) & 0xFF) }
    var tool: UInt8 { UInt8((info >> 16) & 0xFF) }
    var fan: UInt8 { UInt8(info >> 24) }
}

extension GPUSegment {
    /// Move `i` of `toolpath`, packed as ViewportKit's spec says ("The G-code move buffer").
    init(_ toolpath: Toolpath, at i: Int) {
        let rate = toolpath.feedRates[i]
        self.init(
            width: toolpath.widths[i], height: toolpath.heights[i], speed: rate.isNaN ? 0 : rate / 60,
            info: UInt32(toolpath.kinds[i]) | UInt32(toolpath.features[i]) << 8 | UInt32(toolpath.tools[i]) << 16
                | UInt32(toolpath.fanSpeeds[i]) << 24)
    }
}

/// What a preview needs from a document, prepared once off the main actor: the GPU
/// columns, layer ranges, bounds, and the value ranges of each coloring. Scrubbing and
/// recoloring only change which moves are drawn and a few uniforms, never these.
final class PreviewScene: Sendable {
    let toolpath: Toolpath
    /// Each layer's moves, as positions in the document's moves.
    let layers: [Range<Int>]
    let layerZ: [Double]
    let segments: [GPUSegment]
    /// The bounds of what the slicer printed: the extrusions, leaving out start G-code
    /// (prime lines along the bed's edge) unless that's all there is.
    let bounds: GCodePreview.Bounds
    /// The document's line types, indexed as in `GPUSegment.feature`.
    let featureTable: [GCodeDocument.Feature]
    /// Line types that extrude, in legend order.
    let features: [GCodeDocument.Feature]
    /// Value range per numeric coloring, over the extrusions.
    let ranges: [GCodePreview.Coloring: ClosedRange<Float>]
    let toolCount: Int
    let bedShape: [SIMD2<Float>]?
    let filamentColors: [String]

    init(document: GCodeDocument) {
        let toolpath = document.toolpath
        self.toolpath = toolpath
        layers = document.layers.map(\.moveRange)
        layerZ = document.layers.map(\.z)
        featureTable = toolpath.featureTable
        bedShape = document.metadata.bedShape.map { $0.map { SIMD2<Float>(Float($0.x), Float($0.y)) } }
        filamentColors = document.metadata.filamentColors

        let count = toolpath.count
        var segments = [GPUSegment]()
        segments.reserveCapacity(count)
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        var speed = Self.emptyRange, fan = Self.emptyRange, height = Self.emptyRange
        var width = Self.emptyRange, flow = Self.emptyRange
        var usedFeatures = [Bool](repeating: false, count: 256)
        var maxTool: UInt8 = 0
        let custom = toolpath.featureTable.firstIndex(of: .custom).map(UInt8.init) ?? 255
        var customLow = SIMD3<Float>(repeating: .infinity), customHigh = SIMD3<Float>(repeating: -.infinity)
        toolpath.points.withUnsafeBufferPointer { points in
            for i in 0..<count {
                let kind = toolpath.kinds[i]
                let segment = GPUSegment(toolpath, at: i)
                let mmPerSecond = segment.speed
                segments.append(segment)
                guard kind == Toolpath.extrusion else { continue }
                let a = points[i].simd, b = points[i + 1].simd
                if segment.feature == custom {
                    customLow = simd_min(customLow, simd_min(a, b))
                    customHigh = simd_max(customHigh, simd_max(a, b))
                } else {
                    low = simd_min(low, simd_min(a, b))
                    high = simd_max(high, simd_max(a, b))
                }
                Self.widen(&speed, mmPerSecond)
                Self.widen(&fan, Float(segment.fan) / 255)
                Self.widen(&height, segment.height)
                Self.widen(&width, segment.width)
                Self.widen(&flow, Self.flow(segment))
                usedFeatures[Int(segment.feature)] = true
                maxTool = max(maxTool, segment.tool)
            }
            if low.x > high.x {  // only start G-code extrudes
                low = customLow
                high = customHigh
            }
            if low.x > high.x {  // nothing extrudes: frame every point
                for point in points {
                    low = simd_min(low, point.simd)
                    high = simd_max(high, point.simd)
                }
            }
        }
        if low.x > high.x { low = .zero; high = .zero }
        self.segments = segments
        bounds = GCodePreview.Bounds(min: low, max: high)
        toolCount = Int(maxTool) + 1
        var ranges: [GCodePreview.Coloring: ClosedRange<Float>] = [:]
        for (coloring, range) in [(GCodePreview.Coloring.speed, speed), (.fanSpeed, fan), (.layerHeight, height),
                                  (.lineWidth, width), (.volumetricFlow, flow)] where range.lowerBound <= range.upperBound {
            ranges[coloring] = range.lowerBound...range.upperBound
        }
        self.ranges = ranges
        let table = toolpath.featureTable
        let used = table.indices.filter { usedFeatures[$0] }.map { table[$0] }
        features = GCodeDocument.Feature.allKnown.filter(used.contains) + used.filter { !GCodeDocument.Feature.allKnown.contains($0) }
    }

    private static let emptyRange = (lowerBound: Float.infinity, upperBound: -Float.infinity)

    private static func widen(_ range: inout (lowerBound: Float, upperBound: Float), _ value: Float) {
        guard value.isFinite else { return }
        range.lowerBound = min(range.lowerBound, value)
        range.upperBound = max(range.upperBound, value)
    }

    /// mm³/s for a line: its cross-section (rectangle with half-round sides) times its speed.
    static func flow(_ segment: GPUSegment) -> Float {
        let h = segment.height, w = segment.width
        return max(0, (w - h) * h + .pi / 4 * h * h) * segment.speed
    }

    var moveCount: Int { segments.count }
    var isEmpty: Bool { layers.isEmpty }

    /// Clamps a layer range to the document's layers.
    func clamp(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
        guard !layers.isEmpty else { return 0...0 }
        let upper = min(max(range.upperBound, 0), layers.count - 1)
        let lower = min(max(range.lowerBound, 0), upper)
        return lower...upper
    }

    var allLayers: ClosedRange<Int> { 0...max(layers.count - 1, 0) }

    /// The moves to draw: from the first visible layer up to `move` in the top layer (or
    /// all of it when `move` is nil).
    func visibleMoves(layers range: ClosedRange<Int>, move: Int?) -> Range<Int> {
        guard !layers.isEmpty else { return 0..<0 }
        let range = clamp(range)
        let start = layers[range.lowerBound].lowerBound
        let top = layers[range.upperBound]
        guard let move else { return start..<top.upperBound }
        let end = min(max(move + 1, top.lowerBound), top.upperBound)
        return start..<max(end, start)
    }

    /// The move the tool marker sits at: the last visible one.
    func currentMove(layers range: ClosedRange<Int>, move: Int?) -> Int? {
        let visible = visibleMoves(layers: range, move: move)
        return visible.isEmpty ? nil : visible.upperBound - 1
    }

    /// Line types that extrude in a range of moves, in legend order.
    func features(in range: Range<Int>) -> [GCodeDocument.Feature] {
        var used = [Bool](repeating: false, count: 256)
        for i in range where toolpath.kinds[i] == Toolpath.extrusion { used[Int(toolpath.features[i])] = true }
        return features.filter { feature in featureTable.indices.contains { used[$0] && featureTable[$0] == feature } }
    }

    /// The spoken summary of what's on screen.
    func accessibilitySummary(layers range: ClosedRange<Int>, move: Int?) -> String {
        guard !layers.isEmpty else {
            return String(localized: "No toolpath", bundle: .module, comment: "G-code preview of a file without moves")
        }
        let range = clamp(range)
        let top = range.upperBound
        let z = layerZ[top].formatted(.number.precision(.fractionLength(2)))
        let names = features(in: layers[top]).map(\.localizedName).formatted(.list(type: .and))
        var text = range.lowerBound == top
            ? String(localized: "Layer \(top + 1) of \(layers.count), \(z) mm.", bundle: .module,
                     comment: "G-code preview summary: one layer")
            : String(localized: "Layers \(range.lowerBound + 1) to \(top + 1) of \(layers.count); the top layer is at \(z) mm.",
                     bundle: .module, comment: "G-code preview summary: a range of layers")
        if !names.isEmpty { text += " " + names + "." }
        if let move, layers[top].contains(move) {
            let index = move - layers[top].lowerBound + 1
            text += " " + String(localized: "Move \(index) of \(layers[top].count).", bundle: .module,
                                 comment: "G-code preview summary: position of the move scrubber")
        }
        return text
    }
}

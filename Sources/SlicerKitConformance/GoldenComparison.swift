// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit

/// Measurements of one G-code file that don't depend on where the slicer put the model on
/// the bed, so G-code from two builds of the same slicer can be compared.
public struct GCodeStatistics: Sendable, Hashable, Codable {
    /// Printed layers.
    public var layerCount: Int
    /// The top of the highest extrusion, in millimeters.
    public var height: Double
    /// The width and depth of everything extruded, in millimeters.
    public var footprint: SIMD2<Double>
    /// Filament pushed by extruding moves, in millimeters.
    public var extrusion: Double
    /// ``extrusion`` by GCodeKit feature (`Feature.rawValue`).
    public var extrusionByFeature: [String: Double]
    /// Moves that extrude.
    public var extrudingMoves: Int
    /// The slicer's own estimate of the print time, if the file states one.
    public var estimatedSeconds: Double?
    /// The settings the slicer wrote into the file (`; key = value` lines in OrcaSlicer's
    /// and PrusaSlicer's configuration block), by key.
    public var settings: [String: String]

    /// Measures G-code text.
    public init(gcode text: String) {
        self.init(document: GCodeDocument(string: text), settings: Self.settings(in: text))
    }

    /// Reads and measures the G-code file at `url`.
    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        self.init(gcode: String(decoding: data, as: UTF8.self))
    }

    init(document: GCodeDocument, settings: [String: String]) {
        var extrusion = 0.0, moves = 0, top = 0.0
        var byFeature: [String: Double] = [:]
        var low = SIMD2<Double>(repeating: .infinity), high = SIMD2<Double>(repeating: -.infinity)
        for move in document.moves where move.kind == .extrusion && move.extrusion > 0 {
            let amount = Double(move.extrusion)
            extrusion += amount
            moves += 1
            byFeature[move.feature.rawValue, default: 0] += amount
            for point in [move.start, move.end] {
                let xy = SIMD2<Double>(Double(point.x), Double(point.y))
                low = pointwiseMin(low, xy)
                high = pointwiseMax(high, xy)
            }
            top = max(top, Double(move.end.z))
        }
        layerCount = document.layers.count
        height = top
        footprint = moves == 0 ? .zero : high - low
        self.extrusion = extrusion
        extrusionByFeature = byFeature
        extrudingMoves = moves
        estimatedSeconds = document.metadata.estimatedDuration.map {
            Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18
        }
        self.settings = settings
    }

    /// The lines that a slicer's settings are between: OrcaSlicer's and PrusaSlicer's.
    private static let settingsBlocks = [
        (start: "; CONFIG_BLOCK_START", end: "; CONFIG_BLOCK_END"),
        (start: "; prusaslicer_config = begin", end: "; prusaslicer_config = end"),
    ]

    /// The `; key = value` lines of the slicer's block of settings.
    static func settings(in text: String) -> [String: String] {
        let blocks = settingsBlocks.lazy.compactMap { block -> Range<String.Index>? in
            guard let start = text.range(of: block.start),
                  let end = text.range(of: block.end, range: start.upperBound..<text.endIndex) else { return nil }
            return start.upperBound..<end.lowerBound
        }
        guard let block = blocks.first else { return [:] }
        var settings: [String: String] = [:]
        for line in text[block].split(whereSeparator: \.isNewline) {
            guard line.hasPrefix(";"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[line.index(after: line.startIndex)..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { settings[key] = value }
        }
        return settings
    }
}

/// G-code from an engine compared with reference G-code from the same slicer's desktop
/// build, sliced from the same model with the same settings.
///
/// The two should match closely: the same layers and height, the same filament for each
/// feature, and the same settings. They needn't match exactly, because the engine and the
/// desktop app may place the model differently on the bed, and infill lines follow the bed's
/// grid. ``Tolerances`` says how close is close enough.
///
/// ```swift
/// let comparison = GoldenComparison(engine: try GCodeStatistics(contentsOf: deviceURL),
///                                   reference: try GCodeStatistics(contentsOf: desktopURL))
/// for difference in comparison.differences { Issue.record("\(difference)") }
/// ```
public struct GoldenComparison: Sendable, Hashable, Codable {
    /// How far the engine's G-code may be from the reference.
    public struct Tolerances: Sendable, Hashable, Codable {
        /// Total filament, as a fraction of the reference.
        public var extrusion = 0.01
        /// Filament for one feature, as a fraction of the reference's total filament.
        public var featureExtrusion = 0.02
        /// The footprint's width and depth, in millimeters, or nil not to compare it: a plate
        /// of several objects takes the shape of each slicer's arrangement.
        public var footprint: Double? = 0.5
        /// The height, in millimeters.
        public var height = 0.01
        /// The slicer's own time estimate, as a fraction of the reference's.
        public var estimatedTime = 0.03
        /// Settings that legitimately differ between the engine and the desktop app, such as
        /// output features the engine sets for itself. Settings only one side writes aren't
        /// differences either; ``GoldenComparison/settingsOnlyInEngine`` and
        /// ``GoldenComparison/settingsOnlyInReference`` list them.
        public var ignoredSettings: Set<String> = []

        public init() {}
    }

    /// One measurement that differs by more than its tolerance.
    public struct Difference: Sendable, Hashable, Codable, CustomStringConvertible {
        /// What differs, such as `"layers"`, `"extrusion.sparseInfill"`, or `"setting.wall_loops"`.
        public var measure: String
        public var engine: String
        public var reference: String

        public init(measure: String, engine: String, reference: String) {
            self.measure = measure
            self.engine = engine
            self.reference = reference
        }

        public var description: String { "\(measure): \(engine) here, \(reference) in the reference" }
    }

    public var engine: GCodeStatistics
    public var reference: GCodeStatistics
    public var tolerances: Tolerances
    /// Every measurement outside its tolerance; empty when the G-code matches.
    public private(set) var differences: [Difference]
    /// Settings the engine writes and the reference doesn't, such as options the desktop
    /// build lacks.
    public private(set) var settingsOnlyInEngine: [String]
    /// Settings the reference writes and the engine doesn't, such as the desktop app's
    /// print-host and project keys.
    public private(set) var settingsOnlyInReference: [String]

    /// Whether every measurement is within its tolerance.
    public var matches: Bool { differences.isEmpty }

    public init(engine: GCodeStatistics, reference: GCodeStatistics, tolerances: Tolerances = Tolerances()) {
        self.engine = engine
        self.reference = reference
        self.tolerances = tolerances
        differences = Self.differences(engine, reference, tolerances)
        let engineKeys = Set(engine.settings.keys), referenceKeys = Set(reference.settings.keys)
        settingsOnlyInEngine = engineKeys.subtracting(referenceKeys).sorted()
        settingsOnlyInReference = referenceKeys.subtracting(engineKeys).sorted()
    }

    private static func differences(_ engine: GCodeStatistics, _ reference: GCodeStatistics,
                                    _ tolerances: Tolerances) -> [Difference] {
        var found: [Difference] = []
        func number(_ value: Double) -> String { String(format: "%.3f", value) }
        func check(_ measure: String, _ a: Double, _ b: Double, within tolerance: Double) {
            if abs(a - b) > tolerance { found.append(Difference(measure: measure, engine: number(a), reference: number(b))) }
        }

        if engine.layerCount != reference.layerCount {
            found.append(Difference(measure: "layers", engine: "\(engine.layerCount)", reference: "\(reference.layerCount)"))
        }
        check("height", engine.height, reference.height, within: tolerances.height)
        if let footprint = tolerances.footprint {
            check("footprint.width", engine.footprint.x, reference.footprint.x, within: footprint)
            check("footprint.depth", engine.footprint.y, reference.footprint.y, within: footprint)
        }
        check("extrusion", engine.extrusion, reference.extrusion, within: tolerances.extrusion * reference.extrusion)
        for feature in Set(engine.extrusionByFeature.keys).union(reference.extrusionByFeature.keys).sorted() {
            check("extrusion.\(feature)", engine.extrusionByFeature[feature] ?? 0, reference.extrusionByFeature[feature] ?? 0,
                  within: tolerances.featureExtrusion * reference.extrusion)
        }
        if let a = engine.estimatedSeconds, let b = reference.estimatedSeconds {
            check("estimatedTime", a, b, within: tolerances.estimatedTime * b)
        }
        if !engine.settings.isEmpty, !reference.settings.isEmpty {
            for key in Set(engine.settings.keys).intersection(reference.settings.keys).sorted()
            where !tolerances.ignoredSettings.contains(key) && engine.settings[key] != reference.settings[key] {
                found.append(Difference(measure: "setting.\(key)", engine: engine.settings[key] ?? "",
                                        reference: reference.settings[key] ?? ""))
            }
        }
        return found
    }
}

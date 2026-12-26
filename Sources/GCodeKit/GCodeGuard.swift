// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Checks a G-code file before it's sent to a printer.
///
/// The guard reads the file once, line by line, and follows the machine the way firmware
/// does: positions, extrusion modes, heaters, tools, and limits. It reports anything that
/// could damage the printer or ruin the print, from any slicer: moves outside the bed,
/// extruding below the current layer or before the hotend is hot, temperatures above the
/// machine's limits, absurd extrusion, speeds and accelerations beyond the machine, a missing
/// start or end, and malformed numbers.
///
/// ```swift
/// var configuration = GCodeGuard.Configuration()
/// configuration.bedShape = [SIMD2(0, 0), SIMD2(220, 0), SIMD2(220, 220), SIMD2(0, 220)]
/// configuration.maximumZ = 250
/// let report = try await GCodeGuard(configuration: configuration).check(contentsOf: url)
/// if !report.isPassing {
///     for issue in report.failures { print(issue.line ?? 0, issue.message) }
/// }
/// ```
///
/// Each finding is an ``Issue`` that names the ``Rule`` it breaks, its ``Severity``, and where
/// it is (line, layer, position), with the limit and the value found. A ``Severity/failure``
/// means the file shouldn't be sent; warnings and notices don't block it.
///
/// Memory stays small whatever the file's size: the guard keeps the machine's state and at
/// most ``Configuration/maximumIssuesPerRule`` issues per rule and severity.
public struct GCodeGuard: Sendable {
    /// The machine, material, and tolerances to check against.
    public var configuration: Configuration

    /// Creates a guard that checks against `configuration`.
    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Checks the G-code file at `url`, a chunk at a time.
    ///
    /// Values the configuration leaves `nil` come from the file's own comments when it has
    /// them (``Configuration/init(metadata:)``). A 100 MB file takes a second or two; cancel
    /// the task to stop early.
    ///
    /// - Throws: file errors, or `CancellationError` if the task is cancelled.
    public func check(contentsOf url: URL) async throws -> Report {
        let metadata = try GCodeDocument.metadata(contentsOf: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var checker = Checker(configuration: configuration.filled(from: metadata), metadata: metadata)
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            chunk.withUnsafeBytes { checker.consume($0.bindMemory(to: UInt8.self)) }
        }
        try Task.checkCancellation()
        return checker.finish()
    }

    /// Checks G-code bytes.
    public func check(data: Data) -> Report {
        let head = 512 * 1024, tail = 256 * 1024
        let metadata = data.count <= head + tail
            ? GCodeDocument.metadata(head: data, tail: nil)
            : GCodeDocument.metadata(head: data.prefix(head), tail: data.suffix(tail))
        var checker = Checker(configuration: configuration.filled(from: metadata), metadata: metadata)
        data.withUnsafeBytes { checker.consume($0.bindMemory(to: UInt8.self)) }
        return checker.finish()
    }

    /// Checks G-code text.
    public func check(string: String) -> Report {
        check(data: Data(string.utf8))
    }
}

// MARK: - Rules

extension GCodeGuard {
    /// What a check is about. Identifiers are stable, so apps and tools can match on them.
    ///
    /// Extensible: compare against the known values, and expect new ones over time.
    public struct Rule: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
        /// The identifier, in `snake_case`, for example `inside_bed`.
        public var rawValue: String
        /// Creates a rule from its identifier.
        public init(rawValue: String) { self.rawValue = rawValue }

        /// The identifier.
        public var description: String { rawValue }

        /// Every parameter of a command the guard reads is a finite number of sane size:
        /// no `NaN`, infinity, garbled or missing numbers, or unexpanded placeholders such as
        /// `{first_layer_temperature}`.
        public static let wellFormed = Rule(rawValue: "well_formed")
        /// Each axis is homed (`G28`) before it moves, or a known start macro does it.
        public static let homesFirst = Rule(rawValue: "homes_first")
        /// Extrusion stays on the bed and every move inside the build volume.
        public static let insideBed = Rule(rawValue: "inside_bed")
        /// Once printing starts, nothing is extruded below the layer being printed.
        public static let noMoveBelowLayer = Rule(rawValue: "no_move_below_layer")
        /// Heater targets stay within the machine's maxima, and printing happens within the
        /// material's range.
        public static let temperaturesInRange = Rule(rawValue: "temperatures_in_range")
        /// The hotend reaches the minimum extrusion temperature, and the file waits for it,
        /// before extruding; the bed is waited for too.
        public static let heatsBeforeExtruding = Rule(rawValue: "heats_before_extruding")
        /// Filament per millimeter of travel, single extrusions, and retractions are sane.
        public static let extrusionInRange = Rule(rawValue: "extrusion_in_range")
        /// Feed rates are positive and within the machine's maximum speeds.
        public static let speedsInRange = Rule(rawValue: "speeds_in_range")
        /// Accelerations the file sets are within the machine's.
        public static let accelerationsInRange = Rule(rawValue: "accelerations_in_range")
        /// The file turns the heaters off when it's done, or a known end macro does.
        public static let completeEnd = Rule(rawValue: "complete_end")
        /// The file isn't cut off: it doesn't stop mid-print, and has the footer and layers
        /// its header promised.
        public static let notTruncated = Rule(rawValue: "not_truncated")

        /// Every rule the guard checks, in the order a report lists them.
        public static let allKnown: [Rule] = [
            .wellFormed, .homesFirst, .insideBed, .noMoveBelowLayer, .temperaturesInRange,
            .heatsBeforeExtruding, .extrusionInRange, .speedsInRange, .accelerationsInRange,
            .completeEnd, .notTruncated,
        ]
    }

    /// How much an issue matters, in increasing order.
    public enum Severity: Sendable, Hashable, Comparable, CaseIterable {
        /// An assumption the guard had to make, or something it couldn't check.
        case notice
        /// Probably not what was meant, but safe to print.
        case warning
        /// The file could damage the printer or ruin the print: don't send it.
        case failure
    }

    /// One finding.
    public struct Issue: Sendable, Hashable {
        /// The rule the issue is about.
        public var rule: Rule
        /// Whether the issue blocks sending (``Severity/failure``) or not.
        public var severity: Severity
        /// What's wrong and where, in English, for example *"Prints at X 230.000 Y 10.000,
        /// 10.000 mm outside the bed (220 × 220 mm)."*
        public var message: String
        /// The 1-based line in the file, or `nil` for the file as a whole.
        public var line: Int?
        /// The 0-based layer, counted like ``GCodeDocument/layers`` (start G-code belongs to
        /// the first layer), or `nil` for the file as a whole.
        public var layer: Int?
        /// Where the nozzle is, in millimeters in machine coordinates, for issues about a move.
        public var position: SIMD3<Double>?
        /// The limit that was exceeded, in the unit of ``value``.
        public var limit: Double?
        /// The value found: millimeters, °C, mm/s, mm/s², or mm² for an extrusion's
        /// cross-section.
        public var value: Double?

        /// Creates an issue, for example to show in a preview.
        public init(rule: Rule, severity: Severity, message: String, line: Int? = nil, layer: Int? = nil,
                    position: SIMD3<Double>? = nil, limit: Double? = nil, value: Double? = nil) {
            self.rule = rule
            self.severity = severity
            self.message = message
            self.line = line
            self.layer = layer
            self.position = position
            self.limit = limit
            self.value = value
        }
    }

    /// What a check found.
    public struct Report: Sendable, Hashable {
        /// The issues, in file order; issues about the whole file come first.
        public var issues: [Issue]
        /// Issues left out after ``Configuration/maximumIssuesPerRule`` of the same rule and
        /// severity, by rule.
        public var omittedIssueCounts: [Rule: Int]
        /// The configuration the file was checked against, with the values taken from the file.
        public var configuration: Configuration
        /// The number of lines in the file.
        public var lineCount: Int

        /// Creates a report, for example to show in a preview.
        public init(issues: [Issue], omittedIssueCounts: [Rule: Int] = [:], configuration: Configuration,
                    lineCount: Int) {
            self.issues = issues
            self.omittedIssueCounts = omittedIssueCounts
            self.configuration = configuration
            self.lineCount = lineCount
        }

        /// Whether the file can be sent: it has no failures.
        public var isPassing: Bool { !issues.contains { $0.severity == .failure } }
        /// The issues that block sending.
        public var failures: [Issue] { issues.filter { $0.severity == .failure } }
        /// The issues that are probably mistakes but safe to print.
        public var warnings: [Issue] { issues.filter { $0.severity == .warning } }
        /// What the guard assumed or couldn't check.
        public var notices: [Issue] { issues.filter { $0.severity == .notice } }
    }
}

// MARK: - Configuration

extension GCodeGuard {
    /// The machine, material, and tolerances a file is checked against.
    ///
    /// Distances are in millimeters, temperatures in °C, speeds in mm/s, and accelerations
    /// in mm/s². The defaults suit any FDM printer: set the values you know about the
    /// machine and the material for stricter checks. Values left `nil` are taken from the
    /// file's comments when the file has them; the app's own printer settings are better,
    /// because a file sliced for another printer describes that printer.
    public struct Configuration: Sendable, Hashable {
        // Machine

        /// The bed's printable outline, in machine coordinates. `nil`: the file's
        /// `printable_area` or `bed_shape`; without either, X and Y aren't checked.
        public var bedShape: [SIMD2<Double>]?
        /// The highest the nozzle may go. `nil`: the file's `printable_height` or
        /// `max_print_height`; without either, only the bottom (Z 0) is checked.
        public var maximumZ: Double?
        /// How far outside the bed shape the head may travel. In a file without layer markers,
        /// it may print there too. Start code may go as far as ``startMargin``: set both for a
        /// printer with little room around its bed.
        public var travelMargin = 5.0
        /// How far outside the bed shape the start code may travel and print, when that's more
        /// than ``travelMargin``. Printers wait and purge just off the printable area: a Prusa
        /// CORE One waits 9 mm in front of it, and a Prusa XL with one tool purges 8 mm in
        /// front of it.
        ///
        /// Start code is what comes before the first layer marker (`;LAYER_CHANGE`,
        /// `;CHANGE_LAYER`, or `;LAYER:`). A file without one is all print, so its limit is
        /// ``travelMargin``.
        public var startMargin = 10.0
        /// Whether travel moves are checked against the bed and the build volume, not only
        /// extruding moves.
        public var checksTravel = true
        /// The nozzle diameter. `nil`: the file's `nozzle_diameter`, or 0.4.
        public var nozzleDiameter: Double?
        /// The filament diameter. `nil`: the file's `filament_diameter`, or 1.75.
        public var filamentDiameter: Double?
        /// The hottest the hotend may be set (PTFE-lined hotends: about 240).
        public var maximumHotendTemperature = 300.0
        /// The hottest the bed may be set.
        public var maximumBedTemperature = 120.0
        /// The coldest hotend that may extrude; firmware refuses colder extrusion (Marlin's
        /// and Klipper's default is 170).
        public var minimumExtrusionTemperature = 170.0
        /// The machine's fastest XY speed; `nil` isn't checked. Firmware slows faster moves
        /// down, so a faster feed rate is a notice.
        public var maximumSpeed: Double?
        /// The machine's fastest Z speed; `nil` isn't checked.
        public var maximumZSpeed: Double?
        /// The machine's fastest extruder speed; `nil` isn't checked.
        public var maximumExtruderSpeed: Double?
        /// The machine's highest XY acceleration; `nil` isn't checked.
        public var maximumAcceleration: Double?
        /// The machine's highest Z acceleration; `nil` isn't checked.
        public var maximumZAcceleration: Double?
        /// The machine's highest extruder acceleration; `nil` isn't checked.
        public var maximumExtruderAcceleration: Double?

        // Material

        /// The material's printing temperatures; `nil` isn't checked. Standby and preheat
        /// temperatures outside it are fine: only extruding at them warns.
        public var hotendTemperatureRange: ClosedRange<Double>?
        /// The material's bed temperatures while printing; `nil` isn't checked.
        public var bedTemperatureRange: ClosedRange<Double>?

        // Extrusion

        /// The largest cross-section (filament volume per millimeter of XY travel, mm²) an
        /// extruding move may have. `nil`: four times the nozzle diameter squared, about seven
        /// times a typical line. Start code may lay a line of ``maximumStartCrossSection``.
        public var maximumCrossSection: Double?
        /// The largest cross-section (mm²) an extruding move in the start code may have, when
        /// that's more than ``maximumCrossSection``. Purge lines are thick on purpose, and a
        /// smaller nozzle hardly makes them thinner, so this doesn't depend on
        /// ``nozzleDiameter``. A Prusa XL with one tool purges a line of 2.41 mm².
        ///
        /// Start code is what comes before the first layer marker (`;LAYER_CHANGE`,
        /// `;CHANGE_LAYER`, or `;LAYER:`). A file without one is all print, so its limit is
        /// ``maximumCrossSection``.
        public var maximumStartCrossSection = 3.0
        /// The smallest cross-section (mm²) an extruding move longer than 1 mm may have.
        public var minimumCrossSection = 0.01
        /// The most filament one move may push, in millimeters of filament.
        public var maximumExtrusionPerMove = 100.0
        /// The longest retraction one move may pull, in millimeters of filament.
        public var maximumRetraction = 20.0

        // Tolerances

        /// How far past the bed or the build volume a move may go, for rounding.
        public var tolerance = 0.01
        /// How far below the current layer an extrusion may be, for rounding.
        public var layerTolerance = 0.05
        /// The largest magnitude any parameter may have; larger values are malformed.
        public var maximumMagnitude = 1_000_000.0

        // Macros

        /// Commands assumed to home the printer and heat it (Klipper start macros). The guard
        /// can't see inside them, so relying on one is a notice. Parameters such as
        /// `EXTRUDER=`, `HOTEND_TEMP=`, `BED=`, or `BED_TEMP=` are checked as temperatures.
        public var startMacros: Set<String> = ["PRINT_START", "START_PRINT"]
        /// Commands assumed to turn the heaters off (Klipper end macros).
        public var endMacros: Set<String> = ["PRINT_END", "END_PRINT"]

        // Report

        /// Issues kept per rule and severity; the rest are counted in
        /// ``Report/omittedIssueCounts``.
        public var maximumIssuesPerRule = 20
        /// Rules not to report.
        public var disabledRules: Set<Rule> = []

        /// The default configuration.
        public init() {}

        /// The default configuration with the bed shape, printable height, nozzle, and
        /// filament diameter a slicer recorded in the file.
        public init(metadata: GCodeDocument.Metadata) {
            self = Configuration().filled(from: metadata)
        }

        /// Fills the values left `nil` from the file's metadata.
        func filled(from metadata: GCodeDocument.Metadata) -> Configuration {
            var configuration = self
            configuration.bedShape = bedShape ?? metadata.bedShape
            configuration.maximumZ = maximumZ ?? metadata.printableHeight
            configuration.nozzleDiameter = nozzleDiameter ?? metadata.nozzleDiameter
            configuration.filamentDiameter = filamentDiameter ?? metadata.filamentDiameter
            return configuration
        }
    }
}

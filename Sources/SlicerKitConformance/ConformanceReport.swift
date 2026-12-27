// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKit

/// What the conformance kit found about one engine: every check with its outcome, and
/// measurements of each fixture's G-code. It's `Codable`, so CI keeps one file per run
/// and the scoreboard is built from those files (Forge D-41).
public struct ConformanceReport: Sendable, Hashable, Codable {
    /// Changes when the report's shape changes.
    public var formatVersion = 1
    public var engine: EngineDescriptor
    /// The SlicerKit version that ran the kit.
    public var kitVersion: String
    public var date: Date
    /// Where it ran, such as `"macOS 26.2 arm64"` or `"iOS Simulator 27.2 arm64"`.
    public var platform: String
    public var checks: [Check]
    public var fixtures: [FixtureResult]

    public init(engine: EngineDescriptor, kitVersion: String, date: Date, platform: String,
                checks: [Check], fixtures: [FixtureResult]) {
        self.engine = engine
        self.kitVersion = kitVersion
        self.date = date
        self.platform = platform
        self.checks = checks
        self.fixtures = fixtures
    }

    /// Whether no check failed.
    public var passed: Bool { failures.isEmpty }
    /// The checks that failed.
    public var failures: [Check] { checks.filter { $0.outcome == .failed } }

    /// One requirement of `engines.md` › *The contract*, checked.
    public struct Check: Sendable, Hashable, Codable, Identifiable {
        /// A stable identifier, such as `"jobs.cancel"`.
        public var id: String
        public var title: String
        public var outcome: Outcome
        /// Why it failed or was skipped. A check that passed can say what it found: the
        /// profiles that `profiles.bundled` counted.
        public var detail: String?
        public var seconds: Double

        public init(id: String, title: String, outcome: Outcome, detail: String? = nil, seconds: Double) {
            self.id = id
            self.title = title
            self.outcome = outcome
            self.detail = detail
            self.seconds = seconds
        }
    }

    public enum Outcome: String, Sendable, Hashable, Codable {
        case passed, failed
        /// Doesn't apply to this engine (a capability it doesn't claim), or is known to fail in
        /// this version of it (``ConformanceSuite/Options/skippedChecks``).
        case skipped
    }

    /// Measurements of one fixture's G-code, the same for every engine, so engines and
    /// versions can be compared.
    public struct FixtureResult: Sendable, Hashable, Codable {
        public var fixture: String
        /// The printer, process, and filament it was sliced with, if the engine has profiles.
        public var profile: String?
        public var triangles: Int
        public var sliceSeconds: Double
        public var layers: Int
        public var moves: Int
        /// Filament the G-code's moves extrude, in millimeters.
        public var extrudedMillimeters: Double
        /// What the engine reported.
        public var filamentMillimeters: Double
        public var filamentGrams: Double
        public var estimatedSeconds: Double
        public var gcodeBytes: Int
        /// SHA-256 of the normalized G-code (``ConformanceSuite/normalized(_:removing:)``).
        public var normalizedSHA256: String

        public init(fixture: String, profile: String?, triangles: Int, sliceSeconds: Double, layers: Int, moves: Int,
                    extrudedMillimeters: Double, filamentMillimeters: Double, filamentGrams: Double,
                    estimatedSeconds: Double, gcodeBytes: Int, normalizedSHA256: String) {
            self.fixture = fixture
            self.profile = profile
            self.triangles = triangles
            self.sliceSeconds = sliceSeconds
            self.layers = layers
            self.moves = moves
            self.extrudedMillimeters = extrudedMillimeters
            self.filamentMillimeters = filamentMillimeters
            self.filamentGrams = filamentGrams
            self.estimatedSeconds = estimatedSeconds
            self.gcodeBytes = gcodeBytes
            self.normalizedSHA256 = normalizedSHA256
        }
    }

    /// The report as pretty-printed JSON with sorted keys and ISO 8601 dates.
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Reads a report written by ``jsonData()``.
    public init(jsonData data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Self.self, from: data)
    }

    /// The file name a report is kept under: engine, version, revision, platform, and time.
    public var fileName: String {
        let stamp = ISO8601DateFormatter().string(from: date).replacingOccurrences(of: ":", with: "")
        let place = platform.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return "\(engine.id)-\(engine.version)-r\(engine.revision)-\(String(place))-\(stamp).json"
    }

    /// Writes the report into the folder named by the `SLICERKIT_RESULTS` environment
    /// variable, if it's set (CI sets it; the scoreboard reads the folder). Returns the file.
    @discardableResult
    public func writeIfRequested(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL? {
        guard let folder = environment["SLICERKIT_RESULTS"], !folder.isEmpty else { return nil }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        try jsonData().write(to: url)
        return url
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import SlicerKitConformance
import SlicerKitPrusa
import Testing

/// The golden cases (`Tests/Golden/cases.json`): the models, the profiles each is sliced with, and
/// what slicing them gave when it was last recorded.
struct GoldenCases: Codable {
    /// What the file is; kept as written.
    var about: String
    var cases: [Case]

    struct Case: Codable, CustomTestStringConvertible {
        var id: String
        /// A fixture in `ConformanceFixture.extended`.
        var model: String
        var printer: String
        var process: String
        var filament: String
        /// PrusaSlicer's own settings on top of the profiles.
        var overrides: [String: String]?
        /// GCodeKit's features that the app's file must have: what the case is for.
        var features: [String]?
        /// Why this case is here.
        var why: String
        /// What the engine gave, without the file's settings: the desktop's file has those.
        var recorded: GCodeStatistics?

        var testDescription: String { id }
    }

    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Golden", isDirectory: true)
    static let file = folder.appendingPathComponent("cases.json")

    /// What the desktop app's file for this case measures.
    static func desktop(_ item: Case) -> URL { folder.appendingPathComponent("desktop/\(item.id).json") }

    static func load() throws -> GoldenCases {
        try JSONDecoder().decode(GoldenCases.self, from: Data(contentsOf: file))
    }

    static func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(value) + Data("\n".utf8)).write(to: url)
    }
}

/// Each case sliced once, for both tests.
private actor GoldenSlices {
    static let shared = GoldenSlices()
    private var slices: [String: Task<GCodeStatistics, any Error>] = [:]

    func statistics(_ item: GoldenCases.Case) async throws -> GCodeStatistics {
        let slice = slices[item.id] ?? Task { try await Self.slice(item) }
        slices[item.id] = slice
        return try await slice.value
    }

    static func fixture(_ item: GoldenCases.Case) throws -> ConformanceFixture {
        try #require(ConformanceFixture.extended.first { $0.id == item.model })
    }

    private static func slice(_ item: GoldenCases.Case) async throws -> GCodeStatistics {
        let library = try await Prusa.library
        let printer = try library.printer(named: item.printer)
        var configuration = SlicingSession.Configuration(
            printer: printer, process: try library.process(named: item.process, for: printer),
            filament: try library.filament(named: item.filament, for: printer))
        for (key, value) in item.overrides ?? [:] { configuration.overrides[SettingKey(rawValue: key)] = value }

        let folder = try Prusa.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var plate = try fixture(item).plate(writingFilesTo: folder)
        // PrusaSlicer places the models, here as in its app.
        for index in plate.models.indices { plate.models[index].transform = .identity }
        let url = folder.appendingPathComponent("\(item.id).gcode")
        _ = try await SlicingSession.slice(plate, with: Prusa.engine, configuration: configuration, to: url)
        return try GCodeStatistics(contentsOf: url)
    }
}

/// The engine's results for the golden cases against PrusaSlicer's own app, and against what the
/// engine gave when they were last recorded, so any change in what it slices shows up in review
/// (`Tests/Golden/README.md`).
///
/// With SLICERKIT_BASELINES_RECORD=1 the engine's results are written into `cases.json` instead,
/// and with SLICERKIT_GOLDEN_DIR, a folder of the desktop app's files, what those measure goes to
/// `Tests/Golden/desktop/`. With SLICERKIT_GOLDEN_REPORT, a folder, the engine's results go there as
/// `cases.json`, and what moved beyond the tolerances as `baselines-diff.md` (only when something did):
/// GitHub's jobs read them (`docs/ci.md`).
@Suite("PrusaSlicer's golden cases", .enabled(if: PrusaSlicerEngine().availability == .available))
struct PrusaGoldenTests {
    private static func environment(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 }
    }
    private static let isRecording = environment("SLICERKIT_BASELINES_RECORD") == "1"
    private static let report = environment("SLICERKIT_GOLDEN_REPORT").map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static let desktopFiles = environment("SLICERKIT_GOLDEN_DIR").map { URL(fileURLWithPath: $0, isDirectory: true) }

    /// Settings the engine sets for itself (`shim/job.cpp`): plain text, and the pictures that the
    /// job asks for. And the color that the app gives a filament on its screen, which changes
    /// nothing in the print.
    private static let ignoredSettings: Set<String> = ["binary_gcode", "thumbnails", "extruder_colour"]

    @Test("Every case slices as PrusaSlicer's own app slices it", arguments: try GoldenCases.load().cases)
    func matchesDesktop(_ item: GoldenCases.Case) async throws {
        let measured = GoldenCases.desktop(item)
        if let files = Self.desktopFiles {
            try GoldenCases.write(try GCodeStatistics(contentsOf: files.appendingPathComponent("\(item.id).gcode")), to: measured)
        }
        let reference = try JSONDecoder().decode(GCodeStatistics.self, from: Data(contentsOf: measured))
        var tolerances = GoldenComparison.Tolerances()
        tolerances.ignoredSettings = Self.ignoredSettings
        // A fraction of the whole part's filament: at 2%, a top surface could be missing.
        tolerances.featureExtrusion = 0.002
        // The engine puts several objects in rows, the app its own way.
        if try GoldenSlices.fixture(item).parts.count > 1 { tolerances.footprint = nil }
        let comparison = GoldenComparison(engine: try await GoldenSlices.shared.statistics(item), reference: reference,
                                          tolerances: tolerances)
        #expect(!reference.settings.isEmpty)
        for feature in item.features ?? [] {
            #expect(reference.extrusionByFeature[feature, default: 0] > 0, "the app's file has no \(feature)")
        }
        #expect(comparison.settingsOnlyInEngine.isEmpty)
        #expect(comparison.settingsOnlyInReference.isEmpty)
        for difference in comparison.differences { Issue.record("\(item.id): \(difference)") }
    }

    @Test("Every case slices as recorded")
    func matchesRecorded() async throws {
        var golden = try GoldenCases.load()
        var tolerances = GoldenComparison.Tolerances()
        tolerances.extrusion = 0.002
        tolerances.featureExtrusion = 0.002
        tolerances.footprint = 0.05
        tolerances.estimatedTime = 0.01
        var moved: [String] = []
        for (index, item) in golden.cases.enumerated() {
            var now = try await GoldenSlices.shared.statistics(item)
            now.settings = [:]
            golden.cases[index].recorded = now
            guard let recorded = item.recorded else {
                moved.append("\(item.id): no recorded result")
                continue
            }
            moved += GoldenComparison(engine: now, reference: recorded, tolerances: tolerances).differences
                .map { "\(item.id): \($0)" }
        }
        if let report = Self.report {
            try FileManager.default.createDirectory(at: report, withIntermediateDirectories: true)
            try GoldenCases.write(golden, to: report.appendingPathComponent("cases.json"))
            if !moved.isEmpty {
                try Data((moved.map { "- \($0)" }.joined(separator: "\n") + "\n").utf8)
                    .write(to: report.appendingPathComponent("baselines-diff.md"))
            }
        }
        if Self.isRecording {
            try GoldenCases.write(golden, to: GoldenCases.file)
        } else {
            for difference in moved {
                Issue.record("\(difference) (to record it: engines/prusa/scripts/golden/baselines.sh --record)")
            }
        }
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import SlicerKitConformance
import SlicerKitOrca

/// The golden models, the profiles each is sliced with, and what slicing them gave when it
/// was last recorded: `engines/orca/Tests/Golden/baselines.json`. OrcaGoldenTests and
/// desktop-slice.sh slice each case with its profiles; OrcaBaselineTests checks the engine's
/// results against the recorded ones and re-records them (Golden/README.md).
struct GoldenCases: Codable, Equatable {
    /// What the file is; kept as written.
    var about: String
    var printer: String
    var filament: String
    /// Overrides for every case, applied before each case's own.
    var overrides: [String: String]
    /// The settings recorded for each case, from the G-code's config block.
    var settings: [String]
    var tolerances: Tolerances
    /// The engine the results were recorded with.
    var recordedWith: String?
    var cases: [Case]

    struct Tolerances: Codable, Equatable {
        /// Filament length and weight, as a fraction of the recorded value.
        var filament: Double
        /// Orca's time estimate, as a fraction of the recorded value.
        var time: Double
        /// The top of the highest extrusion, in millimeters.
        var heightMm: Double
    }

    struct Case: Codable, Equatable {
        /// A fixture in `ConformanceFixture.extended`.
        var id: String
        /// Why this case is here.
        var why: String
        var process: String
        /// A filament other than the file's.
        var filament: String?
        /// Process settings on top of the profile: on the device as overrides, on the
        /// desktop written into the process preset.
        var overrides: [String: String]?
        /// `soup` hands the engine the mesh in memory as a triangle soup, the way many apps'
        /// importers give it, instead of an STL file. The desktop app always reads the STL.
        var input: String?
        var expected: Result?
    }

    /// What one slice gave.
    struct Result: Codable, Equatable {
        var layers: Int
        var heightMm: Double
        /// Orca's own totals from the G-code's header.
        var filamentMm: Double
        var filamentG: Double
        var timeS: Int
        var settings: [String: String]
    }

    static let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Golden/baselines.json")

    static func load() throws -> GoldenCases {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(GoldenCases.self, from: Data(contentsOf: url))
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    func fixture(_ item: Case) throws -> ConformanceFixture {
        guard let fixture = ConformanceFixture.extended.first(where: { $0.id == item.id }) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "No conformance fixture \(item.id)"])
        }
        return fixture
    }

    func configuration(for item: Case, in library: ProfileLibrary) throws -> SlicingSession.Configuration {
        let printer = try library.printer(named: printer)
        var configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: item.process, for: printer),
            filament: try library.filament(named: item.filament ?? filament, for: printer))
        var settings = overrides
        settings.merge(item.overrides ?? [:]) { $1 }
        configuration.overrides = Dictionary(uniqueKeysWithValues: settings.map { (SettingKey(rawValue: $0.key), $0.value) })
        return configuration
    }

    /// The plate the desktop app gets: the fixture's STL files, placed by the slicer.
    func plate(_ item: Case, writingFilesTo folder: URL) throws -> Plate {
        var plate = try fixture(item).plate(writingFilesTo: folder)
        for index in plate.models.indices { plate.models[index].transform = .identity }
        return plate
    }
}

enum Golden {
    static func environment(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// SLICERKIT_GOLDEN_DIR: the desktop G-code, one `<case id>.gcode` per case.
    static var folder: URL? { environment("SLICERKIT_GOLDEN_DIR").map { URL(fileURLWithPath: $0, isDirectory: true) } }
    /// SLICERKIT_GOLDEN_REPORT: where the comparisons and the measured baselines go.
    static var report: URL? { environment("SLICERKIT_GOLDEN_REPORT").map { URL(fileURLWithPath: $0, isDirectory: true) } }
    /// SLICERKIT_BASELINES_RECORD=1: write the results into baselines.json instead of failing.
    static var recording: Bool { environment("SLICERKIT_BASELINES_RECORD") == "1" }

    static func writeReport(_ data: Data, named name: String) throws {
        guard let folder = report else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name))
    }
}

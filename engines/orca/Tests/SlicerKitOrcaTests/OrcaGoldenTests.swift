// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import SlicerKitConformance
import SlicerKitOrca
import Testing

/// OrcaSlicer on the device against the desktop OrcaSlicer of the same release: each
/// conformance fixture sliced here with the same profiles must match the desktop app's
/// G-code (orca-golden.yml slices it with the desktop command line on Linux).
///
/// SLICERKIT_GOLDEN_DIR (TEST_RUNNER_SLICERKIT_GOLDEN_DIR under xcodebuild) names the folder
/// of desktop G-code, one `<fixture id>.gcode` per fixture; without it the suite is skipped.
/// The comparisons go to SLICERKIT_GOLDEN_REPORT as `golden-orcaslicer.json` when it's set.
@Suite("OrcaSlicer against the desktop app",
       .enabled(if: OrcaSlicerEngine().availability == .available && Golden.folder != nil))
struct OrcaGoldenTests {

    /// The same on both sides; orca-golden.yml passes it to the desktop command line.
    static let overrides: [SettingKey: String] = ["curr_bed_type": "Textured PEI Plate"]

    /// Settings that differ for reasons other than slicing: what the engine sets for itself on
    /// a phone (job.cpp: no post-processing scripts, thumbnails only when asked for, object
    /// labels by the job's option), the filament's catalog id (the engine resolves settings,
    /// not presets), and the flush matrix the desktop command line collapses for one filament.
    static let ignoredSettings: Set<String> = ["post_process", "thumbnails", "gcode_label_objects", "exclude_object",
                                               "filament_ids", "flush_volumes_matrix"]

    struct Report: Codable {
        var engine: EngineDescriptor
        var comparisons: [String: GoldenComparison]
    }

    @Test("Every fixture matches the desktop app's G-code")
    func matchesDesktop() async throws {
        let golden = try #require(Golden.folder)
        let engine = OrcaSlicerEngine()
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: OrcaSlicerEngineTests.printerName)
        var configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: OrcaSlicerEngineTests.processName, for: printer),
            filament: try library.filament(named: OrcaSlicerEngineTests.filamentName, for: printer))
        configuration.overrides = Self.overrides

        var tolerances = GoldenComparison.Tolerances()
        tolerances.ignoredSettings = Self.ignoredSettings
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("OrcaGolden-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }

        var comparisons: [String: GoldenComparison] = [:]
        for fixture in ConformanceFixture.standard {
            let reference = golden.appendingPathComponent("\(fixture.id).gcode")
            guard FileManager.default.fileExists(atPath: reference.path) else {
                Issue.record("\(fixture.id): no desktop G-code at \(reference.path)")
                continue
            }
            let folder = work.appendingPathComponent(fixture.id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The desktop command line arranges the models, so the engine does too.
            var plate = try fixture.plate(writingFilesTo: folder)
            for index in plate.models.indices { plate.models[index].transform = .identity }
            let file = try await SlicingSession.slice(plate, with: engine, configuration: configuration,
                                                      to: folder.appendingPathComponent("device.gcode"))

            var fixtureTolerances = tolerances
            if fixture.parts.count > 1 { fixtureTolerances.footprint = nil }  // each slicer arranges its own way
            let comparison = GoldenComparison(engine: try GCodeStatistics(contentsOf: file.url),
                                              reference: try GCodeStatistics(contentsOf: reference),
                                              tolerances: fixtureTolerances)
            comparisons[fixture.id] = comparison
            if !comparison.settingsOnlyInEngine.isEmpty || !comparison.settingsOnlyInReference.isEmpty {
                print("golden \(fixture.id): only here: \(comparison.settingsOnlyInEngine); only on the desktop: \(comparison.settingsOnlyInReference)")
            }
            for difference in comparison.differences {
                Issue.record("\(fixture.id): \(difference)")
            }
        }

        if let folder = ProcessInfo.processInfo.environment["SLICERKIT_GOLDEN_REPORT"], !folder.isEmpty {
            let directory = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(Report(engine: engine.descriptor, comparisons: comparisons))
                .write(to: directory.appendingPathComponent("golden-orcaslicer.json"))
        }
    }
}

private enum Golden {
    static var folder: URL? {
        ProcessInfo.processInfo.environment["SLICERKIT_GOLDEN_DIR"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
        }
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import SlicerKitConformance
import SlicerKitOrca
import Testing

/// OrcaSlicer on the device against the desktop OrcaSlicer of the same release: each golden
/// case (`Golden/baselines.json`) sliced here with its profiles must match the desktop app's
/// G-code (CI slices it with the desktop command line on Linux: ci.yml and apple.yml).
///
/// SLICERKIT_GOLDEN_DIR (TEST_RUNNER_SLICERKIT_GOLDEN_DIR under xcodebuild) names the folder
/// of desktop G-code, one `<case id>.gcode` per case; without it the suite is skipped.
/// The comparisons go to SLICERKIT_GOLDEN_REPORT as `golden-orcaslicer.json` when it's set.
@Suite("OrcaSlicer against the desktop app",
       .enabled(if: OrcaSlicerEngine().availability == .available && Golden.folder != nil))
struct OrcaGoldenTests {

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
        let cases = try GoldenCases.load()
        let engine = OrcaSlicerEngine()
        let library = try await engine.bundledProfiles

        var tolerances = GoldenComparison.Tolerances()
        tolerances.ignoredSettings = Self.ignoredSettings
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("OrcaGolden-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }

        var comparisons: [String: GoldenComparison] = [:]
        for item in cases.cases {
            let fixture = try cases.fixture(item)
            let reference = golden.appendingPathComponent("\(fixture.id).gcode")
            guard FileManager.default.fileExists(atPath: reference.path) else {
                Issue.record("\(fixture.id): no desktop G-code at \(reference.path)")
                continue
            }
            let folder = work.appendingPathComponent(fixture.id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The desktop command line arranges the models, so the engine does too.
            let file = try await SlicingSession.slice(try cases.plate(item, writingFilesTo: folder), with: engine,
                                                      configuration: try cases.configuration(for: item, in: library),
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

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Golden.writeReport(try encoder.encode(Report(engine: engine.descriptor, comparisons: comparisons)),
                               named: "golden-orcaslicer.json")
    }
}

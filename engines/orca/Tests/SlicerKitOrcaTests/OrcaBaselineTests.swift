// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitConformance
import SlicerKitOrca
import Testing

/// The engine's results for each golden case against the ones recorded in
/// `Golden/baselines.json`, so any change in what the engine slices shows up in review: an
/// engine or core bump that moves them re-records them in the same PR (Golden/README.md).
///
/// With SLICERKIT_BASELINES_RECORD=1 (TEST_RUNNER_… under xcodebuild) the results are written
/// into baselines.json instead of failing. With SLICERKIT_GOLDEN_REPORT set, the measured file
/// goes there as `baselines.json`, and the changes beyond the tolerances as
/// `baselines-diff.md` (only when there are some).
@Suite("OrcaSlicer's recorded baselines", .enabled(if: OrcaSlicerEngine().availability == .available))
struct OrcaBaselineTests {

    @Test("Every golden case slices as recorded")
    func matchesBaselines() async throws {
        let recorded = try GoldenCases.load()
        let engine = OrcaSlicerEngine()
        let library = try await engine.bundledProfiles
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("OrcaBaselines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }

        var measured = recorded
        measured.recordedWith = "\(engine.descriptor.name) \(engine.descriptor.version) r\(engine.descriptor.revision)"
        var changes: [Change] = []
        for (index, item) in recorded.cases.enumerated() {
            let folder = work.appendingPathComponent(item.id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fixture = try recorded.fixture(item)
            let plate = item.input == "soup" ? fixture.soupPlate : try recorded.plate(item, writingFilesTo: folder)
            let file = try await SlicingSession.slice(plate, with: engine,
                                                      configuration: try recorded.configuration(for: item, in: library),
                                                      to: folder.appendingPathComponent("\(item.id).gcode"))
            let result = try Self.measure(file.url, settings: recorded.settings)
            measured.cases[index].expected = result
            changes += Self.changes(item.id, from: item.expected, to: result, within: recorded.tolerances)
        }

        try Golden.writeReport(try measured.encoded(), named: "baselines.json")
        if !changes.isEmpty {
            let table = ["| Case | Measure | Recorded | Now |", "|---|---|---|---|"]
                + changes.map { "| \($0.id) | \($0.measure) | \($0.recorded) | \($0.now) |" }
            try Golden.writeReport(Data((table.joined(separator: "\n") + "\n").utf8), named: "baselines-diff.md")
        }
        if Golden.recording {
            try measured.encoded().write(to: GoldenCases.url)
            print("Recorded \(measured.cases.count) baselines in \(GoldenCases.url.path); \(changes.count) changes beyond the tolerances")
        } else {
            for change in changes {
                Issue.record("\(change.id): \(change.measure) is \(change.now), recorded \(change.recorded) (re-record with engines/orca/scripts/golden/baselines.sh --record)")
            }
        }
    }

    struct Change {
        var id: String
        var measure: String
        var recorded: String
        var now: String
    }

    static func measure(_ url: URL, settings keys: [String]) throws -> GoldenCases.Result {
        let text = try String(contentsOf: url, encoding: .utf8)
        let statistics = GCodeStatistics(gcode: text)
        let metadata = GCodeDocument(string: text).metadata
        func rounded(_ value: Double, _ places: Double) -> Double { (value * places).rounded() / places }
        return GoldenCases.Result(
            layers: statistics.layerCount,
            heightMm: rounded(statistics.height, 100),
            filamentMm: rounded(metadata.filamentMillimeters ?? 0, 100),
            filamentG: rounded(metadata.filamentGrams ?? 0, 100),
            timeS: Int((statistics.estimatedSeconds ?? 0).rounded()),
            settings: statistics.settings.filter { keys.contains($0.key) })
    }

    static func changes(_ id: String, from old: GoldenCases.Result?, to new: GoldenCases.Result,
                        within tolerances: GoldenCases.Tolerances) -> [Change] {
        guard let old else { return [Change(id: id, measure: "everything", recorded: "not recorded", now: "measured")] }
        var changes: [Change] = []
        func check(_ measure: String, _ a: Double, _ b: Double, within tolerance: Double) {
            if abs(b - a) > tolerance {
                changes.append(Change(id: id, measure: measure, recorded: "\(a)", now: "\(b)"))
            }
        }
        if old.layers != new.layers {
            changes.append(Change(id: id, measure: "layers", recorded: "\(old.layers)", now: "\(new.layers)"))
        }
        check("height_mm", old.heightMm, new.heightMm, within: tolerances.heightMm)
        check("filament_mm", old.filamentMm, new.filamentMm, within: tolerances.filament * old.filamentMm)
        check("filament_g", old.filamentG, new.filamentG, within: tolerances.filament * old.filamentG)
        check("time_s", Double(old.timeS), Double(new.timeS), within: tolerances.time * Double(old.timeS))
        for key in Set(old.settings.keys).union(new.settings.keys).sorted() where old.settings[key] != new.settings[key] {
            changes.append(Change(id: id, measure: key, recorded: old.settings[key] ?? "–", now: new.settings[key] ?? "–"))
        }
        return changes
    }
}

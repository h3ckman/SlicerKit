// SPDX-License-Identifier: AGPL-3.0-only
import SlicerKit
import SlicerKitConformance
import SlicerKitPrusa
import Testing

/// SlicerKit's conformance kit against PrusaSlicer. The report goes where SLICERKIT_RESULTS points
/// (TEST_RUNNER_SLICERKIT_RESULTS under xcodebuild), for the scoreboard.
@Suite("PrusaSlicer conformance")
struct PrusaConformanceTests {
    @Test("PrusaSlicer passes the conformance kit")
    func conformance() async throws {
        let engine = PrusaSlicerEngine()
        var options = ConformanceSuite.Options()
        if let printer = try? await Prusa.ender() { options.printer = printer.name }
        let report = await ConformanceSuite(engine: engine, options: options).run()
        for check in report.checks where check.detail != nil {  // what failed, what was left out, and the counts
            print("conformance \(check.outcome.rawValue): \(check.id): \(check.detail ?? "")")
        }
        for check in report.failures {
            Issue.record("\(check.id): \(check.detail ?? "")")
        }
        #expect(engine.descriptor.capabilities == [
            .cancel, .progress, .estimate, .meshInput, .stlInput, .objectLabels, .thumbnails, .treeSupports, .organicSupports,
            .arachneWalls,
        ])
        try report.writeIfRequested()
    }
}

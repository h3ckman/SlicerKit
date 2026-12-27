// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKit
import SlicerKitConformance
import Testing

/// The conformance kit against SKTestEngine: the engine passes, and the kit catches an
/// engine that breaks the contract.
@Suite("Conformance kit")
struct TestEngineConformanceTests {
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    var options: ConformanceSuite.Options {
        var options = ConformanceSuite.Options()
        options.checksGeometry = false  // the test engine prints a cube whatever the model
        options.slowJobOverrides = ["sktest_layer_delay_ms": "100"]  // ten seconds uncancelled, so jobs.cancel never skips on a loaded runner
        return options
    }

    @Test("The test engine passes every check")
    func testEnginePasses() async throws {
        let report = await ConformanceSuite(engine: engine, options: options).run()
        for check in report.failures {
            Issue.record("\(check.id): \(check.detail ?? "")")
        }
        #expect(report.passed)
        #expect(report.engine.id == "sktest")
        let ids = report.checks.map(\.id)
        for expected in ["abi.negotiation", "abi.table", "abi.info", "settings.common", "settings.readBack", "profiles.resolve", "profiles.defaults",
                         "jobs.cube_20mm", "jobs.d20_30mm", "jobs.deterministic", "jobs.copies", "jobs.brim", "jobs.meshInput",
                         "jobs.estimate", "jobs.cancel", "errors.unreadableModel", "errors.outsideBuildVolume"] {
            #expect(ids.contains(expected), "\(expected)")
        }
        #expect(report.checks.filter { $0.outcome == .skipped }.isEmpty, "the test engine implements everything")
        #expect(report.fixtures.map(\.fixture) == ConformanceFixture.standard.map(\.id))
        let cube = try #require(report.fixtures.first)
        #expect(cube.layers == 100)
        #expect(cube.triangles == 12)
        #expect(cube.profile == "Cube Printer 0.4 nozzle / 0.20mm Standard / Generic PLA")
        #expect(cube.normalizedSHA256.count == 64)
        try report.writeIfRequested()
    }

    @Test("A report round-trips through JSON and is written where SLICERKIT_RESULTS says")
    func reportFiles() async throws {
        var options = options
        options.fixtures = [.cube]
        let report = await ConformanceSuite(engine: engine, options: options).run()
        let decoded = try ConformanceReport(jsonData: try report.jsonData())
        #expect(decoded.checks == report.checks)
        #expect(decoded.fixtures == report.fixtures)
        #expect(abs(decoded.date.timeIntervalSince(report.date)) < 1)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("results-\(UUID().uuidString)")
        #expect(try report.writeIfRequested(environment: [:]) == nil)
        let url = try #require(try report.writeIfRequested(environment: ["SLICERKIT_RESULTS": folder.path]))
        #expect(url.lastPathComponent.hasPrefix("sktest-1.0.0-r1-"))
        #expect(url.pathExtension == "json")
    }

    @Test("An engine that never answers its entry point fails the kit at once")
    func unavailableEngine() async {
        let broken = NativeEngine(entryPoint: { _ in nil }, resources: .main)
        let report = await ConformanceSuite(engine: broken).run()
        #expect(!report.passed)
        #expect(report.checks.map(\.id) == ["engine.available"])
    }

    @Test("Geometry checks catch a print that isn't the model's shape")
    func geometry() async {
        var options = options
        options.fixtures = [.d20]
        options.checksGeometry = true
        let report = await ConformanceSuite(engine: engine, options: options).run()
        let d20 = report.checks.first { $0.id == "jobs.d20_30mm" }
        #expect(d20?.outcome == .failed, "the test engine prints a 20 mm cube for the d20")
    }

    @Test("A default that isn't in the list, or doesn't fit its printer, fails the kit; naming none passes")
    func defaults() async throws {
        var options = options
        options.fixtures = []
        func outcome(_ change: @Sendable @escaping (inout PrinterProfile) -> Void) async -> ConformanceReport.Check? {
            let engine = EngineWithChangedPrinters(nativeEngine: self.engine, change: change)
            return await ConformanceSuite(engine: engine, options: options).run().checks.first { $0.id == "profiles.defaults" }
        }
        let missing = await outcome { $0.defaultProcessID = "SKTest/Nowhere" }
        #expect(missing?.outcome == .failed)
        #expect(missing?.detail?.contains("SKTest/Nowhere") == true)
        // The draft process is meant for the big printer only, so the small one can't start with it.
        let unfit = await outcome { $0.defaultProcessID = "SKTest/0.30mm Draft" }
        #expect(unfit?.outcome == .failed)
        let filament = await outcome { $0.defaultFilamentID = "SKTest/Nowhere" }
        #expect(filament?.outcome == .failed)
        let none = await outcome { $0.defaultProcessID = nil; $0.defaultFilamentID = nil }
        #expect(none?.outcome == .passed)
    }

    @Test("A brim that's set but not printed, or printed when it's off, fails the kit", arguments: [
        ("0", "a width of 5 mm prints no brim"), ("3", "a width of 0 prints a brim"),
    ])
    func brim(printed: String, problem: String) async {
        var options = options
        options.fixtures = []
        options.overrides = ["sktest_brim_width": printed]  // what a broken engine prints, whatever is set
        let check = await ConformanceSuite(engine: engine, options: options).run().checks.first { $0.id == "jobs.brim" }
        #expect(check?.outcome == .failed)
        #expect(check?.detail?.hasPrefix(problem) == true, "\(check?.detail ?? "no detail")")
    }

    @Test("A check that's marked skipped doesn't run, and the report says why")
    func skippedChecks() async {
        var options = options
        options.fixtures = []
        options.overrides = ["sktest_brim_width": "0"]  // the check would fail
        options.skippedChecks = ["jobs.brim": "prints none: https://example.com/issues/1"]
        let report = await ConformanceSuite(engine: engine, options: options).run()
        #expect(report.passed)
        #expect(report.checks.filter { $0.outcome == .skipped }.map(\.id) == ["jobs.brim"])
        #expect(report.checks.first { $0.id == "jobs.brim" }?.detail == "prints none: https://example.com/issues/1")
    }

    @Test("Normalizing drops tool stamps and paths, nothing else")
    func normalizing() {
        let gcode = "; generated by X 1.0 on 2026-12-10\nG1 X1\n; file /tmp/run-1/out.gcode\nG1 X2"
        #expect(ConformanceSuite.normalized(gcode, removing: ["/tmp/run-1"]) == "G1 X1\nG1 X2")
    }
}

/// The test engine with its printers changed, for contracts it keeps itself.
private struct EngineWithChangedPrinters: SlicingEngine {
    let nativeEngine: NativeEngine
    let change: @Sendable (inout PrinterProfile) -> Void

    var descriptor: EngineDescriptor { nativeEngine.descriptor }
    var availability: EngineAvailability { nativeEngine.availability }
    var bundledProfiles: ProfileLibrary {
        get async throws {
            let library = try await nativeEngine.bundledProfiles
            var printers = library.printers
            for index in printers.indices { change(&printers[index]) }
            return ProfileLibrary(source: library.source, printers: printers, processes: library.processes,
                                  filaments: library.filaments)
        }
    }
}

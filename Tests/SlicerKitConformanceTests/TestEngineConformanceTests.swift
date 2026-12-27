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
                         "jobs.cube_20mm", "jobs.d20_30mm", "jobs.deterministic", "jobs.copies", "jobs.bedCenter", "jobs.brim", "jobs.meshInput",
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
            let engine = EngineWithChangedProfiles(nativeEngine: self.engine) { printers, _ in
                for index in printers.indices { change(&printers[index]) }
            }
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

    @Test("A bed that isn't where the engine places parts fails the kit; listing none skips the check")
    func bedCenter() async {
        var options = options
        options.fixtures = []
        func check(_ outline: [SIMD2<Double>]?) async -> ConformanceReport.Check? {
            let engine = EngineWithChangedProfiles(nativeEngine: self.engine) { printers, _ in
                for index in printers.indices { printers[index].bedOutline = outline }
            }
            return await ConformanceSuite(engine: engine, options: options).run().checks.first { $0.id == "jobs.bedCenter" }
        }
        let right = await check([[0, 0], [220, 0], [220, 220], [0, 220]])
        #expect(right?.outcome == .passed)
        // As wide and as deep as the real one, but 5 mm to the side.
        let shifted = await check([[5, 0], [225, 0], [225, 220], [5, 220]])
        #expect(shifted?.outcome == .failed)
        #expect(shifted?.detail == "the part's middle is at 110.0, 110.0 mm in the G-code; the listed bed's is at 115.0, 110.0 mm")
        let none = await check(nil)
        #expect(none?.outcome == .skipped)
        #expect(none?.detail == "the engine doesn't list Cube Printer 0.4 nozzle's bed")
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

    @Test("Leaving out any one check leaves every other as it was")
    func skippingLeavesOutOneCheck() async {
        var options = options
        options.fixtures = [.cube]
        options.overrides = ["sktest_brim_width": "0"]  // a broken engine, which only jobs.brim finds
        options.slowJobOverrides = ["sktest_layer_delay_ms": "20"]  // two seconds uncancelled, since the kit runs once per check
        let all = await ConformanceSuite(engine: engine, options: options).run()
        #expect(all.failures.map(\.id) == ["jobs.brim"])
        for id in all.checks.map(\.id) where id != "engine.available" {
            options.skippedChecks = [id: "known: https://example.com/issues/1"]
            let report = await ConformanceSuite(engine: engine, options: options).run()
            #expect(report.checks.map(\.id) == all.checks.map(\.id), "without \(id)")
            #expect(report.checks.filter { $0.outcome == .skipped }.map(\.id) == [id], "without \(id)")
            #expect(report.failures.map(\.id) == (id == "jobs.brim" ? [] : ["jobs.brim"]), "without \(id)")
            if id != "jobs.cube_20mm" {
                #expect(report.fixtures.first?.profile == "Cube Printer 0.4 nozzle / 0.20mm Standard / Generic PLA", "without \(id)")
            }
        }
    }

    @Test("Whether the engine is available is always checked, and so is the rest")
    func availabilityIsNeverSkipped() async {
        var options = options
        options.fixtures = []
        options.skippedChecks = ["engine.available": "known: https://example.com/issues/1"]
        let report = await ConformanceSuite(engine: engine, options: options).run()
        #expect(report.checks.count > 1)
        #expect(report.checks.allSatisfy { $0.outcome == .passed })
        let broken = await ConformanceSuite(engine: NativeEngine(entryPoint: { _ in nil }, resources: .main), options: options).run()
        #expect(!broken.passed)
    }

    @Test("An engine whose settings or profiles don't load fails, whatever is left out")
    func loadingFails() async {
        var options = options
        options.fixtures = []
        func outcomes(_ what: EngineThatCannotLoad.What, without id: String) async -> [String: ConformanceReport.Outcome] {
            options.skippedChecks = [id: "known: https://example.com/issues/1"]
            let report = await ConformanceSuite(engine: EngineThatCannotLoad(nativeEngine: engine, what: what), options: options).run()
            #expect(!report.passed, "without \(id)")
            return Dictionary(uniqueKeysWithValues: report.checks.map { ($0.id, $0.outcome) })
        }
        let withoutSchema = await outcomes(.settings, without: "settings.schema")
        for id in ["settings.common", "settings.readBack", "jobs.brim"] { #expect(withoutSchema[id] == .failed, "\(id)") }
        let withoutProfiles = await outcomes(.profiles, without: "profiles.bundled")
        for id in ["profiles.defaults", "profiles.resolve", "jobs.deterministic"] { #expect(withoutProfiles[id] == .failed, "\(id)") }
    }

    @Test("A printer with nothing to print with fails the kit, and doesn't crash it")
    func printerWithoutProcesses() async {
        var options = options
        options.fixtures = []
        options.printer = "Cube Printer 0.4 nozzle"
        let engine = EngineWithChangedProfiles(nativeEngine: engine) { _, processes in
            for index in processes.indices { processes[index].compatiblePrinterIDs = [] }
        }
        let check = await ConformanceSuite(engine: engine, options: options).run().checks.first { $0.id == "profiles.bundled" }
        #expect(check?.outcome == .failed)
        #expect(check?.detail == "no process fits Cube Printer 0.4 nozzle")
    }

    @Test("Shared settings that read back wrong fail the kit, each one named", arguments: [
        ("supports", ["supports: set choice(\"normal\"), read choice(\"off\")", "supports: set choice(\"tree\"), read choice(\"off\")"]),
        ("layer_height", ["layer_height: set number(0.22), read number(0.5)"]),
        ("no_brim", ["brim_width: set number(5.0), read number(0.0)"]),
        ("brim", ["brim_width: set number(0.0), read number(5.0)"]),
    ])
    func readBack(misread: String, problems: [String]) async {
        var options = options
        options.fixtures = []
        options.overrides = ["sktest_misread": misread]
        let check = await ConformanceSuite(engine: engine, options: options).run().checks.first { $0.id == "settings.readBack" }
        #expect(check?.outcome == .failed)
        #expect(check?.detail == problems.joined(separator: "; "))
    }

    @Test("The report counts the profiles, and the processes that every printer is offered")
    func profileCounts() async {
        var options = options
        options.fixtures = []
        func check(_ engine: some SlicingEngine) async -> ConformanceReport.Check? {
            await ConformanceSuite(engine: engine, options: options).run().checks.first { $0.id == "profiles.bundled" }
        }
        let counted = await check(engine)
        #expect(counted?.outcome == .passed)
        #expect(counted?.detail == "printers: 2, processes: 3 (offered to every printer: 1), filaments: 2")
        // What Orca's engine did (#138): the kit can't know it's wrong, but the report shows it.
        let lost = await check(EngineWithChangedProfiles(nativeEngine: engine) { _, processes in
            for index in processes.indices { processes[index].compatiblePrinterIDs = nil }
        })
        #expect(lost?.detail == "printers: 2, processes: 3 (offered to every printer: 3), filaments: 2")
    }

    @Test("Normalizing drops tool stamps and paths, nothing else")
    func normalizing() {
        let gcode = "; generated by X 1.0 on 2026-12-10\nG1 X1\n; file /tmp/run-1/out.gcode\nG1 X2"
        #expect(ConformanceSuite.normalized(gcode, removing: ["/tmp/run-1"]) == "G1 X1\nG1 X2")
    }
}

/// The test engine with its profiles changed, for contracts it keeps itself.
private struct EngineWithChangedProfiles: SlicingEngine {
    let nativeEngine: NativeEngine
    let change: @Sendable (inout [PrinterProfile], inout [ProcessProfile]) -> Void

    var descriptor: EngineDescriptor { nativeEngine.descriptor }
    var availability: EngineAvailability { nativeEngine.availability }
    var bundledProfiles: ProfileLibrary {
        get async throws {
            let library = try await nativeEngine.bundledProfiles
            var printers = library.printers, processes = library.processes
            change(&printers, &processes)
            return ProfileLibrary(source: library.source, printers: printers, processes: processes, filaments: library.filaments)
        }
    }
}

/// The test engine, unable to load its settings or its profiles.
private struct EngineThatCannotLoad: SlicingEngine {
    enum What { case settings, profiles }
    let nativeEngine: NativeEngine
    let what: What

    var descriptor: EngineDescriptor { nativeEngine.descriptor }
    var availability: EngineAvailability { nativeEngine.availability }
    var settingsSchema: SettingsSchema {
        get async throws {
            if what == .settings { throw SlicingSession.Error.engine(message: "no settings") }
            return try await nativeEngine.settingsSchema
        }
    }
    var bundledProfiles: ProfileLibrary {
        get async throws {
            if what == .profiles { throw SlicingSession.Error.engine(message: "no profiles") }
            return try await nativeEngine.bundledProfiles
        }
    }
}

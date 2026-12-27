// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKit
import Testing

/// The settings schema, common settings, overrides, and profiles, against the test engine.
@Suite("Settings and profiles")
struct SettingsTests {
    let engine = NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main)

    @Test("The schema comes from the engine, with groups, limits, choices, and common settings")
    func schema() async throws {
        let schema = try await engine.settingsSchema
        #expect(schema.version == "sktest-1.0.0")
        #expect(schema.groups.map(\.id) == ["quality", "walls", "infill", "support", "temperature", "machine", "test"])
        let layerHeight = try #require(schema["layer_height"])
        #expect(layerHeight.kind == .float)
        #expect(layerHeight.unit == "mm")
        #expect(layerHeight.defaultValue == "0.2")
        #expect(layerHeight.minimum == 0.01 && layerHeight.maximum == 1)
        #expect(layerHeight.mode == .simple)
        #expect(layerHeight.common == .layerHeight)
        let supports = try #require(schema.settings(for: .supports).first)
        #expect(supports.key == "support")
        #expect(supports.kind == .enumeration)
        #expect(supports.options.map(\.common) == ["off", "normal", "tree"])
        #expect(schema.settings(for: .brimWidth).map(\.key) == ["brim_type", "brim_width"])
        #expect(schema["brim_type"]?.options.map(\.common) == [nil, "off", "outer"])
        #expect(schema["no_such_setting"] == nil)
        #expect(schema.settings.count == 21)
        // Every common setting the engine maps is one SlicerKit knows.
        let mapped = Set(schema.settings.compactMap(\.common))
        #expect(mapped.isSubset(of: Set(CommonSetting.allCases)))
        #expect(mapped.count == 13)
    }

    @Test("The bundled profiles load, and a slice with them uses the process's layer height")
    func bundledProfiles() async throws {
        let library = try await engine.bundledProfiles
        #expect(library.engineID == "sktest")
        #expect(library.printers.map(\.name) == ["Cube Printer 0.4 nozzle", "Big Cube Printer 0.6 nozzle"])
        let printer = try library.printer(named: "Cube Printer 0.4 nozzle")
        #expect(library.processes(for: printer).map(\.name) == ["0.20mm Standard", "0.12mm Fine"])
        let configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: "0.12mm Fine", for: printer),
            filament: try library.filament(named: "Generic PETG", for: printer))
        let fixture = try Fixture()
        let file = try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration,
                                                  to: fixture.folder.appendingPathComponent("fine.gcode"))
        #expect(file.layerCount == 167)
        #expect(file.settingsHash.count == 64)
    }

    @Test("Profiles load from a folder in the engine's format")
    func folderProfiles() async throws {
        let fixture = try Fixture()
        try Data(Self.otherProfiles.utf8).write(to: fixture.folder.appendingPathComponent("sktest-profiles.json"))
        let library = try await engine.profiles(contentsOf: fixture.folder)
        #expect(library.source.folder == fixture.folder)
        #expect(library.printers.map(\.name) == ["My Cube Printer"])
        let printer = library.printers[0]
        let configuration = SlicingSession.Configuration(
            printer: printer, process: try library.process(named: "Quick 0.28", for: printer),
            filament: try library.filament(named: "Basic PLA", for: printer))
        let file = try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration,
                                                  to: fixture.folder.appendingPathComponent("quick.gcode"))
        #expect(file.layerCount == 71)

        await #expect(throws: SlicingSession.Error.self) {
            _ = try await engine.profiles(contentsOf: fixture.folder.appendingPathComponent("missing"))
        }
    }

    @Test("Common settings reach the engine's own keys")
    func commonSettings() async throws {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.common[.layerHeight] = .millimeters(0.25)
        configuration.common[.infillDensity] = .percent(40)
        configuration.common[.supports] = .choice("tree")
        configuration.common[.wallCount] = .count(3)
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
        try session.process(requests: [.resolvedSettings, .gcode(to: fixture.folder.appendingPathComponent("c.gcode"))])
        let results = try await results(of: session)
        guard case .resolvedSettings(let settings)? = results.first else {
            Issue.record("expected resolved settings first, got \(results)")
            return
        }
        #expect(settings.values["layer_height"] == "0.25")
        #expect(settings.values["infill_density"] == "40%")
        #expect(settings.values["support"] == "tree")
        #expect(settings.values["wall_loops"] == "3")
        #expect(settings.sha256.count == 64)
        guard case .gcode(let file)? = results.last else {
            Issue.record("expected G-code last")
            return
        }
        #expect(file.layerCount == 80)
        #expect(file.settingsHash == settings.sha256)
    }

    @Test("A brim is as wide as it's set, and gone at 0, whatever kind the profile has")
    func brim() async throws {
        let fixture = try Fixture()
        // The outermost line's distance from the 20 mm cube, or nil without a brim.
        func printed(_ configuration: SlicingSession.Configuration) async throws -> Double? {
            let url = fixture.folder.appendingPathComponent("brim.gcode")
            _ = try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration, to: url)
            let brim = try await GCodeDocument(contentsOf: url).moves.filter { $0.kind == .extrusion && $0.feature == .brim }
            guard let low = brim.map(\.end.x).min(), let high = brim.map(\.end.x).max() else { return nil }
            return (Double(high - low) - 20) / 2
        }
        for kind in ["auto", "none", "outer"] {
            var configuration = SlicingSession.Configuration()
            configuration.overrides = ["brim_type": kind, "brim_width": "8"]
            let asItComes: SettingValue? = ["none": .millimeters(0), "outer": .millimeters(8)][kind]
            #expect(try await engine.commonSettings(for: configuration)[.brimWidth] == asItComes, "\(kind)")
            let brim = try await printed(configuration)
            #expect((brim != nil) == (kind == "outer"), "\(kind)")
        }
        for width in [5.0, 0] {
            var configuration = SlicingSession.Configuration()
            configuration.common[.brimWidth] = .millimeters(width)
            #expect(try await engine.commonSettings(for: configuration)[.brimWidth] == .millimeters(width))
            let brim = try await printed(configuration)
            #expect(width == 0 ? brim == nil : abs((brim ?? 0) - width) < 0.5, "set \(width), printed \(brim ?? 0) in whole lines")
        }
    }

    @Test("Overrides win over common settings")
    func overridesWin() async throws {
        var configuration = SlicingSession.Configuration()
        configuration.common[.layerHeight] = .millimeters(0.25)
        configuration.overrides["layer_height"] = "0.1"
        let fixture = try Fixture()
        let file = try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration,
                                                  to: fixture.folder.appendingPathComponent("o.gcode"))
        #expect(file.layerCount == 200)
    }

    @Test("Unknown, out-of-range, and unsupported settings fail with the setting named")
    func badSettings() async throws {
        let fixture = try Fixture()
        let output = fixture.folder.appendingPathComponent("bad.gcode")
        let cases: [(SlicingSession.Configuration, SlicingSession.Error)] = {
            var unknown = SlicingSession.Configuration()
            unknown.overrides["ironing_type"] = "top"
            var range = SlicingSession.Configuration()
            range.overrides["infill_density"] = "150%"
            var choice = SlicingSession.Configuration()
            choice.common[.supports] = .choice("organic")
            var kind = SlicingSession.Configuration()
            kind.common[.infillDensity] = .choice("lots")
            var unsupported = SlicingSession.Configuration()
            unsupported.common[CommonSetting(rawValue: "ironing")] = .choice("top")
            return [
                (unknown, .unknownSetting("ironing_type")),
                (range, .invalidSetting("infill_density", reason: "")),
                (choice, .invalidSetting("support", reason: "")),
                (kind, .invalidSetting("infill_density", reason: "")),
                (unsupported, .unsupportedSetting(CommonSetting(rawValue: "ironing"))),
            ]
        }()
        for (configuration, expected) in cases {
            await #expect {
                _ = try await SlicingSession.slice(fixture.plate, with: engine, configuration: configuration, to: output)
            } throws: { error in
                switch (error as? SlicingSession.Error, expected) {
                case (.invalidSetting(let key, let reason)?, .invalidSetting(let expectedKey, _)):
                    return key == expectedKey && !reason.isEmpty
                case (let actual?, _):
                    return actual == expected
                default:
                    return false
                }
            }
        }
    }

    @Test("Engine warnings about the configuration arrive as warnings")
    func configurationWarnings() async throws {
        let fixture = try Fixture()
        var configuration = SlicingSession.Configuration()
        configuration.overrides["layer_height"] = "0.4"
        let session = try SlicingSession(engine: engine, plate: fixture.plate, configuration: configuration)
        try session.process(requests: [.gcode(to: fixture.folder.appendingPathComponent("w.gcode"))])
        var warnings: [SlicingSession.Warning] = []
        var file: GCodeFile?
        for try await output in session.outputs {
            if case .warning(let warning) = output { warnings.append(warning) }
            if case .requestComplete(_, .gcode(let result)) = output { file = result }
            if case .processingComplete = output { break }
        }
        #expect(warnings.map(\.code) == ["setting:layer_height"])
        #expect(file?.warnings == warnings)
    }

    @Test("A choice that means two things is listed once, and still carries both")
    func oneChoiceTwoMeanings() throws {
        // PrusaSlicer's: one value prints supports of either kind, and the style beside it decides.
        let json = """
            {"version": "1", "groups": [{"id": "supports", "label": "Supports", "settings": [
              {"key": "supports", "type": "enum", "unit": null, "default": "none", "min": null, "max": null, "label": "Supports",
               "tooltip": null, "category": null, "mode": "simple", "common": "supports",
               "enum": [{"value": "none", "label": "None", "common": "off"}, {"value": "painted", "label": "Painted", "common": null},
                        {"value": "everywhere", "label": "Everywhere", "common": "normal"},
                        {"value": "everywhere", "label": "Everywhere", "common": "tree"}]},
              {"key": "style", "type": "enum", "unit": null, "default": "grid", "min": null, "max": null, "label": "Style",
               "tooltip": null, "category": null, "mode": "simple", "common": "supports",
               "enum": [{"value": "grid", "label": "Grid", "common": "normal"}, {"value": "organic", "label": "Organic", "common": "tree"}]}
            ]}]}
            """
        let schema = try JSONDecoder().decode(SettingsSchema.self, from: Data(json.utf8))
        #expect(schema["supports"]?.options.map(\.value) == ["none", "painted", "everywhere"], "what a screen lists")
        let supports = try #require(schema["supports"]), style = try #require(schema["style"])
        for choice in ["normal", "tree"] {
            #expect(try supports.engineValue(for: .choice(choice)) == "everywhere")
        }
        #expect(try style.engineValue(for: .choice("tree")) == "organic")
        #expect(try JSONDecoder().decode(SettingsSchema.self, from: JSONEncoder().encode(schema)) == schema)
    }

    @Test("A configuration carries to another library: same printer model, nearest process and filament")
    func carried() async throws {
        let library = try await engine.bundledProfiles
        let fixture = try Fixture()
        try Data(Self.otherProfiles.utf8).write(to: fixture.folder.appendingPathComponent("sktest-profiles.json"))
        let other = try await engine.profiles(contentsOf: fixture.folder)

        let printer = try library.printer(named: "Cube Printer 0.4 nozzle")
        var configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: "0.20mm Standard", for: printer),
            filament: try library.filament(named: "Generic PLA", for: printer))
        configuration.common[.infillDensity] = .percent(30)
        configuration.overrides["wall_loops"] = "4"

        #expect(other.matchingPrinter(for: printer)?.name == "My Cube Printer")
        let (carried, report) = try configuration.carried(to: other)
        #expect(carried.printer?.name == "My Cube Printer")
        #expect(carried.process?.name == "Fine 0.20", "same layer height wins")
        #expect(carried.filament?.name == "Basic PLA", "same material wins")
        #expect(carried.common == configuration.common)
        #expect(carried.overrides.isEmpty)
        #expect(report.droppedOverrides == ["wall_loops": "4"])
        #expect(report.substitutions.map(\.kind) == [.printer, .process, .filament])
        #expect(!report.isLossless)

        // Back again: names match exactly, nothing substituted.
        let (back, backReport) = try SlicingSession.Configuration(
            printer: carried.printer!, process: carried.process!, filament: carried.filament!).carried(to: library)
        #expect(back.printer == printer)
        #expect(back.process?.name == "0.20mm Standard")
        #expect(backReport.substitutions.map(\.kind) == [.printer, .process, .filament])

        let (same, sameReport) = try configuration.carried(to: library)
        #expect(same.printer == configuration.printer)
        #expect(sameReport.substitutions.isEmpty)

        let lonely = ProfileLibrary(source: other.source, printers: [], processes: [], filaments: [])
        #expect(throws: ProfileLibrary.LookupError.self) { _ = try configuration.carried(to: lonely) }
    }

    // MARK: Helpers

    /// A profiles folder in the test engine's format, with other names than the built-in ones.
    static let otherProfiles = """
        {"printers":[{"id":"Mine/Cube","name":"My Cube Printer","vendor":"sktest","model":"Cube Printer",
                      "nozzle_diameter":0.4,"settings":{"bed_size":"200"}}],
         "processes":[{"id":"Mine/Quick","name":"Quick 0.28","vendor":"Mine","compatible_printers":null,
                       "settings":{"layer_height":"0.28"}},
                      {"id":"Mine/Fine","name":"Fine 0.20","vendor":"Mine","compatible_printers":null,
                       "settings":{"layer_height":"0.2"}}],
         "filaments":[{"id":"Mine/PETG","name":"Basic PETG","vendor":"Mine","compatible_printers":null,"settings":{}},
                      {"id":"Mine/PLA","name":"Basic PLA","vendor":"Mine","compatible_printers":null,"settings":{}}]}
        """

    private func results(of session: SlicingSession) async throws -> [SlicingSession.Result] {
        var results: [SlicingSession.Result] = []
        for try await output in session.outputs {
            switch output {
            case .requestComplete(_, let result): results.append(result)
            case .requestError(_, let error): throw error
            case .processingComplete, .processingCancelled: return results
            default: continue
            }
        }
        return results
    }
}

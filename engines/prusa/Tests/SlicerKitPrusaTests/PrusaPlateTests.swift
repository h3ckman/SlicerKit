// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitPrusa
import Testing
#if canImport(ImageIO)
import ImageIO
#endif

/// What's on the plate and how it's set, in the G-code.
@Suite("Slicing with PrusaSlicer")
struct PrusaPlateTests {
    // MARK: One object at a time

    private func oneAtATime(_ models: [Plate.Model]) async throws -> [SlicingSession.Warning] {
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.overrides["complete_objects"] = "1"
        let sliced = try await Prusa.slice(models, configuration)
        #expect(sliced.file.layerCount > 0)
        return sliced.file.warnings.filter { $0.code == "print_head_clearance" }
    }

    @Test("Objects printed one at a time come with a warning that names them")
    func objectsOneAtATime() async throws {
        let warnings = try await oneAtATime([Prusa.cube(10, name: "left part", x: -50), Prusa.cube(10, name: "right part", x: 50)])
        #expect(warnings.count == 1)
        let message = try #require(warnings.first?.message)
        #expect(message.contains("left part") && message.contains("right part"), "\(message)")
        #expect(warnings.first?.objects == ["left part", "right part"])
    }

    @Test("An object and its copy count as two")
    func copiesOneAtATime() async throws {
        let warnings = try await oneAtATime([Prusa.cube(10, name: "part", copies: 2)])
        #expect(warnings.count == 1)
        #expect(warnings.first?.message.contains("part") == true)
    }

    @Test("One object printed by itself has no warning")
    func oneObject() async throws {
        #expect(try await oneAtATime([Prusa.cube(10, name: "part")]).isEmpty)
    }

    // MARK: Settings

    @Test("Supports hold up what hangs over", arguments: [("normal", "grid"), ("tree", "organic")])
    func supports(choice: String, style: String) async throws {
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.common[.supports] = .choice("off")
        #expect(try await Prusa.slice([Prusa.table()], configuration).filament(.support) == 0)
        configuration.common[.supports] = .choice(choice)
        let settings = try await Prusa.resolved(configuration)
        #expect(settings["support_material"] == "everywhere")
        #expect(settings["support_material_style"] == style)
        #expect(try await Prusa.engine.commonSettings(for: configuration)[.supports] == .choice(choice))
        let sliced = try await Prusa.slice([Prusa.table()], configuration)
        #expect(sliced.filament(.support) > 50, "\(sliced.filament(.support)) mm of filament")
    }

    @Test("A layer the nozzle can't print fails with a sentence")
    func layerTooHigh() async throws {
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.common[.layerHeight] = .millimeters(0.7)
        do {
            _ = try await Prusa.slice([Prusa.cube(10)], configuration)
            Issue.record("0.7 mm layers from a 0.4 mm nozzle")
        } catch let error as SlicingSession.Error {
            let sentence = try #require(error.errorDescription) + " " + (error.failureReason ?? "")
            #expect(sentence.localizedCaseInsensitiveContains("layer height"), "\(sentence)")
        }
    }

    @Test("The shared temperatures reach the first layer and the others")
    func temperatures() async throws {
        var configuration = try await Prusa.configuration(Prusa.ender())
        let before = try await Prusa.resolved(configuration)
        configuration.common[.nozzleTemperature] = .number(217)
        configuration.common[.bedTemperature] = .number(57)
        let settings = try await Prusa.resolved(configuration)
        for key: SettingKey in ["temperature", "first_layer_temperature"] {
            #expect(before[key] != nil && before[key] != "217")
            #expect(settings[key] == "217", "\(key)")
        }
        for key: SettingKey in ["bed_temperature", "first_layer_bed_temperature"] {
            #expect(before[key] != nil && before[key] != "57")
            #expect(settings[key] == "57", "\(key)")
        }
        let sliced = try await Prusa.slice([Prusa.cube(10)], configuration)
        #expect(sliced.values("S", in: ["M104", "M109"]).max() == 217)
        #expect(Set(sliced.values("S", in: ["M140", "M190"])) == [57, 0])
    }

    @Test("A brim width makes a brim, and 0 makes none")
    func brim() async throws {
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.overrides["skirts"] = "0"
        configuration.common[.brimWidth] = .millimeters(0)
        #expect(try await Prusa.resolved(configuration)["brim_type"] == "no_brim")
        let without = try await Prusa.slice([Prusa.cube(10)], configuration)
        #expect(!without.text.contains("TYPE:Skirt/Brim"))
        configuration.common[.brimWidth] = .millimeters(5)
        let settings = try await Prusa.resolved(configuration)
        #expect(settings["brim_type"] == "outer_only")
        #expect(settings["brim_width"].flatMap(Double.init) == 5)
        let with = try await Prusa.slice([Prusa.cube(10)], configuration)
        #expect(with.text.contains("TYPE:Skirt/Brim"))
        #expect(with.file.estimate.filamentMillimeters > without.file.estimate.filamentMillimeters + 20)
    }

    @Test("A slicer's own setting wins over the filament's exception to it")
    func overrideBeatsTheFilament() async throws {
        // This filament has a retraction of its own, which PrusaSlicer uses instead of the printer's
        // and writes as "filament_retract_length".
        var configuration = try await Prusa.configuration(Prusa.coreOne(), filament: "Generic FLEX")
        let before = try await Prusa.slice([Prusa.cube(10)], configuration)
        configuration.overrides["retract_length"] = "1.25"
        let after = try await Prusa.slice([Prusa.cube(10)], configuration)
        func own(_ sliced: Prusa.Sliced) -> Substring? {
            sliced.text.split(separator: "\n").first { $0.hasPrefix("; filament_retract_length = ") }
        }
        #expect(own(before) != nil && own(before) != own(after), "\(own(before) ?? "none")")
        #expect(own(after) == "; filament_retract_length = 1.25")
        #expect(after.text.contains("\n; retract_length = 1.25\n"))
        // How far the filament goes back before a travel.
        #expect(after.values("E", in: ["G1"]).filter { $0 < 0 }.contains(-1.25))
        #expect(!before.values("E", in: ["G1"]).contains(-1.25))
    }

    @Test("An unknown setting and a value that isn't one are refused by name")
    func badOverrides() async throws {
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.overrides = ["no_such_setting": "1"]
        await #expect(throws: SlicingSession.Error.unknownSetting("no_such_setting")) {
            _ = try await Prusa.resolved(configuration)
        }
        configuration.overrides = ["fill_pattern": "no_such_pattern"]
        do {
            _ = try await Prusa.resolved(configuration)
            Issue.record("a fill pattern that doesn't exist")
        } catch SlicingSession.Error.invalidSetting(let key, _) {
            #expect(key == "fill_pattern")
        }
    }

    // MARK: The file

    @Test("The G-code holds both of PrusaSlicer's settings blocks")
    func settingsBlocks() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(10)], Prusa.configuration(Prusa.ender()))
        /// The lines between two others, without the comment marks.
        func block(_ name: String) throws -> [Substring] {
            let lines = sliced.text.split(separator: "\n")
            let begin = try #require(lines.firstIndex(of: "; \(name) = begin"), "\(name)")
            let end = try #require(lines.firstIndex(of: "; \(name) = end"), "\(name)")
            return lines[(begin + 1)..<end].map { $0.dropFirst(2) }
        }
        let json = try JSONSerialization.jsonObject(with: Data(try block("prusaslicer_json_config").joined().utf8))
        #expect((json as? [String: Any])?.isEmpty == false)
        let settings = try block("prusaslicer_config")
        #expect(settings.contains("layer_height = 0.16"))
        #expect(settings.contains("nozzle_diameter = 0.4"))
        #expect(settings.count > 200)
    }

    @Test("Scripts in a profile are dropped, never run")
    func scripts() async throws {
        let folder = try Prusa.folder()
        let trace = folder.appendingPathComponent("the-script-ran")
        let script = folder.appendingPathComponent("script.sh")
        try "#!/bin/sh\ntouch '\(trace.path)'\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let library = try await Prusa.engine.profiles(contentsOf: try OwnProfiles.write(in: folder, postProcess: script.path))
        let printer = try #require(library.printers.first)
        let configuration = SlicingSession.Configuration(printer: printer, process: try #require(library.defaultProcess(for: printer)),
                                                         filament: try #require(library.defaultFilament(for: printer)))
        #expect(try await Prusa.resolved(configuration)["post_process", default: ""] == "")
        let sliced = try await Prusa.slice([Prusa.cube(10)], configuration)
        #expect(!sliced.text.contains(script.lastPathComponent))
        #expect(!FileManager.default.fileExists(atPath: trace.path))
    }

    @Test("Object labels are the printer's kind, or none", arguments: [true, false])
    func labels(isOn: Bool) async throws {
        for (printer, line) in [(try await Prusa.coreOne(), "M486"), (try await Prusa.ender(), "; printing object")] {
            var configuration = try await Prusa.configuration(printer)
            configuration.labelsObjects = isOn
            let sliced = try await Prusa.slice([Prusa.cube(10, name: "left", x: -20), Prusa.cube(10, name: "right", x: 20)], configuration)
            #expect(sliced.text.contains("\n\(line)") == isOn, "\(printer.name)")
        }
    }

    @Test("Labels that are asked for are there, though the settings turn them off or the firmware has none", arguments: [
        ("marlin2", "M486 S0"), ("marlin", "M486 S0"), ("klipper", "EXCLUDE_OBJECT_START NAME="), ("smoothie", "; printing object left"),
    ])
    func labelsAskedFor(firmware: String, line: String) async throws {
        for style in ["disabled", "firmware"] {
            var configuration = try await Prusa.configuration(Prusa.ender())
            configuration.labelsObjects = true
            // PrusaSlicer writes the printer's limits for Marlin only.
            configuration.overrides = ["gcode_flavor": .init(firmware), "gcode_label_objects": .init(style), "machine_limits_usage": "time_estimate_only"]
            let sliced = try await Prusa.slice([Prusa.cube(10, name: "left", x: -20), Prusa.cube(10, name: "right", x: 20)], configuration)
            #expect(sliced.text.contains("\n\(line)"), "\(firmware), \(style)")
        }
    }

    @Test("A line break in a model's name starts no line of G-code", arguments: ["\n", "\r", "\r\n"])
    func nameWithLineBreak(lineBreak: String) async throws {
        for printer in [try await Prusa.coreOne(), try await Prusa.ender()] {
            let configuration = try await Prusa.configuration(printer)
            let sliced = try await Prusa.slice([Prusa.cube(10, name: "part\(lineBreak)M104 S299 ;")], configuration)
            let lines = sliced.text.split { $0.isNewline }
            #expect(!lines.contains { $0.hasPrefix("M104 S299") }, "\(printer.name)")
            #expect(sliced.text.contains("part M104 S299") || sliced.text.contains("part  M104 S299"), "\(printer.name)")
        }
    }

    #if canImport(ImageIO)
    @Test("The pictures show the model: opaque in the middle, transparent at the corners")
    func picturesShowTheModel() async throws {
        let printer = try await Prusa.coreOne()
        var configuration = try await Prusa.configuration(printer)
        configuration.thumbnails = try #require(printer.thumbnails)
        let sliced = try await Prusa.slice([Prusa.cube(20)], configuration)
        #expect(sliced.file.thumbnails.map { [$0.width, $0.height] } == [[16, 16], [313, 173], [480, 240], [380, 285]])
        #expect(sliced.file.thumbnails.map(\.format) == [.qoi, .qoi, .qoi, .png])
        let png = try #require(sliced.file.thumbnails.last)
        let source = try #require(CGImageSourceCreateWithData(png.data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 380 && image.height == 285)
        var pixels = [UInt8](repeating: 0, count: 380 * 285 * 4)
        let context = try #require(CGContext(data: &pixels, width: 380, height: 285, bitsPerComponent: 8, bytesPerRow: 380 * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 380, height: 285))
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * 380 + x) * 4 + 3] }
        #expect(alpha(190, 142) == 255)
        #expect([alpha(1, 1), alpha(378, 1), alpha(1, 283), alpha(378, 283)] == [0, 0, 0, 0])
    }
    #endif

    @Test("A copy that doesn't fit on the bed is an error that names the object")
    func tooManyCopies() async throws {
        let configuration = try await Prusa.configuration(Prusa.ender())
        do {
            _ = try await Prusa.slice([Prusa.cube(150, name: "big part", copies: 4)], configuration)
            Issue.record("four 150 mm cubes on a 220 mm bed")
        } catch SlicingSession.Error.outsideBuildVolume(let name) {
            #expect(name == "big part")
        }
    }
}

/// A maker, a printer and its three profiles written for these tests, in PrusaSlicer 3.0's format.
enum OwnProfiles {
    static func write(in folder: URL, postProcess: String) throws -> URL {
        let vendor = folder.appendingPathComponent("profiles/own/Acme")
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)
        let files = [
            "vendor.yaml": """
                kind: vendor
                id: Acme
                name: Acme
                version: 1.0.0
                features:
                  tool:
                    nozzle_high_flow: {default: false, user_editable: false}
                    nozzle_diameter: {default: 0.4, user_editable: false}
                printer_families:
                  - {label: Cube, base_model: CUBE, printer_configs_order: [cube]}
                ---
                kind: printer
                technology: FFF
                name: Acme Cube
                id: CUBE
                model: {base_model: CUBE, model: CUBE}
                tool_count: 1
                ---
                kind: tool
                technology: FFF
                id: '0.4'
                name: '0.4'
                features:
                  nozzle_diameter: {default: 0.4}
                ---
                kind: sheet
                id: standard
                name: Standard
                type: standard
                ---
                kind: printer_config
                id: cube
                name: Acme Cube
                printer: CUBE
                legacy_printer_model: [CUBE]
                tool_count: 1
                tools:
                - tool: '0.4'
                sheet: standard
                """,
            "printer.yaml": profile("printer", "Acme Cube", [
                "bed_shape: [0x0, 200x0, 200x200, 0x200]", "max_print_height: 200", "gcode_flavor: marlin",
                "start_gcode: \"G28\\nG1 Z5 F3000\"", "default_print: Fine",
            ]),
            "print.yaml": profile("print", "Fine", ["layer_height: 0.2", "default_material: Plastic", "post_process: ['\(postProcess)']"]),
            "tool.yaml": profile("tool_print", "Tool", []),
            "filament.yaml": profile("filament", "Plastic", ["temperature: 200", "first_layer_temperature: 200", "filament_type: PLA"]),
        ]
        for (name, text) in files {
            try (text + "\n").write(to: vendor.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return folder.appendingPathComponent("profiles")
    }

    private static func profile(_ kind: String, _ name: String, _ values: [String]) -> String {
        """
        kind: \(kind)
        id: \(name)
        variants:
          - condition: printer.model == "CUBE"
            id: \(name) values
            name: \(name)
        """ + (values.isEmpty ? "" : "\n    values:\n" + values.map { "      \($0)" }.joined(separator: "\n"))
    }
}

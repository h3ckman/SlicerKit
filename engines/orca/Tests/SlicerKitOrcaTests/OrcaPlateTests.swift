// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import Testing

/// Which build plate the engine heats the bed for. OrcaSlicer keeps a bed temperature for each
/// kind of plate, and nobody picks one here, so it has to be the one its desktop app starts with.
extension OrcaSlicerEngineTests {
    @Test("The bed is as hot as the filament says for the plate the desktop app starts with", .newerThanRelease060, arguments: [
        ("Generic PLA @System", 55, 55), ("Generic PETG @System", 80, 80), ("Generic ABS @System", 105, 100),
        ("Generic TPU @System", 35, 35), ("Generic PLA @Creality", 60, 60),
    ])
    func bedTemperature(filament: String, firstLayer: Int, after: Int) async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: Self.printerName)
        let configuration = SlicingSession.Configuration(
            printer: printer, process: try library.process(named: Self.processName, for: printer),
            filament: try library.filament(named: filament, for: printer))
        let folder = try folder()
        let url = folder.appendingPathComponent("bed.gcode")
        _ = try await SlicingSession.slice(Plate(modelsAt: [try writeCube(size: 20, in: folder)]), with: engine,
                                           configuration: configuration, to: url)
        /// What each line with this command sets.
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        func set(_ commands: String...) -> [Int] {
            lines.compactMap { line in
                let words = line.split(separator: " ")
                guard let command = words.first, commands.contains(String(command)) else { return nil }
                return words.first { $0.hasPrefix("S") }.flatMap { Int($0.dropFirst()) }
            }
        }
        print("bed for \(filament): waits for \(set("M190")), sets \(set("M140", "M190"))")
        #expect(set("M190") == [firstLayer], "the wait before the first layer")
        #expect(set("M140", "M190").last { $0 > 0 } == after, "the rest of the print")
    }

    @Test("The plate is the printer's own, else the High Temp Plate, and an override wins", .newerThanRelease060)
    func plate() async throws {
        let root = try folder()
        func machine(_ name: String, from parent: String? = nil, plate: String? = nil) -> [String: Any] {
            var machine: [String: Any] = ["name": name, "instantiation": name.hasPrefix("base") ? "false" : "true"]
            machine["inherits"] = parent
            machine["default_bed_type"] = plate
            return machine
        }
        try writeBundle("Acme", machines: [
            machine("base textured", plate: "Textured PEI Plate"),
            machine("Says nothing"),
            machine("Says a name", plate: "Engineering Plate"),
            machine("Says a number", plate: "4"),
            machine("Its parent's", from: "base textured"),
            machine("Its own", from: "base textured", plate: "Cool Plate"),
            machine("Says none", from: "base textured", plate: ""),
            machine("Unknown name", plate: "Acme Plate"),
            machine("Unknown number", plate: "99"),
        ], processes: [["name": "Any", "instantiation": "true"]], filaments: [["name": "PLA", "instantiation": "true"]], in: root)

        let library = try await engine.profiles(contentsOf: root)
        let cube = Plate(modelsAt: [try writeCube(size: 20, in: root)])
        var plates: [String: String] = [:]
        for printer in library.printers {
            var configuration = SlicingSession.Configuration(
                printer: printer, process: try library.process(named: "Any", for: printer),
                filament: try library.filament(named: "PLA", for: printer))
            plates[printer.name] = try await resolved(configuration, cube)["curr_bed_type"]
            configuration.overrides["curr_bed_type"] = "Textured Cool Plate"
            #expect(try await resolved(configuration, cube)["curr_bed_type"] == "Textured Cool Plate", "\(printer.name)")
        }
        #expect(plates == [
            "Says nothing": "High Temp Plate", "Says a name": "Engineering Plate", "Says a number": "Textured PEI Plate",
            "Its parent's": "Textured PEI Plate", "Its own": "Cool Plate", "Says none": "High Temp Plate",
            "Unknown name": "High Temp Plate", "Unknown number": "High Temp Plate",
        ])
    }
}

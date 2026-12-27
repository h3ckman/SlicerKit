// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitConformance
import SlicerKitOrca
import Testing
#if canImport(UIKit)
import UIKit
#endif

/// OrcaSlicer through SlicerKit's Swift API, the way an app uses it. Runs where the engine
/// binary exists (iOS, the iOS Simulator); skipped elsewhere.
@Suite("OrcaSlicer through SlicingSession", .enabled(if: OrcaSlicerEngine().availability == .available))
struct OrcaSlicerEngineTests {
    let engine = OrcaSlicerEngine()

    static let printerName = "Creality Ender-3 Pro 0.4 nozzle"
    static let processName = "0.20mm Standard @Creality Ender3 Pro 0.4"
    static let filamentName = "Generic PLA @System"

    func configuration() async throws -> SlicingSession.Configuration {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: Self.printerName)
        var configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: Self.processName, for: printer),
            filament: try library.filament(named: Self.filamentName, for: printer))
        configuration.overrides = ["sparse_infill_density": "15%"]
        return configuration
    }

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlicerKitOrcaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A 20 mm cube as an ASCII STL, corner at the origin.
    func writeCube(size: Double, in folder: URL) throws -> URL {
        let s = size
        let v: [(Double, Double, Double)] = [(0,0,0), (s,0,0), (s,s,0), (0,s,0), (0,0,s), (s,0,s), (s,s,s), (0,s,s)]
        let faces = [(0,2,1), (0,3,2), (4,5,6), (4,6,7), (0,1,5), (0,5,4), (1,2,6), (1,6,5), (2,3,7), (2,7,6), (3,0,4), (3,4,7)]
        var text = "solid cube\n"
        for (a, b, c) in faces {
            text += "facet normal 0 0 0\nouter loop\n"
            for i in [a, b, c] { text += "vertex \(v[i].0) \(v[i].1) \(v[i].2)\n" }
            text += "endloop\nendfacet\n"
        }
        text += "endsolid cube\n"
        let url = folder.appendingPathComponent("cube_\(Int(size))mm.stl")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Orca's own settings for a slice with `configuration`.
    func resolved(_ configuration: SlicingSession.Configuration, _ plate: Plate) async throws -> [SettingKey: String] {
        let session = try SlicingSession(engine: engine, plate: plate, configuration: configuration)
        try session.process(requests: [.resolvedSettings])
        var values: [SettingKey: String] = [:]
        for try await output in session.outputs {
            if case .requestComplete(_, .resolvedSettings(let settings)) = output { values = settings.values }
            if case .requestError(_, let error) = output { throw error }
            if case .processingComplete = output { break }
        }
        return values
    }

    @Test("Common settings reach Orca's keys, supports included")
    func commonSettings() async throws {
        var configuration = try await configuration()
        configuration.overrides["sparse_infill_density"] = nil  // an override would win over the common setting
        configuration.common[.supports] = .choice("tree")
        configuration.common[.infillDensity] = .percent(25)
        configuration.common[.bedTemperature] = .celsius(65)
        let values = try await resolved(configuration, Plate(modelsAt: [try writeCube(size: 20, in: try folder())]))
        #expect(values["enable_support"] == "1")
        #expect(values["support_type"] == "tree(auto)")
        #expect(values["sparse_infill_density"] == "25%")
        #expect(values["hot_plate_temp"] == "65")
        #expect(values["textured_plate_temp"] == "65", "whichever plate the print is on")
    }

    #if canImport(UIKit)
    @Test("Thumbnails show the model: opaque in the middle, transparent at the corners")
    func thumbnailsShowTheModel() async throws {
        var configuration = try await configuration()
        configuration.thumbnails = [.init(width: 96, height: 96)]
        let folder = try folder()
        let file = try await SlicingSession.slice(Plate(modelsAt: [try writeCube(size: 20, in: folder)]), with: engine,
                                                  configuration: configuration, to: folder.appendingPathComponent("t.gcode"))
        let thumbnail = try #require(file.thumbnails.first)
        let image = try #require(UIImage(data: thumbnail.data)?.cgImage)
        #expect(image.width == 96 && image.height == 96)

        var pixels = [UInt8](repeating: 0, count: 96 * 96 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 96, height: 96, bitsPerComponent: 8,
                                          bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 96))
            return true
        }
        #expect(drawn)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * 96 + x) * 4 + 3] }
        #expect(alpha(48, 48) == 255, "the middle is the model")
        #expect(alpha(0, 0) == 0 && alpha(95, 95) == 0, "the corners are background")
        let opaque = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0 }.count
        #expect(opaque > 96 * 96 / 5 && opaque < 96 * 96 * 9 / 10, "the model covers \(opaque) of \(96 * 96) pixels")
    }
    #endif

    @Test("The engine describes itself")
    func descriptor() {
        #expect(engine.descriptor.id == "orcaslicer")
        #expect(engine.descriptor.name == "OrcaSlicer")
        #expect(engine.descriptor.license == "AGPL-3.0-only")
        #expect(!engine.descriptor.isPrerelease)
        #expect(engine.descriptor.capabilities.isSuperset(of: [.cancel, .progress, .stlInput, .objInput, .threeMFInput, .thumbnails]))
    }

    @Test("The bundled profiles include the Ender-3 Pro with matching processes and filaments")
    func bundledProfiles() async throws {
        let clock = ContinuousClock()
        var library: ProfileLibrary?
        let elapsed = try await clock.measure { library = try await engine.bundledProfiles }
        let profiles = try #require(library)
        print("bundled profiles: \(profiles.printers.count) printers, \(profiles.processes.count) processes, \(profiles.filaments.count) filaments in \(elapsed)")
        let printer = try profiles.printer(named: Self.printerName)
        #expect(printer.vendor == "Creality")
        #expect(printer.model == "Creality Ender-3 Pro")
        #expect(printer.nozzleDiameter == 0.4)
        #expect(profiles.processes(for: printer).contains { $0.name == Self.processName })
        #expect(profiles.filaments(for: printer).contains { $0.name == Self.filamentName })
    }

    /// Whether this is release 0.6.0's engine (revision 6), which is older than these sources:
    /// its catalog names no defaults and it doesn't map a brim's kind. An engine built from these
    /// sources says 6 as well until the next release, but it does at least one of the two. From
    /// revision 7 on this is false, whatever the engine does.
    static func isRelease060() async throws -> Bool {
        let engine = OrcaSlicerEngine()
        guard engine.descriptor.revision <= 6 else { return false }
        let namesDefaults = try await engine.bundledProfiles.printers.contains { $0.defaultProcessID != nil }
        let mapsBrimKind = try await engine.settingsSchema["brim_type"]?.common != nil
        return !namesDefaults && !mapsBrimKind
    }

    @Test("The Ender-3 Pro starts with the process and filament Orca's own profiles name", .newerThanRelease060)
    func printerDefaults() async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: Self.printerName)
        #expect(library.defaultProcess(for: printer)?.name == "0.20mm Standard @Creality Ender3 Pro 0.4")
        #expect(library.defaultFilament(for: printer)?.name == "Generic PLA @Creality")
        let petg = try #require(library.defaultFilament(for: printer, material: "PETG"))
        #expect(petg.name.contains("Generic PETG"))
    }

    @Test("Every printer but two starts with a process of its own, a renamed one included", .newerThanRelease060)
    func everyPrintersDefaults() async throws {
        let library = try await engine.bundledProfiles
        // The K1C's profile still says "0.20mm Standard @Creality K1C (0.4 nozzle)", its name before.
        let k1c = try library.printer(named: "Creality K1C 0.4 nozzle")
        #expect(library.defaultProcess(for: k1c)?.name == "0.20mm Standard @Creality K1C")

        let withProcess = library.printers.filter { library.defaultProcess(for: $0) != nil }
        let withFilament = library.printers.filter { library.defaultFilament(for: $0) != nil }
        print("defaults: \(withProcess.count) processes and \(withFilament.count) filaments for \(library.printers.count) printers")
        #expect(withProcess.count >= 118)
        #expect(withFilament.count >= 92)
        // No process of these two is called what they name: "0.10mm Standard" and "0.16mm Optimal".
        let without = Set(library.printers.map(\.name)).subtracting(withProcess.map(\.name))
        #expect(without.isSubset(of: ["Creality K2 0.2 nozzle", "Creality K2 Pro 0.2 nozzle"]), "\(without.sorted())")
        // What the engine names is in the list and fits the printer, or it names nothing.
        #expect(library.printers.filter { $0.defaultProcessID != nil }.map(\.id) == withProcess.map(\.id))
        #expect(library.printers.filter { $0.defaultFilamentID != nil }.map(\.id) == withFilament.map(\.id))
    }

    @Test("A process fits the printers its parent names: none is offered to every printer (#138)", .newerThanRelease060)
    func inheritedPrinters() async throws {
        let library = try await engine.bundledProfiles
        let name = "0.20mm Standard @Creality Ender5Pro (2019) 0.25"
        let k1c = try library.printer(named: "Creality K1C 0.4 nozzle")
        #expect(!library.processes(for: k1c).contains { $0.name == name })
        #expect(library.processes.first { $0.name == name }?.compatiblePrinterIDs == ["Creality/Creality Ender-5 Pro (2019) 0.25 nozzle"])
        let forEveryPrinter = library.processes.filter { $0.compatiblePrinterIDs == nil }.map(\.name)
        #expect(forEveryPrinter.isEmpty, "\(forEveryPrinter.count): \(forEveryPrinter.prefix(3))")
    }

    /// Writes a make's bundle in Orca's format: each profile is the content of its file.
    func writeBundle(_ make: String, machines: [[String: Any]], processes: [[String: Any]], filaments: [[String: Any]],
                     in root: URL) throws {
        var bundle: [String: Any] = ["name": make, "version": "1.0.0.0"]
        for (type, profiles) in [("machine", machines), ("process", processes), ("filament", filaments)] {
            let folder = root.appendingPathComponent("\(make)/\(type)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (index, profile) in profiles.enumerated() {
                try JSONSerialization.data(withJSONObject: profile).write(to: folder.appendingPathComponent("\(index).json"))
            }
            bundle["\(type)_list"] = profiles.indices.map { ["name": profiles[$0]["name"]!, "sub_path": "\(type)/\($0).json"] }
        }
        try JSONSerialization.data(withJSONObject: bundle).write(to: root.appendingPathComponent("\(make).json"))
    }

    @Test("What a profile's file doesn't say comes from its nearest parent that does", .newerThanRelease060)
    func inheritedCatalog() async throws {
        let root = try folder()
        func profile(_ name: String, from parent: String? = nil, _ values: [String: Any] = [:]) -> [String: Any] {
            var profile = values.merging(["name": name, "instantiation": name.hasPrefix("base") ? "false" : "true"]) { own, _ in own }
            profile["inherits"] = parent
            return profile
        }
        try writeBundle("Acme", machines: [
            profile("base machine", ["printer_model": "Acme Cube", "nozzle_diameter": ["0.4"], "default_filament_profile": ["Acme PLA"],
                                     "default_print_profile": "0.20mm Standard @Acme"]),
            profile("base big nozzle", from: "base machine", ["nozzle_diameter": ["0.6"]]),
            profile("Cube 0.4", from: "base machine"),
            profile("Cube 0.6", from: "base big nozzle", ["default_print_profile": "0.30mm Standard @Acme Cube (0.6 nozzle)",
                                                          "default_filament_profile": "Acme PETG;Acme PLA"]),
            profile("Cube 0.8", from: "base machine", ["nozzle_diameter": ["0.8"], "default_print_profile": "0.40mm Standard @Acme"]),
            profile("Cube 1.0", from: "base machine", ["nozzle_diameter": ["1.0"], "default_print_profile": ""]),
            profile("Sphere 0.4", from: "base machine", ["printer_model": "Acme Sphere", "default_print_profile": "0.30mm Standard @Acme 0.4"]),
            profile("Cone 0.4", from: "base machine", ["printer_model": "Acme Cone", "default_print_profile": "0.10mm Any @Acme Cone"]),
            profile("Ring 0.4", from: "base machine", ["printer_model": "Acme Ring", "default_print_profile": "0.10mm Any"]),
            profile("Tube 0.4", from: "base machine", ["printer_model": "Acme Tube", "default_print_profile": "base any"]),
            profile("Disc 0.4", from: "base machine", ["printer_model": "Acme Disc", "default_print_profile": "0.35mm Wide"]),
            profile("Blank"),
        ], processes: [
            profile("base process", ["compatible_printers": ["Cube 0.4"]]),
            profile("base in between", from: "base process"),
            profile("0.20mm Standard @Acme", from: "base in between"),
            profile("0.30mm Standard @Acme 0.6", from: "base process", ["compatible_printers": ["Cube 0.6"]]),
            profile("0.30mm Standard @Acme 0.4", from: "base process"),
            profile("0.30mm Standard @Acme Sphere", ["compatible_printers": ["Sphere 0.4"]]),
            profile("0.30mm Standard @Acme", ["compatible_printers": ["Cube 0.6"], "instantiation": "false"]),
            profile("0.30mm Draft @Acme 0.6", from: "base process", ["compatible_printers": ["Cube 0.6"]]),
            profile("0.40mm Standard @Acme A", ["compatible_printers": ["Cube 0.8"]]),
            profile("0.40mm Standard @Acme B", ["compatible_printers": ["Cube 0.8"]]),
            profile("0.10mm Any", from: "base process", ["compatible_printers": [String]()]),
            profile("0.10mm Text", from: "base process", ["compatible_printers": "\"Cube 0.6\";\"Cube 0.8\""]),
            profile("0.35mm Wide @Acme", ["compatible_printers": ["Disc 0.4"]]),
            profile("base any", ["compatible_printers": [""]]), profile("0.10mm Blank", from: "base any"),
            profile("0.10mm Orphan", from: "base that isn't there"),
            profile("base loop A", from: "base loop B"), profile("base loop B", from: "base loop A"),
            profile("0.10mm Loop", from: "base loop A"),
        ], filaments: [
            profile("Acme PLA", ["compatible_printers": ["Cube 0.4", "Cube 0.6"]]),
            profile("Acme PETG", ["compatible_printers": ["Cube 0.6"]]),
        ], in: root)

        let library = try await engine.profiles(contentsOf: root)
        let printers = Dictionary(uniqueKeysWithValues: library.printers.map { ($0.name, $0) })
        #expect(printers.mapValues(\.nozzleDiameter) == [
            "Cube 0.4": 0.4, "Cube 0.6": 0.6, "Cube 0.8": 0.8, "Cube 1.0": 1, "Sphere 0.4": 0.4, "Cone 0.4": 0.4,
            "Ring 0.4": 0.4, "Tube 0.4": 0.4, "Disc 0.4": 0.4, "Blank": nil,
        ])
        #expect(printers["Cube 0.6"]?.model == "Acme Cube", "its parent's parent's")
        #expect(printers["Sphere 0.4"]?.model == "Acme Sphere", "its own, not its parent's")
        #expect(printers["Blank"]?.model == nil)
        #expect(printers.mapValues(\.defaultProcessID) == [
            "Cube 0.4": "Acme/0.20mm Standard @Acme",  // its parent's
            "Cube 0.6": "Acme/0.30mm Standard @Acme 0.6",  // renamed: the one with the same words that lists it
            "Sphere 0.4": "Acme/0.30mm Standard @Acme Sphere",  // the one named is there, for another printer
            "Cube 0.8": nil,  // two could be the renamed one
            "Cube 1.0": nil,  // its own file says none, whatever its parent says
            "Cone 0.4": nil,  // the only one with the same words lists no printer
            "Ring 0.4": "Acme/0.10mm Any",  // the one named is for every printer
            "Tube 0.4": nil,  // the one named is only a base for others
            "Disc 0.4": "Acme/0.35mm Wide @Acme",  // renamed from a name without an "@"
            "Blank": nil,
        ])
        #expect(printers.mapValues(\.defaultFilamentID) == [
            "Cube 0.4": "Acme/Acme PLA",  // its parent's
            "Cube 0.6": "Acme/Acme PETG",  // the first of its own list, written as one text
            "Cube 0.8": nil, "Cube 1.0": nil, "Sphere 0.4": nil, "Cone 0.4": nil,  // the one named is for other printers
            "Ring 0.4": nil, "Tube 0.4": nil, "Disc 0.4": nil, "Blank": nil,
        ])

        let fits = Dictionary(uniqueKeysWithValues: library.processes.map { ($0.name, $0.compatiblePrinterIDs) })
        #expect(fits["0.20mm Standard @Acme"] == ["Acme/Cube 0.4"], "its parent's parent's")
        #expect(fits["0.30mm Standard @Acme 0.6"] == ["Acme/Cube 0.6"], "its own, not its parent's")
        #expect(fits["0.10mm Any"] == .some(nil), "its own empty list means every printer")
        #expect(fits["0.10mm Text"] == ["Acme/Cube 0.6", "Acme/Cube 0.8"], "a list written as one text")
        #expect(fits["0.10mm Blank"] == .some(nil), "a list with only an empty name is an empty list")
        #expect(fits["0.10mm Orphan"] == .some(nil))
        #expect(fits["0.10mm Loop"] == .some(nil))
    }

    @Test("A saved printer finds its Orca profile, and one Orca doesn't carry finds none")
    func savedPrinter() async throws {
        let library = try await engine.bundledProfiles
        #expect(library.matchingPrinter(vendor: nil, model: "Ender-3 Pro", nozzleDiameter: 0.4)?.name == Self.printerName)
        #expect(library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro")?.name == Self.printerName)
        #expect(library.matchingPrinter(vendor: "Nobody", model: "Printer 9000", nozzleDiameter: 0.4) == nil)
    }

    @Test("A printer Orca has with other nozzles finds none, and the list shows its sizes")
    func savedPrinterWithAnotherNozzle() async throws {
        let library = try await engine.bundledProfiles
        #expect(library.matchingPrinter(vendor: "Creality", model: "K1C", nozzleDiameter: 0.2) == nil)
        let k1c = library.printers(vendor: nil, model: "K1C")
        #expect(k1c.allSatisfy { $0.name.hasPrefix("Creality K1C ") }, "\(k1c.map(\.name))")
        #expect(k1c.compactMap(\.nozzleDiameter).sorted() == [0.4, 0.6, 0.8])
        #expect(library.printers(vendor: "Nobody", model: "Printer 9000").isEmpty)
        // It has this one, under a name that people don't use.
        #expect(library.printers(vendor: "Creality", model: "Ender-5 Pro").isEmpty)
        #expect(!library.printers(vendor: "Creality", model: "Ender-5 Pro (2019)").isEmpty)
        // Every printer that ships is the one match for its own make, model, and nozzle.
        for printer in library.printers {
            let model = try #require(printer.model, "\(printer.name)")
            #expect(library.matchingPrinter(vendor: nil, model: model, nozzleDiameter: printer.nozzleDiameter) == printer)
        }
    }

    @Test("The shared settings of a choice of profiles read back without a plate")
    func settingsWithoutAPlate() async throws {
        var configuration = try await configuration()
        let values = try await engine.commonSettings(for: configuration)
        #expect(values[.layerHeight] == .millimeters(0.2))
        #expect(values[.infillDensity] == .percent(15))
        #expect(values[.supports] == .choice("off"))
        print("shared settings: \(values.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", "))")
        for choice in ["normal", "tree"] {
            configuration.common[.supports] = .choice(choice)
            #expect(try await engine.commonSettings(for: configuration)[.supports] == .choice(choice))
        }
    }

    /// Orca prints the brim that `brim_type` says and takes `brim_width` only for some kinds, so
    /// both have to follow what's set, whichever kind the profile comes with.
    @Test("A brim is as wide as it's set, and gone at 0, whatever kind the profile has", .newerThanRelease060, arguments: [
        ("Creality Ender-3 V3 SE 0.4 nozzle", "no_brim", SettingValue.millimeters(0)),
        ("Creality Ender-2 Pro 0.4 nozzle", "auto_brim", nil),
    ])
    func brim(printerName: String, kind: String, asItComes: SettingValue?) async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: printerName)
        var configuration = SlicingSession.Configuration(
            printer: printer, process: try #require(library.defaultProcess(for: printer)),
            filament: try library.filament(named: Self.filamentName, for: printer))
        let folder = try folder()
        let plate = Plate(modelsAt: [try writeCube(size: 20, in: folder)])

        // The profile's own brim: 5 mm on paper, and either none or one of Orca's own choosing in print.
        let own = try await resolved(configuration, plate)
        #expect(own["brim_type"] == kind)
        #expect(own["brim_width"] == "5")
        #expect(try await engine.commonSettings(for: configuration)[.brimWidth] == asItComes)

        configuration.common[.skirtLoops] = .count(0)
        for (width, type) in [(5.0, "outer_only"), (0, "no_brim")] {
            configuration.common[.brimWidth] = .millimeters(width)
            #expect(try await resolved(configuration, plate)["brim_type"] == type)
            #expect(try await engine.commonSettings(for: configuration)[.brimWidth] == .millimeters(width))
            let url = folder.appendingPathComponent("brim-\(Int(width)).gcode")
            _ = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: url)
            let lines = try await GCodeDocument(contentsOf: url).moves.filter { $0.kind == .extrusion && $0.feature == .brim }
            let xs = lines.flatMap { [$0.start.x, $0.end.x] }
            // Orca prints whole lines, an even number of them, so a little less than the width.
            let printed = lines.isEmpty ? 0 : (Double(xs.max()! - xs.min()!) - 20) / 2
            print("brim on \(printerName): set \(width) mm, printed \(printed) mm in \(lines.count) lines")
            #expect(width == 0 ? lines.isEmpty : abs(printed - width) < 1, "set \(width) mm, printed \(printed) mm")
        }
    }

    @Test("A 20 mm cube slices through SlicingSession.slice")
    func sliceCube() async throws {
        let folder = try folder()
        let output = folder.appendingPathComponent("cube_20mm.gcode")
        let plate = Plate(modelsAt: [try writeCube(size: 20, in: folder)])
        let configuration = try await configuration()

        let clock = ContinuousClock()
        var sliced: GCodeFile?
        let elapsed = try await clock.measure {
            sliced = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: output)
        }
        let file = try #require(sliced)
        print("cube_20mm: \(elapsed), \(file.layerCount) layers, \(file.estimate)")
        #expect(file.layerCount == 100)
        #expect(file.estimate.duration > .seconds(10 * 60) && file.estimate.duration < .seconds(60 * 60))
        #expect(file.estimate.filamentGrams > 2 && file.estimate.filamentGrams < 8)
        #expect(file.engine.id == "orcaslicer")

        // GCodeKit reads what the engine wrote.
        let metadata = try GCodeDocument.metadata(contentsOf: output)
        #expect(metadata.layerHeight == 0.2)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.contains(";TYPE:Outer wall"))
    }

    @Test("Progress, stages, and completion arrive on outputs")
    func outputs() async throws {
        let folder = try folder()
        let output = folder.appendingPathComponent("cube.gcode")
        let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [try writeCube(size: 20, in: folder)]),
                                         configuration: try await configuration())
        try session.process(requests: [.gcode(to: output)])
        var fractions: [Double] = []
        var stages: [SlicingSession.Stage] = []
        var completed = false
        for try await event in session.outputs {
            switch event {
            case .requestProgress(_, let fraction): fractions.append(fraction)
            case .requestProgressInfo(_, let info): if let stage = info.stage { stages.append(stage) }
            case .requestComplete(_, .gcode): completed = true
            case .requestError(_, let error): Issue.record("slice failed: \(error)")
            case .processingComplete, .processingCancelled: break
            default: continue
            }
            if case .processingComplete = event { break }
        }
        #expect(completed)
        #expect(fractions == fractions.sorted())
        #expect(fractions.last == 1)
        #expect(stages.first == .prepare && stages.last == .gcode)
    }

    @Test("Cancelling a big slice ends with processingCancelled")
    func cancel() async throws {
        let folder = try folder()
        let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [try writeCube(size: 150, in: folder)]),
                                         configuration: try await configuration())
        try session.process(requests: [.gcode(to: folder.appendingPathComponent("big.gcode"))])
        var cancelled = false
        for try await event in session.outputs {
            if case .requestProgress(_, let fraction) = event, fraction > 0.1 { session.cancel() }
            if case .processingCancelled = event { cancelled = true; break }
            if case .processingComplete = event { break }
        }
        #expect(cancelled)
    }

    /// Whether the engine binary has the shim of ABI 1.1 (error detail, joined vertices); the
    /// published binary may be older than these sources until the next release.
    static let hasABI11 = OrcaSlicerEngine().nativeEngine.library.abiMinor >= 1

    @Test("The twisted vase slices at 96 and 128 steps around, indexed or as a triangle soup (#66)",
          .enabled(if: hasABI11), arguments: [96, 128], [false, true])
    func twistedVase(segments: Int, soup: Bool) async throws {
        let fixture = ConformanceFixture.twistedVase(segments: segments)
        let file = try await SlicingSession.slice(soup ? fixture.soupPlate : fixture.meshPlate, with: engine,
                                                  configuration: try await configuration(),
                                                  to: try folder().appendingPathComponent("\(fixture.id).gcode"))
        #expect(file.layerCount == 450)
        #expect(!file.warnings.contains { $0.code == "empty_layers" })
    }

    @Test("A cone on its tip fails with Orca's reason, the object, and the height", .enabled(if: hasABI11))
    func emptyFirstLayer() async throws {
        // 20 mm tall, from a point on the bed to 20 mm across: nothing to print at 0.2 mm.
        let sides = 64
        var vertices: [SIMD3<Float>] = [[0, 0, 0], [0, 0, 20]]
        var indices: [UInt32] = []
        for i in 0..<sides {
            let angle = Float(i) / Float(sides) * 2 * .pi
            vertices.append([10 * cos(angle), 10 * sin(angle), 20])
            let a = UInt32(2 + i), b = UInt32(2 + (i + 1) % sides)
            indices += [0, b, a, 1, a, b]
        }
        let plate = Plate(models: [Plate.Model(mesh: Plate.Mesh(vertices: vertices, indices: indices), name: "Tip")])
        let error = await #expect(throws: SlicingSession.Error.self) {
            try await SlicingSession.slice(plate, with: engine, configuration: try await configuration(),
                                           to: try folder().appendingPathComponent("tip.gcode"))
        }
        guard case .unprintable(let problem)? = error else {
            Issue.record("expected unprintable, got \(String(describing: error))")
            return
        }
        #expect(problem.code == "empty_first_layer")
        #expect(problem.objects == ["Tip"])
        #expect(problem.height == 0.2)
        #expect(problem.message.hasPrefix("Tip: "))
        #expect(error?.recoverySuggestion != nil)
    }

    @Test("An unknown override fails with unknownSetting")
    func unknownOverride() async throws {
        let folder = try folder()
        var configuration = try await configuration()
        configuration.overrides["no_such_setting"] = "1"
        await #expect(throws: SlicingSession.Error.unknownSetting("no_such_setting")) {
            _ = try await SlicingSession.slice(Plate(modelsAt: [try writeCube(size: 20, in: folder)]), with: engine,
                                               configuration: configuration, to: folder.appendingPathComponent("x.gcode"))
        }
    }
}

extension Trait where Self == ConditionTrait {
    /// Skips a test on release 0.6.0's engine, which CI still slices with until the next release.
    static var newerThanRelease060: Self {
        .disabled("release 0.6.0's engine is older: https://github.com/h3ckman/SlicerKit/issues/134") {
            try await OrcaSlicerEngineTests.isRelease060()
        }
    }
}

/// SlicerKit's conformance kit against OrcaSlicer. The report goes where SLICERKIT_RESULTS
/// points (TEST_RUNNER_SLICERKIT_RESULTS under xcodebuild), for the scoreboard.
@Suite("OrcaSlicer conformance", .enabled(if: OrcaSlicerEngine().availability == .available))
struct OrcaConformanceTests {
    @Test("OrcaSlicer passes the conformance kit")
    func conformance() async throws {
        var options = ConformanceSuite.Options()
        options.printer = OrcaSlicerEngineTests.printerName
        options.process = OrcaSlicerEngineTests.processName
        options.filament = OrcaSlicerEngineTests.filamentName
        if try await OrcaSlicerEngineTests.isRelease060() {
            options.skippedChecks["jobs.brim"] = "release 0.6.0 doesn't map a brim's kind: https://github.com/h3ckman/SlicerKit/issues/134"
        }
        let report = await ConformanceSuite(engine: OrcaSlicerEngine(), options: options).run()
        for check in report.checks where check.detail != nil {  // what failed, what was left out, and the counts
            print("conformance \(check.outcome.rawValue): \(check.id): \(check.detail ?? "")")
        }
        for check in report.failures {
            Issue.record("\(check.id): \(check.detail ?? "")")
        }
        try report.writeIfRequested()
    }
}

@Suite("OrcaSlicer engine availability")
struct OrcaSlicerAvailabilityTests {
    @Test("Without the engine binary the engine reports itself unavailable instead of crashing")
    func availability() {
        let engine = OrcaSlicerEngine()
        #if os(iOS)
        #expect(engine.availability == .available)
        #else
        #expect(engine.availability != .available)
        #endif
    }
}

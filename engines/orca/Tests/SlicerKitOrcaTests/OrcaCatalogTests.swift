// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import Testing

/// What the list of profiles says about a printer's bed and pictures, and about what a filament
/// is made of. OrcaSlicer's profiles write each of these in more than one way.
extension OrcaSlicerEngineTests {
    @Test("The Ender-3 Pro is 220 × 220 × 250 mm, and the CR-6 SE's bed keeps its real corners", .newerThanRelease060)
    func bedSizes() async throws {
        let library = try await engine.bundledProfiles
        let ender = try library.printer(named: Self.printerName)
        #expect(ender.bedOutline == [[0, 0], [220, 0], [220, 220], [0, 220]])
        #expect(ender.printableHeight == 250)
        let cr6 = try library.printer(named: "Creality CR-6 SE 0.4 nozzle")
        #expect(cr6.bedOutline == [[5, 0], [230, 0], [230, 235], [5, 235]])
        #expect(cr6.bedCenter == [117.5, 117.5])
    }

    @Test("Every printer lists the bed and the height that the slicer goes by", .newerThanRelease060)
    func everyBed() async throws {
        let library = try await engine.bundledProfiles
        let cube = Plate(modelsAt: [try writeCube(size: 20, in: try folder())])
        var wrong: [String] = []
        for printer in library.printers {
            let configuration = SlicingSession.Configuration(
                printer: printer, process: try #require(library.processes(for: printer).first, "\(printer.name)"),
                filament: try #require(library.filaments(for: printer).first, "\(printer.name)"))
            let values = try await resolved(configuration, cube)
            let corners = try #require(values["printable_area"]).split(separator: ",").map { corner in
                corner.split(separator: "x").compactMap { Double($0) }
            }
            #expect(corners.count >= 3 && corners.allSatisfy { $0.count == 2 }, "\(printer.name): \(corners)")
            let height = try #require(values["printable_height"].flatMap(Double.init), "\(printer.name)")
            if printer.bedOutline?.map({ [$0.x, $0.y] }) != corners || printer.printableHeight != height {
                wrong.append("\(printer.name): \(corners), \(height)")
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) of \(library.printers.count), such as \(wrong.prefix(2))")
    }

    @Test("A part placed at the middle of a bed that doesn't start at 0 is printed there", .newerThanRelease060)
    func shiftedBed() async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: "Creality CR-6 SE 0.4 nozzle")
        var configuration = SlicingSession.Configuration(
            printer: printer, process: try #require(library.processes(for: printer).first),
            filament: try library.filament(named: Self.filamentName, for: printer))
        configuration.common[.skirtLoops] = .count(0)
        let folder = try folder(), url = folder.appendingPathComponent("shifted.gcode")
        // The cube's corner is at the origin, so this puts its middle on the bed's.
        let plate = Plate(models: [.init(url: try writeCube(size: 20, in: folder), transform: .init(translation: [-10, -10, 0]))])
        _ = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: url)
        let walls = GCodeDocument(data: try Data(contentsOf: url)).moves.filter { $0.kind == .extrusion && $0.feature == .outerWall }
        let xs = walls.flatMap { [$0.start.x, $0.end.x] }, ys = walls.flatMap { [$0.start.y, $0.end.y] }
        let center = try #require(printer.bedCenter)
        #expect(abs(Double(try #require(xs.min()) + #require(xs.max())) / 2 - center.x) < 0.1)
        #expect(abs(Double(try #require(ys.min()) + #require(ys.max())) / 2 - center.y) < 0.1)
    }

    @Test("A printer's bed, height, and pictures are read in every way they're written, and left out when nobody says", .newerThanRelease060)
    func printerFields() async throws {
        let root = try folder()
        func machine(_ name: String, from parent: String? = nil, _ values: [String: Any] = [:]) -> [String: Any] {
            var machine = values.merging(["name": name, "instantiation": name.hasPrefix("base") ? "false" : "true"]) { own, _ in own }
            machine["inherits"] = parent
            return machine
        }
        try writeBundle("Acme", machines: [
            machine("base list", ["printable_area": ["5x0", "230x0", "230x235", "5x235"], "printable_height": "250",
                                  "thumbnails": ["96x96", "300x300"], "thumbnails_format": "JPG"]),
            machine("base text", ["printable_area": "-10x-5.5,110x-5.5,110x100,-10x100", "printable_height": "180.5",
                                  "thumbnails": "96x96/PNG, 300x200/QOI"]),
            machine("Says nothing"),
            machine("From a list", from: "base list"),
            machine("From a text", from: "base text"),
            machine("Its own", from: "base list", ["printable_area": "0x0,100x0,50x80", "printable_height": "90", "thumbnails": ["64x64"]]),
            machine("Its own format", from: "base list", ["thumbnails_format": "PNG"]),
            machine("One text in a list", ["thumbnails": ["96x96/PNG, 300x300/JPG"]]),
            machine("No format", ["thumbnails": "48x48"]),
            machine("No pictures", from: "base list", ["thumbnails": [""]]),
            machine("Empty list", from: "base list", ["thumbnails": [String]()]),
            machine("A format we can't make", ["thumbnails": "96x96/COLPIC"]),
            machine("One we can", ["thumbnails": "96x96/COLPIC,48x48/PNG"]),
            machine("Nonsense", ["printable_area": "wide", "printable_height": "tall", "thumbnails": "big", "thumbnails_format": "HOLO"]),
            machine("Unknown format", ["thumbnails": "96x96/HOLO"]),
        ], processes: [["name": "Any", "instantiation": "true"]], filaments: [
            ["name": "base PETG", "filament_type": ["PETG"]],
            ["name": "From its parent", "instantiation": "true", "inherits": "base PETG"],
            ["name": "Its own", "instantiation": "true", "inherits": "base PETG", "filament_type": "PLA-CF"],
            ["name": "Generic PLA", "instantiation": "true"],
            ["name": "Empty", "instantiation": "true", "filament_type": [""]],
        ], in: root)
        let library = try await engine.profiles(contentsOf: root)

        let list: [SIMD2<Double>] = [[5, 0], [230, 0], [230, 235], [5, 235]]
        let text: [SIMD2<Double>] = [[-10, -5.5], [110, -5.5], [110, 100], [-10, 100]]
        let beds = Dictionary(uniqueKeysWithValues: library.printers.map { ($0.name, $0.bedOutline) })
        #expect(beds.compactMapValues { $0 } == [
            "From a list": list, "From a text": text, "Its own": [[0, 0], [100, 0], [50, 80]], "Its own format": list, "No pictures": list,
            "Empty list": list,
        ])
        let heights = Dictionary(uniqueKeysWithValues: library.printers.map { ($0.name, $0.printableHeight) })
        #expect(heights.compactMapValues { $0 } == [
            "From a list": 250, "From a text": 180.5, "Its own": 90, "Its own format": 250, "No pictures": 250, "Empty list": 250,
        ])
        let pictures = Dictionary(uniqueKeysWithValues: library.printers.map { ($0.name, $0.thumbnails) })
        typealias Picture = SlicingSession.ThumbnailSpecification
        let expected: [String: [Picture]] = [
            "From a list": [Picture(width: 96, height: 96, format: .jpg), Picture(width: 300, height: 300, format: .jpg)],
            "From a text": [Picture(width: 96, height: 96), Picture(width: 300, height: 200, format: .qoi)],
            "Its own": [Picture(width: 64, height: 64, format: .jpg)],  // its parent's format
            "Its own format": [Picture(width: 96, height: 96), Picture(width: 300, height: 300)],
            "One text in a list": [Picture(width: 96, height: 96), Picture(width: 300, height: 300, format: .jpg)],
            "No format": [Picture(width: 48, height: 48)],  // which is how Orca writes a PNG
            "No pictures": [], "Empty list": [],
            "One we can": [Picture(width: 48, height: 48)],
        ]
        #expect(pictures.compactMapValues { $0 } == expected)
        #expect(library.printers.allSatisfy { $0.otherModelNames.isEmpty })
        #expect(Dictionary(uniqueKeysWithValues: library.filaments.map { ($0.name, $0.material) }) == [
            "From its parent": "PETG", "Its own": "PLA-CF", "Generic PLA": nil, "Empty": nil,
        ])
    }

    @Test("Every filament lists its material, and none with a fiber in it passes for the plain one", .newerThanRelease060)
    func everyMaterial() async throws {
        let library = try await engine.bundledProfiles
        let unlisted = library.filaments.filter { $0.material == nil }.map(\.name)
        #expect(unlisted.isEmpty, "\(unlisted)")
        let printer = try library.printer(named: Self.printerName)
        let materials = Set(library.filaments.compactMap(\.material))
        // Whole words: "PETG" isn't a grade of "PET".
        func words(_ material: String) -> Set<Substring> { Set(material.split { $0 == " " || $0 == "-" }) }
        var filled = Set<String>()
        for filament in library.filaments {
            var alone = filament
            alone.compatiblePrinterIDs = nil
            let only = ProfileLibrary(source: library.source, printers: [printer], processes: [], filaments: [alone])
            // Which of the materials that ship this filament would be picked for.
            let picked = materials.filter { only.defaultFilament(for: printer, material: $0) != nil }
            let name = filament.name.prefix { $0 != "@" }
            if name.contains(/(CF|GF)\d*\b|Carbon|Glass|Kevlar/) {
                filled.insert(String(name))
                #expect(picked.allSatisfy { $0.contains(/CF|GF/) }, "\(filament.name) (\(filament.material ?? "")) for \(picked)")
            } else {
                // Its own, and at most a grade of it that the name says: "PLA Silk" for a "PLA".
                let own = try #require(filament.material)
                let isOwnOrGrade = { (material: String) in words(own).isSubset(of: words(material)) && !material.contains(/CF|GF/) }
                #expect(picked.contains(own) && picked.allSatisfy(isOwnOrGrade), "\(filament.name) (\(own)) for \(picked)")
            }
        }
        print("filaments with a fiber: \(filled.count)")
        #expect(filled.count > 50)
    }

    @Test("A grade that Orca lists as the plain material is found, a generic one first", .newerThanRelease060, arguments: [
        ("PLA Silk", "Generic PLA Silk"), ("PLA Matte", "Generic PLA Matte"), ("PETG HF", "Generic PETG HF"), ("TPU 95A", "Bambu TPU 95A"),
    ])
    func grades(asked: String, name: String) async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: Self.printerName)
        let filament = try #require(library.defaultFilament(for: printer, material: asked))
        #expect(filament.name.prefix { $0 != "@" }.trimmingCharacters(in: .whitespaces) == name)
        #expect(asked.hasPrefix(try #require(filament.material)))
    }
}

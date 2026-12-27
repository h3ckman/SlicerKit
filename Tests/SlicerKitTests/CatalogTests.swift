// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
@testable import SlicerKit
import Testing

/// What an engine's catalog says about a printer besides its name: its bed, its pictures, its
/// model's other names. And what a filament is made of.
@Suite("What the catalog says")
struct CatalogTests {
    static let source = ProfileSource(engineID: "sktest", folder: nil)

    static func library(_ json: String) throws -> ProfileLibrary {
        ProfileLibrary(source: source, catalog: try ABIJSON.decode(CatalogDocument.self, from: json))
    }

    static func printer(_ fields: String) throws -> PrinterProfile {
        try library(#"{"printers":[{"id":"V/P","name":"P","vendor":"V"\#(fields)}],"processes":[],"filaments":[]}"#).printers[0]
    }

    @Test("A printer's bed, height, pictures, and other names come from the catalog")
    func everyField() throws {
        let printer = try Self.printer(#"""
            ,"bed_outline":[[5,0],[230,0],[230,235],[5,235]],"printable_height":250.5,
            "thumbnails":[{"width":96,"height":96,"format":"png"},{"width":300,"height":200,"format":"jpg"}],
            "other_model_names":["P+","P Plus"]
            """#)
        #expect(printer.bedOutline == [[5, 0], [230, 0], [230, 235], [5, 235]])
        #expect(printer.printableHeight == 250.5)
        #expect(printer.thumbnails == [.init(width: 96, height: 96), .init(width: 300, height: 200, format: .jpg)])
        #expect(printer.otherModelNames == ["P+", "P Plus"])
    }

    @Test("A catalog without the new fields still loads, and so does one where they're null")
    func olderEngine() throws {
        for fields in ["", #","bed_outline":null,"printable_height":null,"thumbnails":null,"other_model_names":null"#] {
            let printer = try Self.printer(fields)
            #expect(printer.bedOutline == nil && printer.bedCenter == nil)
            #expect(printer.printableHeight == nil)
            #expect(printer.thumbnails == nil)
            #expect(printer.otherModelNames.isEmpty)
        }
    }

    @Test("A printer that wants no pictures says so, and one in an unknown format is left out")
    func pictures() throws {
        #expect(try Self.printer(#","thumbnails":[]"#).thumbnails == [])
        let known = #"{"width":96,"height":96,"format":"qoi"}"#, unknown = #"{"width":32,"height":32,"format":"holo"}"#
        #expect(try Self.printer(#","thumbnails":[\#(unknown),\#(known)]"#).thumbnails == [.init(width: 96, height: 96, format: .qoi)])
        #expect(try Self.printer(#","thumbnails":[\#(unknown)]"#).thumbnails == nil, "it does want one, so not an empty list")
    }

    @Test("The middle of the bed is the middle of the box around its corners")
    func bedCenter() throws {
        #expect(try Self.printer(#","bed_outline":[[5,0],[230,0],[230,235],[5,235]]"#).bedCenter == [117.5, 117.5])
        #expect(try Self.printer(#","bed_outline":[[-100,-50],[100,-50],[0,150]]"#).bedCenter == [0, 50], "not the mean of the corners")
        #expect(try Self.printer(#","bed_outline":[]"#).bedCenter == nil)
    }

    @Test("The test engine lists a bed, a height, pictures, another name, and the materials")
    func testEngine() async throws {
        let library = try await NativeEngine(entryPoint: { OpaquePointer(sk_test_engine($0)) }, resources: .main).bundledProfiles
        let cube = try library.printer(named: "Cube Printer 0.4 nozzle")
        #expect(cube.bedOutline == [[0, 0], [220, 0], [220, 220], [0, 220]])
        #expect(cube.printableHeight == 250)
        #expect(cube.thumbnails == [.init(width: 96, height: 96), .init(width: 300, height: 300)])
        #expect(cube.otherModelNames == ["Cube Printer+"])
        #expect(library.matchingPrinter(vendor: "SKTest", model: "Cube Printer+") == cube)
        let big = try library.printer(named: "Big Cube Printer 0.6 nozzle")
        #expect(big.bedCenter == [150, 150])
        #expect(big.thumbnails == nil && big.otherModelNames.isEmpty)
        #expect(library.filaments.map(\.material) == ["PLA", "PETG"])
    }

    // MARK: Materials

    static func filament(_ name: String, _ material: String?) -> FilamentProfile {
        FilamentProfile(id: "V/\(name)", name: name, vendor: "V", material: material, compatiblePrinterIDs: nil, source: source)
    }

    /// The filament a printer gets for `material` when only `filaments` fit it.
    static func pick(_ material: String, from filaments: [FilamentProfile], default named: String? = nil) -> String? {
        let printer = PrinterProfile(id: "V/P", name: "P", vendor: "V", model: "P", nozzleDiameter: 0.4,
                                     defaultFilamentID: named.map { "V/\($0)" }, source: source)
        return ProfileLibrary(source: source, printers: [printer], processes: [], filaments: filaments)
            .defaultFilament(for: printer, material: material)?.name
    }

    @Test("The material in the catalog decides, whatever the name says")
    func listedMaterial() {
        #expect(Self.pick("TPU", from: [Self.filament("Generic FLEX", "TPU")]) == "Generic FLEX", "the name doesn't say it")
        #expect(Self.pick("PLA", from: [Self.filament("Generic PLA Support", "PVA")]) == nil, "the name says another")
        #expect(Self.pick("PLA", from: [Self.filament("Acme Plain", "pla")]) == "Acme Plain")
        #expect(Self.pick("PLA", from: [Self.filament("Acme Bendy", "PLA Flex")]) == nil, "a material of its own")
        #expect(Self.pick("PLA Flex", from: [Self.filament("Acme PLA", "PLA"), Self.filament("Acme Bendy", "PLA Flex")]) == "Acme Bendy")
        #expect(Self.pick("PLA", from: [Self.filament("Generic PLA Support", "PVA"), Self.filament("Acme Plain", "PLA")],
                          default: "Generic PLA Support") == "Acme Plain", "nor as the printer's own default")
    }

    @Test("A name decides only for a filament whose material isn't listed")
    func unlistedMaterial() {
        #expect(Self.pick("PLA", from: [Self.filament("Generic PLA", nil)]) == "Generic PLA")
        #expect(Self.pick("PLA", from: [Self.filament("Generic FLEX", nil)]) == nil)
    }

    @Test("A filler in the name rules a filament out, though its material is listed as the plain one", arguments: [
        ("PLA", "Acme PLA-CF"), ("ASA", "Acme ASA GF"), ("PA", "Acme PAHT-CF"), ("PP", "Acme PPCF"), ("PC", "Acme PC Blend LCF"),
        ("PA", "Acme PA6GF30"), ("PETG", "Acme PETG Carbon Fiber"),
    ])
    func fillerInTheName(material: String, name: String) {
        #expect(Self.pick(material, from: [Self.filament(name, material)]) == nil)
        #expect(Self.pick(material, from: [Self.filament(name, material)], default: name) == nil)
        let filler = name.uppercased().contains("GF") ? "GF" : "CF"
        #expect(Self.pick("\(material)-\(filler)", from: [Self.filament(name, material)]) == name)
    }

    @Test("A grade in the name counts when the filament is listed as the plain material", arguments: [
        ("PLA Silk", "Generic PLA Silk", "PLA"), ("PLA Matte", "Generic PLA Matte @System", "PLA"), ("PETG HF", "Generic PETG HF", "PETG"),
        ("TPU 95A", "Generic TPU 95A", "TPU"), ("PLA Silk-CF", "Generic PLA-CF Silk", "PLA"),
    ])
    func gradeInTheName(asked: String, name: String, listed: String) {
        let plain = Self.filament("Generic \(listed)", listed), graded = Self.filament(name, listed)
        // One that's listed as the grade itself fits too, but a generic one comes first.
        let own = Self.filament("Acme \(asked)", asked)
        #expect(Self.pick(asked, from: [own, plain, graded]) == name)
        #expect(Self.pick(asked, from: [own, plain]) == own.name)
        #expect(Self.pick(asked, from: [plain]) == nil, "nothing says it's that grade")
        #expect(Self.pick(listed, from: [graded, plain]) == plain.name)
    }

    @Test("A grade in the name brings in no other material, no filler, and no printer's name")
    func gradeOfAnother() {
        #expect(Self.pick("PLA Silk", from: [Self.filament("Acme PLA Silk", "PVA")]) == nil, "another material")
        #expect(Self.pick("PLA Silk", from: [Self.filament("Acme PLA-CF Silk", "PLA")]) == nil, "filled")
        #expect(Self.pick("PLA Pro", from: [Self.filament("Generic PLA @Cube Pro V2", "PLA")]) == nil, "the printer is the Pro")
        #expect(Self.pick("PLA Pro", from: [Self.filament("Generic PLA @Cube Pro V2", nil)]) == nil, "the printer is the Pro")
    }

    @Test("Between slicers, the filament of the same material is the nearest, by the catalog before the name")
    func nearestFilament() throws {
        func nearest(to filament: FilamentProfile, in filaments: FilamentProfile...) throws -> String {
            let printer = PrinterProfile(id: "V/P", name: "P", vendor: "V", model: "P", nozzleDiameter: 0.4, source: Self.source)
            return try ProfileLibrary(source: Self.source, printers: [printer], processes: [], filaments: filaments)
                .nearestFilament(to: filament, for: printer).name
        }
        let flex = Self.filament("Generic FLEX", "TPU"), pla = Self.filament("Generic PLA", "PLA")
        #expect(try nearest(to: flex, in: pla, Self.filament("Acme TPU 95A", "TPU")) == "Acme TPU 95A")
        #expect(try nearest(to: Self.filament("Acme TPU 95A", nil), in: pla, flex) == "Generic FLEX")
        // A filled filament goes to a filled one, and only without any to the plain one of its kind.
        let filled = Self.filament("Acme PLA-CF", "PLA")
        #expect(try nearest(to: filled, in: pla, Self.filament("Bolt PLA Carbon", nil)) == "Bolt PLA Carbon")
        #expect(try nearest(to: pla, in: filled, Self.filament("Bolt Plain", "PLA")) == "Bolt Plain")
        #expect(try nearest(to: filled, in: Self.filament("Generic PETG", "PETG"), Self.filament("Bolt Plain", "PLA")) == "Bolt Plain")
        let glass = Self.filament("Generic PLA-GF", "PLA-GF")
        #expect(try nearest(to: filled, in: glass, Self.filament("Bolt Plain", "PLA")) == "Bolt Plain", "another filler isn't the same without")
        #expect(try nearest(to: filled, in: Self.filament("Generic PETG", "PETG"), glass) == "Generic PLA-GF", "still the same material")
        // A printer called Carbon doesn't make its filaments carbon-filled.
        let carbon = "@Elegoo Centauri Carbon"
        #expect(try nearest(to: Self.filament("Acme PLA", "PLA"), in: Self.filament("Generic PLA-CF \(carbon)", "PLA-CF"),
                            Self.filament("Bolt PLA \(carbon)", "PLA")) == "Bolt PLA \(carbon)")
        #expect(try nearest(to: Self.filament("Acme PA6-CF", nil), in: pla, Self.filament("Bolt Nylon", "PA-CF")) == "Bolt Nylon")
    }

    // MARK: Other names

    static func printer(_ name: String, _ model: String?, _ others: [String] = [], nozzle: Double = 0.4) -> PrinterProfile {
        PrinterProfile(id: "Acme/\(name)", name: name, vendor: "Acme", model: model, nozzleDiameter: nozzle, otherModelNames: others,
                       source: source)
    }

    static func library(_ printers: PrinterProfile...) -> ProfileLibrary {
        ProfileLibrary(source: source, printers: printers, processes: [], filaments: [])
    }

    @Test("A printer is found by any of its model's names")
    func otherNames() {
        let library = Self.library(Self.printer("Cube 0.4", "Cube One", ["Cube One+", "Acme Cube Uno"]), Self.printer("Cone 0.4", "Cone"),
                                   Self.printer("Ring 0.4", nil, ["Ring"]))
        for name in ["Cube One", "cube one+", "Cube Uno", "Acme Cube One Plus"] {
            #expect(library.matchingPrinter(vendor: "Acme", model: name, nozzleDiameter: 0.4)?.name == "Cube 0.4", "\(name)")
            #expect(library.printers(vendor: nil, model: name).map(\.name) == ["Cube 0.4"], "\(name)")
        }
        #expect(library.printers(vendor: "Acme", model: "Cube").isEmpty)
        #expect(library.matchingPrinter(vendor: "Acme", model: "Ring")?.name == "Ring 0.4")
    }

    @Test("Another slicer's printer is found by any name either of them has")
    func otherNamesBetweenSlicers() {
        func other(_ model: String?, _ others: [String]) -> PrinterProfile {
            var printer = Self.printer("Another slicer's name", model, others)
            printer.source.engineID = "other"
            return printer
        }
        let one = Self.printer("Cube 0.4", "Cube One"), plus = Self.printer("Cube+ 0.4", "Cube One+")
        #expect(Self.library(plus).matchingPrinter(for: other("Cube One", ["Cube One+"])) == plus)
        #expect(Self.library(plus).matchingPrinter(for: other(nil, ["Cube One+"])) == plus)
        #expect(Self.library(one, plus).matchingPrinter(for: other("Cube One+", [])) == plus)
        #expect(Self.library(one, plus).matchingPrinter(for: other("Cube One", ["Cube One+"])) == nil, "it stands for both: no guess")
    }
}

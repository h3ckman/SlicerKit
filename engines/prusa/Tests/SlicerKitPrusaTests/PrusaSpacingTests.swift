// SPDX-License-Identifier: AGPL-3.0-only
import GCodeKit
import SlicerKit
import SlicerKitPrusa
import Testing

/// The room between the parts that the engine places itself, measured in the G-code.
@Suite("Room between parts")
struct PrusaSpacingTests {
    /// Where a layer has something printed, seen from the front, or from the side with `along` the bed's
    /// depth: from one edge to the other of each piece, with nothing between two of them. The lines that
    /// start the print don't count. A skirt does, since PrusaSlicer calls it and a brim the same.
    private func pieces(_ sliced: Prusa.Sliced, layer: Int = 0, along axis: KeyPath<SIMD3<Float>, Float> = \.x) -> [ClosedRange<Float>] {
        // Printed one at a time, each part has a layer of its own at that height.
        let layers = sliced.document.layers, height = layers[layer].z
        let lines = layers.filter { abs($0.z - height) < 0.01 }.flatMap(\.moves).filter { $0.kind == .extrusion && $0.feature != .custom }
            .map { min($0.start[keyPath: axis], $0.end[keyPath: axis]) - $0.width / 2 ... max($0.start[keyPath: axis], $0.end[keyPath: axis]) + $0.width / 2 }
            .sorted { $0.lowerBound < $1.lowerBound }
        return lines.reduce(into: []) { pieces, line in
            if let last = pieces.last, line.lowerBound <= last.upperBound {
                pieces[pieces.count - 1] = last.lowerBound ... max(last.upperBound, line.upperBound)
            } else {
                pieces.append(line)
            }
        }
    }

    /// The empty millimeters between those pieces.
    private func gaps(_ sliced: Prusa.Sliced, layer: Int = 0, along axis: KeyPath<SIMD3<Float>, Float> = \.x) -> [Float] {
        let pieces = pieces(sliced, layer: layer, along: axis)
        return zip(pieces, pieces.dropFirst()).map { $1.lowerBound - $0.upperBound }
    }

    /// Two parts that are 40 mm wide at the bottom and 4 mm at the top, 30 mm higher.
    private func pyramids(from bottom: Float = 0) -> Plate.Model {
        var mesh = Prusa.box([-1, -1, bottom], [1, 1, bottom + 30])
        mesh.vertices = mesh.vertices.map { $0 * ($0.z == bottom ? [20, 20, 1] : [2, 2, 1]) }
        return Plate.Model(mesh: mesh, name: "pyramid", copies: 2)
    }

    /// Whether these are the gaps, to a tenth of a millimeter.
    private func expect(_ gaps: [Float], _ expected: [Float], _ location: SourceLocation = #_sourceLocation) {
        #expect(gaps.count == expected.count && zip(gaps, expected).allSatisfy { abs($0 - $1) < 0.1 }, "\(gaps), not \(expected)",
                sourceLocation: location)
    }

    /// This printer's configuration with these settings, and no skirt around the plate.
    private func configuration(_ printer: PrinterProfile, _ overrides: [SettingKey: String] = [:]) async throws -> SlicingSession.Configuration {
        var configuration = try await Prusa.configuration(printer)
        configuration.overrides = overrides.merging(["skirts": "0"]) { own, _ in own }
        return configuration
    }

    @Test("Supports of neighbors don't meet", arguments: [
        ("grid", "0"), ("grid", "45"), ("snug", "0"), ("organic", "0"),
    ])
    func supports(style: String, angle: String) async throws {
        var table = Prusa.table()
        table.copies = 2
        let sliced = try await Prusa.slice([table, Prusa.cube(20)], configuration(Prusa.ender(), [
            "support_material": "everywhere", "support_material_style": style, "support_material_angle": angle,
        ]))
        #expect(sliced.file.warnings.filter { $0.code == "path_conflict" }.map(\.message) == [])
        #expect(gaps(sliced).count == 2, "\(pieces(sliced))")
    }

    @Test("Wide brims of neighbors don't meet")
    func brims() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, copies: 2)], configuration(Prusa.coreOne(), [
            "brim_type": "outer_only", "brim_width": "8",
        ]))
        #expect(gaps(sliced).count == 1, "\(pieces(sliced))")
    }

    @Test("Rafts of neighbors don't meet", arguments: ["1", "3"])
    func rafts(layers: String) async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, copies: 2)], configuration(Prusa.coreOne(), ["raft_layers": layers]))
        #expect(gaps(sliced).count == 1, "\(pieces(sliced))")
    }

    @Test("Rafts and brims of parts with corners that face each other don't meet", arguments: [
        ["raft_layers": "3", "support_material_style": "snug"], ["brim_type": "outer_only", "brim_width": "8"],
    ] as [[SettingKey: String]])
    func corners(settings: [SettingKey: String]) async throws {
        // A box turned by 45 degrees: PrusaSlicer widens a raft with its corners kept, so they reach further.
        var mesh = Prusa.box([-10, -10, 0], [10, 10, 10])
        let half = Float(0.5).squareRoot()
        mesh.vertices = mesh.vertices.map { [($0.x - $0.y) * half, ($0.x + $0.y) * half, $0.z] }
        let sliced = try await Prusa.slice([Plate.Model(mesh: mesh, name: "turned", copies: 2)], configuration(Prusa.coreOne(), settings))
        #expect(gaps(sliced).count == 1, "\(pieces(sliced))")
    }

    @Test("The base of a part counts for a brim, also when the model lies below the bed", arguments: [Float(0), -45])
    func wideBasesWithBrims(bottom: Float) async throws {
        let sliced = try await Prusa.slice([pyramids(from: bottom)], configuration(Prusa.coreOne(), ["brim_type": "outer_only", "brim_width": "8"]))
        // The layer over the brims. Where bases are too close for two brims, PrusaSlicer leaves them out.
        let gap = try #require(gaps(sliced, layer: 1).first)
        #expect(gap >= 17, "\(gap) mm for two brims of 8")
    }

    @Test("The base of a part counts for a raft, also when the model lies below the bed", arguments: [Float(0), -45])
    func wideBasesOnRafts(bottom: Float) async throws {
        let sliced = try await Prusa.slice([pyramids(from: bottom)], configuration(Prusa.coreOne(), ["raft_layers": "3"]))
        #expect(gaps(sliced).count == 1, "\(pieces(sliced))")
    }

    @Test("The base of parts printed one at a time counts for the print head too")
    func wideBasesOneAtATime() async throws {
        let configuration = try await configuration(Prusa.coreOne(), ["complete_objects": "1", "brim_type": "outer_only", "brim_width": "8"])
        let clearance = try #require(try await Prusa.resolved(configuration)["extruder_clearance_radius"].flatMap(Float.init))
        let gap = try #require(gaps(try await Prusa.slice([pyramids()], configuration), layer: 1).first)
        #expect(gap >= clearance - 0.1, "\(gap) mm for a head that needs \(clearance)")
    }

    @Test("Parts printed one at a time leave room for the print head")
    func oneAtATime() async throws {
        let configuration = try await configuration(Prusa.coreOne(), ["complete_objects": "1"])
        let clearance = try #require(try await Prusa.resolved(configuration)["extruder_clearance_radius"].flatMap(Float.init))
        #expect(clearance > 6)
        let sliced = try await Prusa.slice([Prusa.cube(20, copies: 2)], configuration)
        let gap = try #require(gaps(sliced).first)
        #expect(gap >= clearance - 0.1, "\(gap) mm for a head that needs \(clearance)")
        #expect(sliced.file.warnings.contains { $0.code == "print_head_clearance" })
    }

    @Test("Parts that nothing widens are 6 mm apart")
    func plain() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, copies: 2)], configuration(Prusa.ender()))
        expect(gaps(sliced, layer: 20), [6])
    }

    @Test("A plate that has no more room is placed 6 mm apart")
    func fullPlate() async throws {
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [105, 105, 2]), name: "plate", copies: 4)
        let sliced = try await Prusa.slice([plate], configuration(Prusa.ender(), ["brim_type": "outer_only", "brim_width": "4"]))
        expect(gaps(sliced, layer: 5), [6])
    }

    @Test("Wider gaps don't push a brim off the bed")
    func brimsStayOnTheBed() async throws {
        // One behind the other. 6 mm apart, the brims end 4.5 mm from the edge. With room between them
        // they'd end 1 mm past it, though the parts themselves would still fit.
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [150, 97, 2]), name: "plate", copies: 2)
        let sliced = try await Prusa.slice([plate], configuration(Prusa.ender(), ["brim_type": "outer_only", "brim_width": "8"]))
        expect(gaps(sliced, layer: 5, along: \.y), [6])
        #expect(!sliced.file.warnings.contains { $0.code == "toolpath_outside" })
    }

    @Test("Wider gaps don't push the skirt off the bed", arguments: [
        // One line, eight, and one or two: 21 mm of filament is just about what one takes.
        (Float(98), [:]), (95, ["min_skirt_length": "150"]), (96.61, ["min_skirt_length": "21"]),
    ] as [(Float, [SettingKey: String])])
    func skirtStaysOnTheBed(size: Float, settings: [SettingKey: String]) async throws {
        var configuration = try await Prusa.configuration(Prusa.ender())
        configuration.overrides = settings.merging(["brim_type": "outer_only", "brim_width": "6"]) { own, _ in own }
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [size, size, 2]), name: "plate", copies: 2)
        let sliced = try await Prusa.slice([plate], configuration)
        // The brim, which counts as a skirt too, is only in the first layer.
        #expect(sliced.document.layers[1].moves.contains { $0.feature == .skirt })
        expect(gaps(sliced, layer: 5), [6])
        #expect(!sliced.file.warnings.contains { $0.code == "toolpath_outside" })
        let report = GCodeGuard(configuration: GCodeGuard.Configuration(metadata: sliced.document.metadata)).check(string: sliced.text)
        #expect(report.failures == [])
    }

    @Test("Wider gaps don't push parts into one with a position", arguments: [
        (3, Float(50), [Float(6), 6, 4]), (5, 90, [6, 6, 6, 6, 18]),
    ])
    func besideAPosition(copies: Int, x: Float, expected: [Float]) async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, name: "there", x: x), Prusa.cube(20, copies: copies)],
                                           configuration(Prusa.coreOne(), ["brim_type": "outer_only", "brim_width": "8"]))
        expect(gaps(sliced, layer: 20), expected)
    }

    @Test("A part with a position that's far enough away leaves the others their room")
    func awayFromAPosition() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, name: "there", x: 60, y: 80), Prusa.cube(20, copies: 2)],
                                           configuration(Prusa.coreOne(), ["brim_type": "outer_only", "brim_width": "8"]))
        // Two brims of 8 mm, 0.1 mm from their parts, and 1 mm between them.
        expect(gaps(sliced, layer: 20), [17.2, 21.4])
    }

    @Test("Wider gaps don't push a part into a notch of the bed")
    func notch() async throws {
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [20, 80, 5]), name: "plate", copies: 2)
        let sliced = try await Prusa.slice([plate], configuration(Prusa.ender(), [
            "bed_shape": "0x0,66x0,66x100,76x100,76x0,200x0,200x200,0x200", "brim_type": "outer_only", "brim_width": "8",
        ]))
        expect(gaps(sliced, layer: 10), [6])
    }

    @Test("Parts that fill the bed 6 mm apart stay in one row when there's no more room")
    func fullRow() async throws {
        // Six times 45 mm and five gaps are the bed's 300 mm. A second row would be off it.
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [45, 180, 2]), name: "plate", copies: 6)
        let sliced = try await Prusa.slice([plate], configuration(Prusa.ender(), [
            "bed_shape": "0x0,300x0,300x300,0x300", "support_material": "everywhere", "support_material_style": "snug",
            "support_material_first_layer_expansion": "7.2",
        ]))
        expect(gaps(sliced, layer: 5), [6, 6, 6, 6, 6])
    }

    @Test("A print head wider than the bed doesn't move parts apart")
    func hugePrintHead() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, name: "there", x: 50), Prusa.cube(20, copies: 2)],
                                           configuration(Prusa.ender(), ["complete_objects": "1", "extruder_clearance_radius": "3000"]))
        expect(gaps(sliced, layer: 20), [6, 17])
    }

    @Test("Supports or a raft wider than half the bed don't move parts apart", arguments: [
        ["support_material": "everywhere", "support_material_first_layer_expansion": "3000"],
        ["support_material": "everywhere", "support_material_first_layer_expansion": "120"],
        ["raft_layers": "3", "raft_expansion": "120"],
    ] as [[SettingKey: String]])
    func hugeExpansion(settings: [SettingKey: String]) async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, copies: 2)], configuration(Prusa.ender(), settings))
        expect(gaps(sliced, layer: 20), [6])
    }

    @Test("A part far bigger than the bed is refused, also with supports", arguments: [Float(5000), 5_000_000])
    func hugePart(size: Float) async throws {
        // PrusaSlicer's own coordinates end about 2 m from the corner.
        let huge = Plate.Model(mesh: Prusa.box([0, 0, 0], [size, size, 2]), name: "huge")
        let configuration = try await configuration(Prusa.ender(), ["support_material": "everywhere"])
        do {
            _ = try await Prusa.slice([huge], configuration)
            Issue.record("\(size) mm on a 225 mm bed")
        } catch SlicingSession.Error.outsideBuildVolume(let name) {
            #expect(name == "huge")
        }
    }

    @Test("Parts with a position stay there")
    func positions() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20, name: "left", x: -12), Prusa.cube(20, name: "right", x: 12)],
                                           configuration(Prusa.ender(), ["brim_type": "outer_only", "brim_width": "8"]))
        expect(gaps(sliced, layer: 20), [4])
    }
}

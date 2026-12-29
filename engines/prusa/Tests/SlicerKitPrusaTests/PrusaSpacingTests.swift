// SPDX-License-Identifier: AGPL-3.0-only
import GCodeKit
import SlicerKit
import SlicerKitPrusa
import Testing

/// The room between the parts that the engine places itself, measured in the G-code.
@Suite("Room between parts")
struct PrusaSpacingTests {
    /// Where a layer has something printed, seen from the front: from the left edge to the right one
    /// of each piece, with nothing between two of them. The lines that start the print don't count.
    private func pieces(_ sliced: Prusa.Sliced, layer: Int = 0) -> [ClosedRange<Float>] {
        // Printed one at a time, each part has a layer of its own at that height.
        let layers = sliced.document.layers, height = layers[layer].z
        let lines = layers.filter { abs($0.z - height) < 0.01 }.flatMap(\.moves).filter { $0.kind == .extrusion && $0.feature != .custom }
            .map { min($0.start.x, $0.end.x) - $0.width / 2 ... max($0.start.x, $0.end.x) + $0.width / 2 }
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
    private func gaps(_ sliced: Prusa.Sliced, layer: Int = 0) -> [Float] {
        let pieces = pieces(sliced, layer: layer)
        return zip(pieces, pieces.dropFirst()).map { $1.lowerBound - $0.upperBound }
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
        let gaps = gaps(sliced, layer: 20)
        #expect(gaps.count == 1 && abs(gaps[0] - 6) < 0.1, "\(gaps)")
    }

    @Test("A plate that has no more room is placed 6 mm apart")
    func fullPlate() async throws {
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [105, 105, 2]), name: "plate", copies: 4)
        let sliced = try await Prusa.slice([plate], configuration(Prusa.ender(), ["brim_type": "outer_only", "brim_width": "4"]))
        let gaps = gaps(sliced, layer: 5)
        #expect(gaps.count == 1 && abs(gaps[0] - 6) < 0.1, "\(gaps)")
    }

    @Test("Wider gaps don't push a brim off the bed")
    func brimsStayOnTheBed() async throws {
        // 6 mm apart, the brims meet and end 4.5 mm from the edge. With room between them they'd end past it.
        let plate = Plate.Model(mesh: Prusa.box([0, 0, 0], [97, 150, 2]), name: "plate", copies: 2)
        let sliced = try await Prusa.slice([plate], configuration(Prusa.ender(), ["brim_type": "outer_only", "brim_width": "8"]))
        let gaps = gaps(sliced, layer: 5)
        #expect(gaps.count == 1 && abs(gaps[0] - 6) < 0.1, "\(gaps)")
        #expect(!sliced.file.warnings.contains { $0.code == "toolpath_outside" })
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
        let gaps = gaps(sliced, layer: 20)
        #expect(gaps.count == 1 && abs(gaps[0] - 4) < 0.1, "\(gaps)")
    }
}

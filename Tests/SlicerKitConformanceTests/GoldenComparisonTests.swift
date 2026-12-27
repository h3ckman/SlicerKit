// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKitConformance
import Testing

@Suite("Golden comparison")
struct GoldenComparisonTests {
    /// Two layers of a 10 mm square, outer wall then sparse infill, with a config block.
    static func gcode(offset: Double = 0, infill: Double = 0.5, wallLoops: String = "2") -> String {
        let x0 = 100 + offset, x1 = 110 + offset
        return """
        ; estimated printing time (normal mode) = 1m 40s
        G90
        M83
        ;LAYER_CHANGE
        ;Z:0.2
        G1 Z0.2 F600
        G0 X\(x0) Y100
        ;TYPE:Outer wall
        G1 X\(x1) Y100 E0.5
        G1 X\(x1) Y110 E0.5
        ;TYPE:Sparse infill
        G1 X\(x0) Y110 E\(infill)
        ;LAYER_CHANGE
        ;Z:0.4
        G1 Z0.4 F600
        ;TYPE:Outer wall
        G1 X\(x0) Y100 E0.5
        ; CONFIG_BLOCK_START
        ; layer_height = 0.2
        ; wall_loops = \(wallLoops)
        ; thumbnails = 96x96/PNG
        ; CONFIG_BLOCK_END
        """
    }

    @Test("Statistics measure layers, height, footprint, filament by feature, and settings")
    func statistics() {
        let stats = GCodeStatistics(gcode: Self.gcode())
        #expect(stats.layerCount == 2)
        #expect(abs(stats.height - 0.4) < 1e-6)
        #expect(abs(stats.footprint.x - 10) < 1e-6)
        #expect(abs(stats.footprint.y - 10) < 1e-6)
        #expect(abs(stats.extrusion - 2.0) < 1e-6)
        #expect(stats.extrudingMoves == 4)
        #expect(abs((stats.extrusionByFeature["outerWall"] ?? 0) - 1.5) < 1e-6)
        #expect(abs((stats.extrusionByFeature["sparseInfill"] ?? 0) - 0.5) < 1e-6)
        #expect(stats.estimatedSeconds == 100)
        #expect(stats.settings == ["layer_height": "0.2", "wall_loops": "2", "thumbnails": "96x96/PNG"])
    }

    @Test("The same G-code placed elsewhere on the bed matches")
    func placement() {
        let comparison = GoldenComparison(engine: GCodeStatistics(gcode: Self.gcode(offset: 37)),
                                          reference: GCodeStatistics(gcode: Self.gcode()))
        #expect(comparison.matches, "\(comparison.differences)")
    }

    @Test("More infill and a different setting are differences")
    func differences() {
        let comparison = GoldenComparison(engine: GCodeStatistics(gcode: Self.gcode(infill: 0.9, wallLoops: "3")),
                                          reference: GCodeStatistics(gcode: Self.gcode()))
        let measures = Set(comparison.differences.map(\.measure))
        #expect(measures == ["extrusion", "extrusion.sparseInfill", "setting.wall_loops"])
        #expect(comparison.differences.first { $0.measure == "setting.wall_loops" }?.engine == "3")
    }

    @Test("Settings only one side writes are listed, not differences; footprint can be left out")
    func oneSidedSettings() {
        let extra = Self.gcode().replacingOccurrences(of: "; CONFIG_BLOCK_END", with: "; host_type = octoprint\n; CONFIG_BLOCK_END")
        var tolerances = GoldenComparison.Tolerances()
        tolerances.footprint = nil
        let comparison = GoldenComparison(engine: GCodeStatistics(gcode: Self.gcode()),
                                          reference: GCodeStatistics(gcode: extra.replacingOccurrences(of: "X110", with: "X150")),
                                          tolerances: tolerances)
        #expect(comparison.settingsOnlyInReference == ["host_type"])
        #expect(comparison.settingsOnlyInEngine.isEmpty)
        #expect(!comparison.differences.contains { $0.measure.hasPrefix("footprint") || $0.measure == "setting.host_type" })
    }

    @Test("Ignored settings don't count")
    func ignoredSettings() {
        var tolerances = GoldenComparison.Tolerances()
        tolerances.ignoredSettings = ["wall_loops"]
        let comparison = GoldenComparison(engine: GCodeStatistics(gcode: Self.gcode(wallLoops: "3")),
                                          reference: GCodeStatistics(gcode: Self.gcode()), tolerances: tolerances)
        #expect(comparison.matches, "\(comparison.differences)")
    }

    @Test("PrusaSlicer's settings are read too, and a different one is a difference")
    func prusaSettings() {
        /// PrusaSlicer writes its settings twice: as JSON, then a line each.
        func prusa(wallLoops: String) -> String {
            Self.gcode(wallLoops: wallLoops)
                .replacingOccurrences(of: "; CONFIG_BLOCK_START", with: """
                    ; prusaslicer_json_config = begin
                    ; {"format_version": 1, "note": "a = b"}
                    ; prusaslicer_json_config = end
                    ; prusaslicer_config = begin
                    """)
                .replacingOccurrences(of: "; CONFIG_BLOCK_END", with: "; prusaslicer_config = end")
        }
        let stats = GCodeStatistics(gcode: prusa(wallLoops: "2"))
        #expect(stats.settings == ["layer_height": "0.2", "wall_loops": "2", "thumbnails": "96x96/PNG"])
        let comparison = GoldenComparison(engine: GCodeStatistics(gcode: prusa(wallLoops: "3")), reference: stats)
        #expect(comparison.differences.map(\.measure) == ["setting.wall_loops"])
    }
}

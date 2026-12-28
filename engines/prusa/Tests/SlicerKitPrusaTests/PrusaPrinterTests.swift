// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitPrusa
import Testing

/// Whole files for the two printers Thingforge starts with, through the check that an app runs on
/// every file.
@Suite("Files for real printers, from PrusaSlicer")
struct PrusaPrinterTests {
    /// What the check says of a file, with the limits that the file and the printer's profile name.
    private func report(_ sliced: Prusa.Sliced) -> GCodeGuard.Report {
        let configuration = GCodeGuard.Configuration(metadata: sliced.document.metadata)
        #expect(configuration.bedShape != nil && configuration.maximumZ != nil, "the check knows the bed")
        return GCodeGuard(configuration: configuration).check(string: sliced.text)
    }

    @Test("A CORE One's file is Marlin 2, with the printer's own limits in it")
    func coreOne() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20)], Prusa.configuration(Prusa.coreOne()))
        #expect(sliced.document.metadata.dialect == .prusaSlicer)
        #expect(sliced.text.contains("; gcode_flavor = marlin2\n"))
        // The limits, as Marlin 2 takes them: a travel acceleration of its own (T).
        #expect(sliced.values("X", in: ["M201"]).first == 10000)
        #expect(sliced.values("Z", in: ["M201"]).first == 400)
        #expect(sliced.values("X", in: ["M203"]).first == 350)
        #expect(sliced.values("T", in: ["M204"]).first == 7000)
        // The printer checks which nozzle it has: 0.4 mm, high flow.
        #expect(sliced.values("P", in: ["M862.1"]).first == 0.4)
        #expect(sliced.values("F", in: ["M862.1"]).first == 1)
        #expect(sliced.text.contains("; printer_model = COREONE\n"))
        #expect(sliced.file.layerCount == 100)
        #expect(sliced.file.estimate.duration > .seconds(5 * 60) && sliced.file.estimate.duration < .seconds(60 * 60))
        #expect(sliced.file.estimate.filamentGrams > 2 && sliced.file.estimate.filamentGrams < 8)
        #expect(!sliced.text.contains("\0"), "plain text, though the profile asks for the binary kind")
    }

    @Test("A CORE One's file passes the check", arguments: ["Prusament PLA", "Prusament ASA"])
    func coreOnePasses(filament: String) async throws {
        let report = report(try await Prusa.slice([Prusa.cube(20)], Prusa.configuration(Prusa.coreOne(), filament: filament)))
        #expect(report.isPassing, "\(report.failures)")
    }

    @Test("An Ender-3 Pro's file is Marlin, and passes the check")
    func ender() async throws {
        let sliced = try await Prusa.slice([Prusa.cube(20)], Prusa.configuration(Prusa.ender()))
        #expect(sliced.text.contains("; gcode_flavor = marlin\n"))
        #expect(sliced.values("X", in: ["M201"]).first == 500)
        #expect(sliced.text.contains("; printer_model = ENDER3PRO\n"))
        #expect(sliced.file.layerCount == 125)
        let report = report(sliced)
        #expect(report.isPassing, "\(report.failures)")
    }

    @Test("Progress goes forward to 1, through every stage")
    func progress() async throws {
        let session = try SlicingSession(engine: Prusa.engine, plate: Plate(models: [Prusa.cube(20)]),
                                         configuration: try await Prusa.configuration(Prusa.ender()))
        try session.process(requests: [.gcode(to: try Prusa.folder().appendingPathComponent("cube.gcode"))])
        var fractions: [Double] = [], stages: [SlicingSession.Stage] = []
        for try await event in session.outputs {
            switch event {
            case .requestProgress(_, let fraction): fractions.append(fraction)
            case .requestProgressInfo(_, let info): if let stage = info.stage { stages.append(stage) }
            case .requestError(_, let error): throw error
            default: continue
            }
            if fractions.last == 1 { break }
        }
        #expect(fractions == fractions.sorted())
        #expect(fractions.last == 1)
        #expect(stages.first == .prepare && stages.last == .gcode)
        #expect(stages.contains(.perimeters) && stages.contains(.infill))
    }
}

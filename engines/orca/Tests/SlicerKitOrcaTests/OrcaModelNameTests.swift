// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
@testable import SlicerKitConformance
import Testing

/// OrcaSlicer writes a model's name into the G-code as it is, so a line break in it would start a
/// command that the printer runs.
extension OrcaSlicerEngineTests {
    private func lines(_ model: Plate.Model) async throws -> [Substring] {
        let url = try folder().appendingPathComponent("name.gcode")
        _ = try await SlicingSession.slice(Plate(models: [model]), with: engine, configuration: configuration(), to: url)
        // Every line break that a printer or a host might know, not only the newline.
        return try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
    }

    private func expectNoCommand(in lines: [Substring]) {
        #expect(lines.contains { $0.hasPrefix("; printing object ") }, "the G-code names its objects")
        // The object's label has the name too, in its own command: "M486 Apart_M104_S299_id_1_copy_0".
        let commands = lines.filter { $0.contains("S299") && !$0.hasPrefix(";") && !$0.hasPrefix("M486 A") }
        #expect(commands.isEmpty, "a command from the name")
    }

    @Test("A line break in a name starts no command", arguments: ["\n", "\r", "\r\n", "\u{85}", "\u{2028}"])
    func nameWithALineBreak(lineBreak: String) async throws {
        let name = "part\(lineBreak)M104 S299 ;"
        let lines = try await lines(Plate.Model(mesh: .cube(size: 20), name: name))
        expectNoCommand(in: lines)
        #expect(lines.contains { $0.hasPrefix("; printing object part M104 S299 ; id:") || $0.hasPrefix("; printing object part  M104 S299 ; id:") })
    }

    @Test("Nor does one in a model file's own name")
    func fileNameWithALineBreak() async throws {
        let folder = try folder()
        let file = folder.appendingPathComponent("part\nM104 S299 ;.stl")
        try FileManager.default.moveItem(at: writeCube(size: 20, in: folder), to: file)
        for model in [Plate.Model(url: file), Plate.Model(url: file, name: ""), Plate.Model(url: file, name: "\n")] {
            expectNoCommand(in: try await lines(model))
        }
    }

    @Test("Nor does one in the name of an object inside a 3MF file")
    func objectNameInA3MF() async throws {
        let file = try folder().appendingPathComponent("plate.3mf")
        try ThreeMF.archive(.cube(size: 20), name: "part&#10;M104 S299 ;").write(to: file)
        expectNoCommand(in: try await lines(Plate.Model(url: file)))
    }
}

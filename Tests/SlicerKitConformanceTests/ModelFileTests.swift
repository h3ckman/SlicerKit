// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKit
@testable import SlicerKitConformance
import Testing

@Suite("Model files the kit writes")
struct ModelFileTests {
    @Test("CRC-32 matches the standard check value")
    func crc() {
        #expect(ZIP.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test("An OBJ file has every vertex and face of the mesh")
    func obj() {
        let text = String(decoding: OBJ.text(.cube(size: 20), name: "cube"), as: UTF8.self)
        let lines = text.split(separator: "\n")
        #expect(lines.filter { $0.hasPrefix("v ") }.count == 8)
        #expect(lines.filter { $0.hasPrefix("f ") }.count == 12)
        #expect(!lines.contains { $0.hasPrefix("f ") && $0.split(separator: " ").contains("0") }, "OBJ indices start at 1")
    }

    @Test("A 3MF package is a ZIP with the model, its content types, and the relationship")
    func threeMF() throws {
        let archive = ThreeMF.archive(.cube(size: 20), name: "cube")
        let bytes = [UInt8](archive)
        // The end-of-central-directory record: three entries.
        let end = bytes.count - 22
        #expect(bytes[end..<end + 4].elementsEqual([0x50, 0x4b, 0x05, 0x06]))
        #expect(Int(bytes[end + 10]) | Int(bytes[end + 11]) << 8 == 3)
        let text = String(decoding: archive, as: UTF8.self)
        #expect(text.contains("3D/3dmodel.model") && text.contains("[Content_Types].xml") && text.contains("_rels/.rels"))
        #expect(text.components(separatedBy: "<triangle ").count - 1 == 12)

        #if os(macOS)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cube-\(UUID().uuidString).3mf")
        try archive.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-tq", url.path]
        unzip.standardOutput = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0, "unzip -t rejects the package")
        #endif
    }

    @Test("A PNG header gives the image's size; other data gives nil")
    func pngHeader() {
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13])
        png.append(contentsOf: Array("IHDR".utf8))
        png.append(contentsOf: [0, 0, 1, 44, 0, 0, 0, 240])
        #expect(PNGHeader(png) == PNGHeader(width: 300, height: 240))
        #expect(PNGHeader(Data("not a png at all, really".utf8)) == nil)
    }
}

// SPDX-License-Identifier: MPL-2.0
#if os(macOS) || os(Linux)
import Foundation
@testable import SlicerKit
import Testing

/// `scripts/release-version.sh`, which the Release workflow writes the version with and checks the
/// release commit with.
@Suite("The release version script")
struct ReleaseVersionScriptTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    static let source = root.appendingPathComponent("Sources/SlicerKit/SlicerKit.swift")

    func run(_ arguments: String...) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["bash", Self.root.appendingPathComponent("scripts/release-version.sh").path] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines))
    }

    /// A copy of the source file, so a test never writes to the checkout.
    func copy(_ contents: String? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SlicerKit-\(UUID().uuidString).swift")
        try (contents ?? String(contentsOf: Self.source, encoding: .utf8)).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("It reads the version slices record")
    func reads() throws {
        let result = try run("read", Self.source.path)
        #expect(result.status == 0)
        #expect(result.output == SlicerKitInfo.version)
    }

    @Test("It writes a version and changes nothing else")
    func writes() throws {
        let file = try copy()
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try String(contentsOf: file, encoding: .utf8)
        #expect(try run("write", "12.34.56", file.path).status == 0)
        #expect(try run("read", file.path).output == "12.34.56")
        let after = try String(contentsOf: file, encoding: .utf8)
        #expect(after == before.replacingOccurrences(of: "\"\(SlicerKitInfo.version)\"", with: "\"12.34.56\""))
    }

    @Test("It refuses what isn't MAJOR.MINOR.PATCH", arguments: ["0.6", "v0.6.0", "0.6.0-dev", ""])
    func refusesVersion(version: String) throws {
        let file = try copy()
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try run("write", version, file.path).status != 0)
        #expect(try run("read", file.path).output == SlicerKitInfo.version)
    }

    @Test("It fails when the source has no version line, or two")
    func refusesSource() throws {
        let line = "    package static let version = \"0.1.0\"\n"
        for contents in ["enum SlicerKitInfo {}\n", line + line] {
            let file = try copy(contents)
            defer { try? FileManager.default.removeItem(at: file) }
            #expect(try run("read", file.path).status != 0)
            #expect(try run("write", "0.6.0", file.path).status != 0)
        }
    }
}
#endif

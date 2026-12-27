// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitPrusa
import Testing

/// What the suites share: the engine, its list of printers read once, and small parts to slice.
enum Prusa {
    static let engine = PrusaSlicerEngine()
    private static let reading = Task { try await engine.bundledProfiles }

    /// The bundled profiles.
    static var library: ProfileLibrary {
        get async throws { try await reading.value }
    }

    /// The nozzle a CORE One is sold with, 0.4 mm high flow.
    static func coreOne() async throws -> PrinterProfile {
        try #require(try await library.printers(vendor: "Prusa", model: "CORE One").first)
    }

    static func ender() async throws -> PrinterProfile {
        try #require(try await library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.4))
    }

    /// The printer with the print setting and the filament it starts with, or this one of its filaments.
    static func configuration(_ printer: PrinterProfile, filament: String? = nil) async throws -> SlicingSession.Configuration {
        let library = try await library
        let process = try #require(library.defaultProcess(for: printer))
        let started = try filament.map { try library.filament(named: $0, for: printer) } ?? library.defaultFilament(for: printer)
        return SlicingSession.Configuration(printer: printer, process: process, filament: try #require(started))
    }

    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlicerKitPrusaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// PrusaSlicer's own settings for a slice with `configuration`.
    static func resolved(_ configuration: SlicingSession.Configuration) async throws -> [SettingKey: String] {
        let session = try SlicingSession(engine: engine, plate: Plate(models: [cube(10)]), configuration: configuration)
        try session.process(requests: [.resolvedSettings])
        for try await output in session.outputs {
            if case .requestComplete(_, .resolvedSettings(let settings)) = output { return settings.values }
            if case .requestError(_, let error) = output { throw error }
        }
        throw CancellationError()
    }

    /// A sliced plate: the engine's result, the file's text, and GCodeKit's reading of it.
    struct Sliced {
        let file: GCodeFile
        let text: String
        let document: GCodeDocument

        /// Millimeters of filament that print this feature.
        func filament(_ feature: GCodeDocument.Feature) -> Double {
            document.moves.lazy.filter { $0.feature == feature && $0.extrusion > 0 }.reduce(0) { $0 + Double($1.extrusion) }
        }

        /// The values after `letter` in the lines that start with one of these commands.
        func values(_ letter: Character, in commands: Set<String>) -> [Double] {
            text.split(separator: "\n").compactMap { line in
                let words = line.prefix { $0 != ";" }.split(separator: " ")
                guard let command = words.first, commands.contains(String(command)) else { return nil }
                return words.dropFirst().first { $0.first == letter }.flatMap { Double($0.dropFirst()) }
            }
        }
    }

    static func slice(_ models: [Plate.Model], _ configuration: SlicingSession.Configuration) async throws -> Sliced {
        let url = try folder().appendingPathComponent("plate.gcode")
        let file = try await SlicingSession.slice(Plate(models: models), with: engine, configuration: configuration, to: url)
        return Sliced(file: file, text: try String(contentsOf: url, encoding: .utf8), document: try await GCodeDocument(contentsOf: url))
    }

    // MARK: Parts

    /// A cube of this size, from the middle of the bed by `x` and `y`.
    static func cube(_ size: Float, name: String = "cube", x: Float? = nil, y: Float = 0, copies: Int = 1) -> Plate.Model {
        let transform = x.map { Plate.Transform(translation: [$0 - size / 2, y - size / 2, 0]) } ?? .identity
        return Plate.Model(mesh: .cube(size: size), name: name, copies: copies, transform: transform)
    }

    /// A box from `low` to `high`.
    static func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> Plate.Mesh {
        var mesh = Plate.Mesh.cube(size: 1)
        mesh.vertices = mesh.vertices.map { low + $0 * (high - low) }
        return mesh
    }

    /// A post with a plate on top that hangs over by 10 mm all around.
    static func table() -> Plate.Model {
        let post = box([10, 10, 0], [20, 20, 12]), top = box([0, 0, 12], [30, 30, 15])
        let shift = UInt32(post.vertices.count)
        return Plate.Model(mesh: Plate.Mesh(vertices: post.vertices + top.vertices, indices: post.indices + top.indices.map { $0 + shift }),
                           name: "table")
    }
}

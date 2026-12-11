// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKit
import Testing
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Loads an engine's library at run time and slices through SlicerKit's Swift API, the way an
/// engine package's adapter hands SlicerKit its entry point. It runs only when
/// `SK_ENGINE_LIBRARY` names a library, so an engine's own CI can show that SlicerKit drives it
/// while the core depends on no engine:
///
///     SK_ENGINE_LIBRARY=<path to the library>  SK_ENGINE_SYMBOL=<entry symbol>
///     SK_ENGINE_PROFILES=<profile folder>  SK_ENGINE_SELECTION="<printer>|<process>|<filament>"
///     SK_ENGINE_MODEL=<model file>  [SK_ENGINE_RESOURCES=<bundled data, default: the profiles>]
///     swift test --filter ExternalEngineTests
@Suite("An engine loaded at run time", .enabled(if: ProcessInfo.processInfo.environment["SK_ENGINE_LIBRARY"] != nil))
struct ExternalEngineTests {
    let environment = ProcessInfo.processInfo.environment

    func value(_ key: String) throws -> String {
        try #require(environment[key], "\(key) is not set")
    }

    func loadEngine() throws -> NativeEngine {
        let path = try value("SK_ENGINE_LIBRARY")
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown"
            throw ExternalEngineError(message: "dlopen \(path): \(reason)")
        }
        let symbol = try value("SK_ENGINE_SYMBOL")
        guard let address = dlsym(handle, symbol) else {
            throw ExternalEngineError(message: "\(path) has no symbol \(symbol)")
        }
        // The engine's bundled data: SK_ENGINE_RESOURCES, or its profile folder.
        let resources = environment["SK_ENGINE_RESOURCES"] ?? environment["SK_ENGINE_PROFILES"]
        return NativeEngine(entryPoint: unsafeBitCast(address, to: NativeEngine.EntryPoint.self),
                            resourcesDirectory: resources.map { URL(fileURLWithPath: $0) })
    }

    @Test("The engine negotiates the ABI and describes itself")
    func describes() throws {
        let engine = try loadEngine()
        #expect(engine.availability == .available)
        #expect(!engine.descriptor.id.isEmpty)
        #expect(!engine.descriptor.version.isEmpty)
        #expect(engine.descriptor.capabilities.contains(.stlInput))
    }

    @Test("Profiles load and a plate slices to G-code")
    func slices() async throws {
        let engine = try loadEngine()
        let library = try await engine.profiles(contentsOf: URL(fileURLWithPath: try value("SK_ENGINE_PROFILES")))
        let names = try value("SK_ENGINE_SELECTION").split(separator: "|").map(String.init)
        try #require(names.count == 3, "SK_ENGINE_SELECTION is printer|process|filament")
        let printer = try library.printer(named: names[0])
        let configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: names[1], for: printer),
            filament: try library.filament(named: names[2], for: printer))
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-engine-\(UUID().uuidString).gcode")
        defer { try? FileManager.default.removeItem(at: output) }
        let plate = Plate(modelsAt: [URL(fileURLWithPath: try value("SK_ENGINE_MODEL"))])
        let file = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: output)
        #expect(file.url == output)
        #expect(file.layerCount > 0)
        #expect(file.estimate.filamentMillimeters > 0)
        #expect(file.engine.id == engine.descriptor.id)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.contains(";LAYER_CHANGE"))
    }
}

struct ExternalEngineError: Error, CustomStringConvertible {
    var message: String
    var description: String { message }
}

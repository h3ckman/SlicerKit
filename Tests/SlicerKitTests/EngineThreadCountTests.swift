// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKit
import SlicerKitABI
import Testing

/// What SlicerKit tells an engine about threads when it asks for something other than a slice.
/// An engine may work its printer list out on several threads, and never on more than it's given.
@Suite("The threads an engine gets", .serialized)
struct EngineThreadCountTests {
    /// The options of each `create` call, newest last. A C function can't hold a list of its own.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var options: [String] = []

    /// The test engine, with a `create` that writes down its options. Never changed once made.
    nonisolated(unsafe) private static let table: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.create = { options, engine in
            EngineThreadCountTests.lock.withLock {
                EngineThreadCountTests.options.append(options.map { String(cString: $0) } ?? "")
            }
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.create(options, engine)
        }
        return OpaquePointer(table)
    }()

    private let engine = NativeEngine(entryPoint: { _ in EngineThreadCountTests.table }, resources: .main)

    /// The `max_threads` of the engine that `work` made.
    private func threads(during work: () async throws -> Void) async throws -> Int? {
        Self.lock.withLock { Self.options = [] }
        try await work()
        let made = Self.lock.withLock { Self.options }
        #expect(made.count == 1)
        let options = try JSONSerialization.jsonObject(with: Data((made.first ?? "").utf8)) as? [String: Any]
        return options?["max_threads"] as? Int
    }

    private let processors = ProcessInfo.processInfo.activeProcessorCount

    @Test("A printer list may use every processor")
    func list() async throws {
        #expect(try await threads { _ = try await engine.bundledProfiles } == processors)
    }

    @Test("So may a look at a printer's settings, which reads the list first")
    func settings() async throws {
        let library = try await engine.bundledProfiles
        let printer = try #require(library.printers.first)
        let configuration = SlicingSession.Configuration(printer: printer,
                                                         process: try #require(library.defaultProcess(for: printer)),
                                                         filament: try #require(library.defaultFilament(for: printer)))
        #expect(try await threads { _ = try await engine.commonSettings(for: configuration) } == processors)
    }
}

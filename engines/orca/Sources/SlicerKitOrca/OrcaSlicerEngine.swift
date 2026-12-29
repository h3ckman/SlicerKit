// SPDX-License-Identifier: AGPL-3.0-only
//
// SlicerKitOrca: OrcaSlicer as a SlicerKit engine. Part of SlicerKitOrca (AGPL-3.0-only):
// an app that links this product links OrcaSlicer's engine and takes on its license.
import Foundation
import SlicerKit
#if canImport(OrcaEngineCore)
import OrcaEngineCore
#endif

/// OrcaSlicer's slicing engine, running on the device.
///
/// ```swift
/// let engine = OrcaSlicerEngine()
/// guard case .available = engine.availability else { return }
/// let library = try await engine.bundledProfiles
/// let printer = try library.printer(named: "Creality Ender-3 Pro 0.4 nozzle")
/// let configuration = SlicingSession.Configuration(
///     printer: printer,
///     process: try library.process(named: "0.20mm Standard @Creality Ender3 Pro 0.4", for: printer),
///     filament: try library.filament(named: "Generic PLA @System", for: printer))
/// let file = try await SlicingSession.slice(Plate(modelsAt: [modelURL]), with: engine,
///                                           configuration: configuration, to: outputURL)
/// ```
///
/// The bundled profiles are the Creality printers with their processes and filaments, and
/// OrcaSlicer's generic filament library; they ship inside the engine's framework. Load any
/// other OrcaSlicer profile folder with `profiles(contentsOf:)`.
///
/// The engine binary exists for iOS and the iOS Simulator. Elsewhere (macOS until its
/// slice is built, Linux) the engine reports itself unavailable.
///
/// See <doc:SlicingWithOrcaSlicer> for its settings, memory needs, and features.
public struct OrcaSlicerEngine: SlicingEngine {
    private let native: NativeEngine

    /// Creates the engine, checking that its binary keeps SlicerKit's engine ABI.
    public init() {
        #if canImport(OrcaEngineCore)
        let entryPoint: NativeEngine.EntryPoint = { OpaquePointer(sk_orca_engine($0)) }
        // The profiles and data files live in the engine's framework.
        let resources = OrcaEngineBundle.bundle?
            .url(forResource: "OrcaResources", withExtension: nil)
        #else
        let entryPoint: NativeEngine.EntryPoint = { _ in nil }
        let resources: URL? = nil
        #endif
        // `Print::export_gcode` reports 80%, and `GCode::process_layers` the same for each layer. Supports
        // and the order of the toolpaths come before, from 70% on.
        native = NativeEngine(entryPoint: entryPoint, resourcesDirectory: resources, growsListFrom: 0.8)
    }

    /// The engine's identity: OrcaSlicer's release, the binary's revision, its license, and
    /// its capabilities.
    public var descriptor: EngineDescriptor { native.descriptor }
    /// Whether the engine runs here: available on iOS and the iOS Simulator.
    public var availability: EngineAvailability { native.availability }
    /// The engine as SlicerKit loads it through the engine ABI.
    public var nativeEngine: NativeEngine { native }
}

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
/// other OrcaSlicer profile folder with ``SlicerKit/SlicingEngine/profiles(contentsOf:)``.
///
/// The engine binary exists for iOS and the iOS Simulator. Elsewhere (macOS until its
/// slice is built, Linux) the engine reports itself unavailable.
public struct OrcaSlicerEngine: SlicingEngine {
    private let native: NativeEngine

    public init() {
        #if canImport(OrcaEngineCore)
        let entryPoint: NativeEngine.EntryPoint = { OpaquePointer(sk_orca_engine($0)) }
        // The profiles and data files live in the engine's framework.
        let resources = Bundle(identifier: "io.github.h3ckman.slicerkit.OrcaEngineCore")?
            .url(forResource: "OrcaResources", withExtension: nil)
        #else
        let entryPoint: NativeEngine.EntryPoint = { _ in nil }
        let resources: URL? = nil
        #endif
        native = NativeEngine(entryPoint: entryPoint, resourcesDirectory: resources)
    }

    public var descriptor: EngineDescriptor { native.descriptor }
    public var availability: EngineAvailability { native.availability }
    public var nativeEngine: NativeEngine { native }
}

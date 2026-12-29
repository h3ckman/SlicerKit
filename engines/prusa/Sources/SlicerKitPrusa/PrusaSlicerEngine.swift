// SPDX-License-Identifier: AGPL-3.0-only
//
// SlicerKitPrusa: PrusaSlicer as a SlicerKit engine. Part of SlicerKitPrusa (AGPL-3.0-only):
// an app that links this product links PrusaSlicer's engine and takes on its license.
import Foundation
import SlicerKit
#if canImport(PrusaEngineCore)
import PrusaEngineCore
#endif

/// PrusaSlicer's slicing engine, running on the device.
///
/// It carries a beta of PrusaSlicer 3.0, and its `descriptor.isPrerelease` says so.
///
/// The engine binary exists for iOS, the iOS Simulator and the Mac.
public struct PrusaSlicerEngine: SlicingEngine {
    private let native: NativeEngine

    /// Creates the engine, checking that its binary keeps SlicerKit's engine ABI.
    public init() {
        #if canImport(PrusaEngineCore)
        let entryPoint: NativeEngine.EntryPoint = { OpaquePointer(sk_prusa_engine($0)) }
        // The profiles live in the engine's framework.
        let resources = PrusaEngineBundle.bundle?
            .url(forResource: "PrusaResources", withExtension: nil)
        #else
        let entryPoint: NativeEngine.EntryPoint = { _ in nil }
        let resources: URL? = nil
        #endif
        // `Print::process_gcode` reports 90%, before the first move in every kind of slice, and the shim
        // repeats it until the G-code is written. Supports and the skirt come before, at 89% at most.
        // When its list of moves moves to a bigger place, that takes up to 0.55 of what the G-code has
        // taken so far, at the watch's readings on a Mac: 0.55 for 3D honeycomb, 0.52 for ironing and
        // 0.50 for solid layers, which are straight lines, and 0.45 for round walls and infill printed
        // as arcs.
        native = NativeEngine(entryPoint: entryPoint, resourcesDirectory: resources, growsListFrom: 0.9, takesAgain: 0.6)
    }

    /// The engine's identity: PrusaSlicer's release, the binary's revision, its license, and
    /// its capabilities.
    public var descriptor: EngineDescriptor { native.descriptor }
    /// Whether the engine runs here: available on iOS, the iOS Simulator and the Mac.
    public var availability: EngineAvailability { native.availability }
    /// The engine as SlicerKit loads it through the engine ABI.
    public var nativeEngine: NativeEngine { native }
}

// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A G-code file a session wrote, with what the engine reported about it.
///
/// TODO(M1): `thumbnails`, `profileHashes`, and `Transferable` conformance (in an
/// Apple-only extension, so the core stays portable).
public struct GCodeFile: Sendable, Hashable {
    public var url: URL
    public var estimate: PrintEstimate
    public var layerCount: Int
    public var warnings: [SlicingSession.Warning]
    /// The engine, version, and binary revision that produced the file.
    public var engine: EngineDescriptor
    /// The SlicerKit version that drove the engine.
    public var kitVersion: String

    public init(url: URL, estimate: PrintEstimate, layerCount: Int, warnings: [SlicingSession.Warning],
                engine: EngineDescriptor, kitVersion: String) {
        self.url = url
        self.estimate = estimate
        self.layerCount = layerCount
        self.warnings = warnings
        self.engine = engine
        self.kitVersion = kitVersion
    }
}

/// The engine's estimate of a print.
public struct PrintEstimate: Sendable, Hashable {
    public var duration: Duration
    public var filamentMillimeters: Double
    public var filamentGrams: Double

    public init(duration: Duration, filamentMillimeters: Double, filamentGrams: Double) {
        self.duration = duration
        self.filamentMillimeters = filamentMillimeters
        self.filamentGrams = filamentGrams
    }
}

/// An engine-native setting name, such as OrcaSlicer's `"sparse_infill_density"`.
///
/// TODO(M1): `CommonSetting` for the settings every engine maps (docs/engines.md).
public struct SettingKey: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
}

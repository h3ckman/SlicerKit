// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(CoreTransferable) && canImport(UniformTypeIdentifiers)
import CoreTransferable
import UniformTypeIdentifiers
#endif

/// A G-code file a session wrote, with what the engine reported about it and where it
/// came from: the engine and binary revision, the SlicerKit version, and a hash of the
/// exact settings, so a print can always be traced and reproduced.
///
/// Share it with `ShareLink(item: file, preview: …)` or drag it out: it's `Transferable`
/// on Apple platforms.
public struct GCodeFile: Sendable, Hashable {
    public var url: URL
    public var estimate: PrintEstimate
    public var layerCount: Int
    /// Preview images the engine embedded (``SlicingSession/Configuration/thumbnails``).
    public var thumbnails: [GCodeDocument.Thumbnail]
    public var warnings: [SlicingSession.Warning]
    /// The engine, version, and binary revision that produced the file.
    public var engine: EngineDescriptor
    /// The SlicerKit version that drove the engine.
    public var kitVersion: String
    /// SHA-256 (hex) of the resolved configuration the engine sliced with: equal hashes
    /// mean identical settings (``SlicingSession/ResolvedSettings``).
    public var settingsHash: String

    public init(url: URL, estimate: PrintEstimate, layerCount: Int, thumbnails: [GCodeDocument.Thumbnail] = [],
                warnings: [SlicingSession.Warning], engine: EngineDescriptor, kitVersion: String,
                settingsHash: String) {
        self.url = url
        self.estimate = estimate
        self.layerCount = layerCount
        self.thumbnails = thumbnails
        self.warnings = warnings
        self.engine = engine
        self.kitVersion = kitVersion
        self.settingsHash = settingsHash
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

#if canImport(CoreTransferable) && canImport(UniformTypeIdentifiers)
extension UTType {
    /// G-code text (`.gcode`). Declared by the file extension, so it works without an
    /// entry in the app's Info.plist; apps that open G-code declare it there too.
    public static let gcode = UTType(filenameExtension: "gcode", conformingTo: .plainText) ?? .plainText
}

@available(iOS 17, macOS 14, *)
extension GCodeFile: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gcode) { file in
            SentTransferredFile(file.url)
        }
    }
}
#endif

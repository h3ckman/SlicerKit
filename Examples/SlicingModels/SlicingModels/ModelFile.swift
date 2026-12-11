// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A model file to slice: the bundled sample, or a copy of one the person imported.
struct ModelFile: Identifiable, Hashable, Sendable {
    let id = UUID()
    let name: String
    let url: URL

    /// A twisted hexagonal prism, 30 mm tall, made for this sample (Scripts/make-sample-model.py).
    static let sample = ModelFile(
        name: String(localized: "Twisted Hexagon"),
        url: Bundle.main.url(forResource: "TwistedHexagon", withExtension: "stl")!)

    /// Copies a file the person picked into the app's caches.
    ///
    /// Files from the Files app are readable only while their security scope is open, and
    /// the engine reads the model on its own thread, later. A private copy keeps it readable
    /// for as long as the app needs it.
    static func importing(_ url: URL) async throws -> ModelFile {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let folder = URL.cachesDirectory.appending(path: "Models/\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appending(path: url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: copy)
            return ModelFile(name: url.deletingPathExtension().lastPathComponent, url: copy)
        }.value
    }
}

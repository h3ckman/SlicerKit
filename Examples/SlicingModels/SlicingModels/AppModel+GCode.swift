// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit

/// The G-code file on screen, read once off the main actor. The model owns the read, not the
/// preview screen: in a collapsed split view SwiftUI starts the detail screen's task and
/// cancels it during the transition without starting it again, so a read tied to the screen
/// never finished.
extension AppModel {
    enum GCodeReading {
        case reading
        case read(GCodeDocument)
        case failed(String)
    }

    /// Starts reading `source` unless it's already read or being read. Only the latest file
    /// is kept, so a phone holds one document at a time; opening another cancels its read.
    func read(_ source: GCodeSource) {
        if let current = gcode, current.source == source.id {
            if case .failed = current.reading {} else { return }
        }
        gcodeTask?.cancel()
        gcode = (source.id, .reading)
        gcodeTask = Task {
            let reading: GCodeReading
            do {
                reading = .read(try await Self.document(at: source))
            } catch is CancellationError {
                return
            } catch {
                reading = .failed(error.localizedDescription)
            }
            if gcode?.source == source.id { gcode = (source.id, reading) }
        }
    }

    /// What's known about `source`: nil until it's being read.
    func reading(of source: GCodeSource) -> GCodeReading? {
        gcode?.source == source.id ? gcode?.reading : nil
    }

    private nonisolated static func document(at source: GCodeSource) async throws -> GCodeDocument {
        let scoped = source.isSecurityScoped && source.url.startAccessingSecurityScopedResource()
        defer { if scoped { source.url.stopAccessingSecurityScopedResource() } }
        return try await GCodeDocument(contentsOf: source.url)
    }
}

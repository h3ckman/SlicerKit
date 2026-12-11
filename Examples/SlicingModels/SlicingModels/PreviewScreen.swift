// SPDX-License-Identifier: MPL-2.0
import GCodeKit
@_spi(Benchmarks) import GCodeKitUI
import SwiftUI

/// Reads a G-code file off the main actor and shows it in a `GCodePreview`.
struct PreviewScreen: View {
    let source: GCodeSource

    @State private var document: GCodeDocument?
    @State private var failure: String?
    /// Metal, or ViewportKit's wgpu G-code layer when this build links it (forge D-56).
    @State private var renderer = GCodePreview.Renderer.metal

    var body: some View {
        Group {
            if let document {
                GCodePreview(document: document)
                    .gcodePreviewRenderer(renderer)
                    .id(renderer)
                    .ignoresSafeArea(edges: .bottom)
            } else if let failure {
                ContentUnavailableView("Can't Read the File", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                ProgressView("Reading G-code…")
            }
        }
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if GCodePreview.Renderer.wgpu.isAvailable {
                ToolbarItem(placement: .primaryAction) {
                    Picker("Renderer", selection: $renderer) {
                        Text("Metal").tag(GCodePreview.Renderer.metal)
                        Text("wgpu").tag(GCodePreview.Renderer.wgpu)
                    }
                    .pickerStyle(.menu)
                }
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(source.name).font(.headline).lineLimit(1)
                    if let document {
                        Text(summary(document.metadata, layers: document.layers.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task {
            // Parsing a large file takes a moment; leaving the screen cancels it.
            let scoped = source.isSecurityScoped && source.url.startAccessingSecurityScopedResource()
            defer { if scoped { source.url.stopAccessingSecurityScopedResource() } }
            do {
                document = try await GCodeDocument(contentsOf: source.url)
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func summary(_ metadata: GCodeDocument.Metadata, layers: Int) -> String {
        var parts = ["\(layers) layers"]
        if let duration = metadata.estimatedDuration {
            parts.append(duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
        }
        if let grams = metadata.filamentGrams {
            parts.append("\(grams.formatted(.number.precision(.fractionLength(1)))) g")
        }
        return parts.joined(separator: " · ")
    }
}

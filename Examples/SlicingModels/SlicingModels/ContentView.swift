// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// A G-code file the sample can show: the bundled example or one the person opened.
struct GCodeSource: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let url: URL
    /// Files from the Files app stay readable only while their security scope is open.
    let isSecurityScoped: Bool

    static let example = GCodeSource(
        name: String(localized: "28 mm Mini, OrcaSlicer 2.5.3"),
        url: Bundle.main.url(forResource: "Mini", withExtension: "gcode")!,
        isSecurityScoped: false)
}

/// The files on the left (or the first screen on iPhone), the preview on the right.
struct ContentView: View {
    @State private var sources: [GCodeSource] = [.example]
    @State private var selection: GCodeSource? = .example
    @State private var isImporting = false
    @State private var isBenchmarking = false

    var body: some View {
        NavigationSplitView {
            List(sources, selection: $selection) { source in
                NavigationLink(value: source) {
                    Label(source.name, systemImage: "doc.text")
                }
            }
            .navigationTitle("G-code")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Open G-code…", systemImage: "plus") { isImporting = true }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Preview Benchmark", systemImage: "speedometer") { isBenchmarking = true }
                }
            }
        } detail: {
            if let selection {
                PreviewScreen(source: selection)
                    .id(selection.id)
            } else {
                ContentUnavailableView("Choose a G-code File", systemImage: "cube.transparent")
            }
        }
        // G-code has no system type; slicers use .gcode, .gco, and .g.
        .fileImporter(isPresented: $isImporting,
                      allowedContentTypes: [UTType(filenameExtension: "gcode") ?? .data, .plainText, .data]) { result in
            guard case .success(let url) = result else { return }
            let source = GCodeSource(name: url.deletingPathExtension().lastPathComponent, url: url, isSecurityScoped: true)
            sources.append(source)
            selection = source
        }
        .sheet(isPresented: $isBenchmarking) {
            NavigationStack { BenchmarkView(sources: sources) }
        }
    }
}

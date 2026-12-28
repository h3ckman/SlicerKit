// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// A place in the sample: one of the steps of slicing a model, or a G-code file to preview.
enum Step: Hashable {
    case model
    case profiles
    case slice
    case gcode(GCodeSource)
}

/// The steps in a sidebar next to the current one on iPad. On iPhone the split view
/// collapses into a single navigation stack: the steps come first, and each opens full screen.
struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @State private var selection: Step? = .model
    @State private var detailPath = NavigationPath()
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var gcodeSources: [GCodeSource] = [.example]
    @State private var isImportingGCode = false
    @State private var isBenchmarking = false
    @State private var isBenchmarkingSlices = false

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            Sidebar(selection: $selection, gcodeSources: gcodeSources)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Open G-code…", systemImage: "doc.badge.plus") { isImportingGCode = true }
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Preview Benchmark", systemImage: "speedometer") { isBenchmarking = true }
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Slicing Benchmark", systemImage: "stopwatch") { isBenchmarkingSlices = true }
                    }
                }
        } detail: {
            // The detail has its own stack, so a step can open the preview of what it sliced.
            NavigationStack(path: $detailPath) {
                StepView(step: selection)
                    .navigationDestination(for: GCodeSource.self) { source in
                        PreviewScreen(source: source)
                    }
            }
        }
        .onChange(of: selection) { detailPath = NavigationPath() }
        .task { await appModel.loadProfiles() }
        // G-code has no system type; slicers use .gcode, .gco, and .g.
        .fileImporter(isPresented: $isImportingGCode,
                      allowedContentTypes: [UTType(filenameExtension: "gcode") ?? .data, .plainText, .data]) { result in
            guard case .success(let url) = result else { return }
            let source = GCodeSource(name: url.deletingPathExtension().lastPathComponent, url: url, isSecurityScoped: true)
            gcodeSources.append(source)
            selection = .gcode(source)
        }
        .onAppear { LaunchTime.firstScreenAppeared() }
        .sheet(isPresented: $isBenchmarkingSlices) {
            NavigationStack { SliceBenchmarkView() }
        }
        .sheet(isPresented: $isBenchmarking) {
            NavigationStack { BenchmarkView(sources: gcodeSources) }
        }
    }
}

/// The steps, each with what's chosen so far, and the G-code files.
struct Sidebar: View {
    @Binding var selection: Step?
    let gcodeSources: [GCodeSource]
    @Environment(AppModel.self) private var appModel

    var body: some View {
        List(selection: $selection) {
            Section("Slice a Model") {
                NavigationLink(value: Step.model) {
                    StepLabel("Model", systemImage: "cube", detail: appModel.modelFile?.name)
                }
                NavigationLink(value: Step.profiles) {
                    StepLabel("Printer and Settings", systemImage: "printer", detail: appModel.printer?.name)
                }
                NavigationLink(value: Step.slice) {
                    StepLabel("Slice", systemImage: "square.stack.3d.up", detail: sliceDetail)
                }
            }
            Section("G-code") {
                ForEach(gcodeSources) { source in
                    NavigationLink(value: Step.gcode(source)) {
                        Label(source.name, systemImage: "doc.text")
                    }
                }
            }
        }
        .navigationTitle("Slicing Models")
    }

    private var sliceDetail: String? {
        switch appModel.slice {
        case .slicing(_, let fractionComplete): fractionComplete.formatted(.percent.precision(.fractionLength(0)))
        case .finished(let result): result.file.estimate.duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        case .failed: String(localized: "Failed")
        case .ready, .cancelled: nil
        }
    }
}

/// A sidebar row: the step and, below it, what's chosen.
struct StepLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let detail: String?

    init(_ title: LocalizedStringKey, systemImage: String, detail: String?) {
        self.title = title
        self.systemImage = systemImage
        self.detail = detail
    }

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: systemImage)
        }
    }
}

/// The screen for a step.
struct StepView: View {
    let step: Step?

    var body: some View {
        switch step {
        case .model:
            ModelScreen()
        case .profiles:
            ProfilesScreen()
        case .slice:
            SliceScreen()
        case .gcode(let source):
            PreviewScreen(source: source)
                .id(source.id)
        case nil:
            ContentUnavailableView("Choose a Step", systemImage: "sidebar.left")
        }
    }
}

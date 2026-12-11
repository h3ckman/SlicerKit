// SPDX-License-Identifier: MPL-2.0
import SlicerKit
import SwiftUI
import UniformTypeIdentifiers

/// Picks the model to slice: the bundled sample, or a file from the Files app.
struct ModelScreen: View {
    @Environment(AppModel.self) private var appModel
    @State private var isImporting = false
    @State private var importFailure: Failure?

    var body: some View {
        @Bindable var appModel = appModel
        Form {
            Section {
                Picker("Model", selection: $appModel.modelFile) {
                    ForEach(appModel.modelFiles) { file in
                        Label(file.name, systemImage: "cube").tag(ModelFile?.some(file))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("SlicerKit takes models in millimeters with Z up.")
            }
            Section {
                Button("Import a Model…", systemImage: "square.and.arrow.down") { isImporting = true }
                if let importFailure {
                    FailureView(failure: importFailure)
                }
            }
        }
        .navigationTitle("Model")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: importableTypes) { result in
            Task { await importModel(result) }
        }
    }

    /// The model formats the engine reads, from its capabilities. Every engine reads STL.
    private var importableTypes: [UTType] {
        let capabilities = appModel.engine.descriptor.capabilities
        let formats: [(EngineCapability, String)] = [(.stlInput, "stl"), (.threeMFInput, "3mf"), (.objInput, "obj")]
        let types = formats
            .filter { capabilities.contains($0.0) }
            .compactMap { UTType(filenameExtension: $0.1) }
        return types.isEmpty ? [UTType(filenameExtension: "stl") ?? .data] : types
    }

    private func importModel(_ result: Result<URL, any Error>) async {
        do {
            let file = try await ModelFile.importing(try result.get())
            appModel.modelFiles.append(file)
            appModel.modelFile = file
            importFailure = nil
        } catch {
            importFailure = Failure(error)
        }
    }
}

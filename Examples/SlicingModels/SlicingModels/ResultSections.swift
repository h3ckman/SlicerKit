// SPDX-License-Identifier: MPL-2.0
import SlicerKit
import SwiftUI

/// The sliced file: the engine's estimate of the print, a preview and a share button, the
/// warnings, and where the file came from.
struct ResultSections: View {
    let result: SliceResult

    private var file: GCodeFile { result.file }

    var body: some View {
        Section("Print") {
            LabeledContent("Print Time",
                           value: file.estimate.duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
            LabeledContent("Filament", value: filament)
            LabeledContent("Layers", value: file.layerCount.formatted())
            NavigationLink(value: result.preview) {
                Label("Preview", systemImage: "cube.transparent")
            }
            // GCodeFile is Transferable, so it goes straight to the share sheet as a .gcode file.
            ShareLink(item: file, preview: SharePreview(file.url.lastPathComponent, image: Image(systemName: "doc.text")))
        }
        if !file.warnings.isEmpty {
            Section("Warnings") {
                ForEach(file.warnings, id: \.self) { warning in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(warning.message)
                        if !warning.objects.isEmpty {
                            Text(warning.objects.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        Section {
            LabeledContent("Engine", value: "\(file.engine.name) \(file.engine.version) (r\(file.engine.revision))")
            LabeledContent("SlicerKit", value: file.kitVersion)
            LabeledContent("Settings") {
                Text(file.settingsHash.prefix(12))
                    .monospaced()
                    .textSelection(.enabled)
            }
        } header: {
            Text("Sliced By")
        } footer: {
            Text("The settings hash is a SHA-256 of the exact settings the engine sliced with: equal hashes mean identical settings.")
        }
    }

    private var filament: String {
        let length = Measurement(value: file.estimate.filamentMillimeters, unit: UnitLength.millimeters).converted(to: .meters)
        let mass = Measurement(value: file.estimate.filamentGrams, unit: UnitMass.grams)
        let lengthText = length.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                       numberFormatStyle: .number.precision(.fractionLength(2))))
        let massText = mass.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                   numberFormatStyle: .number.precision(.fractionLength(1))))
        return "\(lengthText) · \(massText)"
    }
}

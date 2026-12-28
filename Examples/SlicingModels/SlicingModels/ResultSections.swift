// SPDX-License-Identifier: MPL-2.0
import GCodeKit
import SlicerKit
import SwiftUI

/// The sliced file: the engine's estimate of the print, a preview, a share button once the file
/// has passed its check, the warnings, and where the file came from.
struct ResultSections: View {
    let result: SliceResult

    private var file: GCodeFile { result.file }
    private var printerName: String { result.printerName }

    var body: some View {
        Section("Print") {
            LabeledContent("Print Time",
                           value: file.estimate.duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
            LabeledContent("Filament", value: filament)
            LabeledContent("Layers", value: file.layerCount.formatted())
            NavigationLink(value: result.preview) {
                Label("Preview", systemImage: "cube.transparent")
            }
            // A file leaves the app only after the check: it's what a printer will do, as it stands.
            if result.check.isPassing {
                Label("Checked for \(printerName)", systemImage: "checkmark.shield.fill").foregroundStyle(.green)
                // GCodeFile is Transferable, so it goes straight to the share sheet as a .gcode file.
                ShareLink(item: file, preview: SharePreview(file.url.lastPathComponent, image: Image(systemName: "doc.text")))
            }
        }
        if !result.check.isPassing {
            Section {
                ForEach(result.check.failures, id: \.self) { issue in
                    Label(issue.message, systemImage: "xmark.shield.fill").foregroundStyle(.red)
                }
            } header: {
                Text("Not Safe to Print")
            } footer: {
                Text("The file didn't pass the check for \(printerName), so it can't be shared.")
            }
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

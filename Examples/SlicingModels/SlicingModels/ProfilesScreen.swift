// SPDX-License-Identifier: MPL-2.0
import SlicerKit
import SwiftUI

/// The engine, the printer, process, and filament profiles, and a few common settings.
struct ProfilesScreen: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Form {
            if appModel.engines.count > 1 { EnginePicker() }
            EngineSection(engine: appModel.engine)
            if let library = appModel.library {
                ProfilesSection(library: library)
                CommonSettingsSection()
            } else if let failure = appModel.profileFailure {
                Section { FailureView(failure: failure) }
            } else if appModel.engine.availability == .available {
                Section { ProgressView("Loading Profiles…") }
            }
        }
        .navigationTitle("Printer and Settings")
    }
}

/// Which slicer to use, in an app that links several.
struct EnginePicker: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Section {
            Picker("Slicer", selection: selection) {
                ForEach(appModel.engines.map(\.descriptor), id: \.id) { descriptor in
                    Text(descriptor.isPrerelease ? "\(descriptor.name) (Beta)" : descriptor.name).tag(descriptor.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(appModel.isSlicing)
        } header: {
            Text("Slicer")
        } footer: {
            if let note = appModel.switchNote, !note.isEmpty { Text(note) }
        }
    }

    private var selection: Binding<String> {
        Binding {
            appModel.engine.descriptor.id
        } set: { id in
            guard let engine = appModel.engines.first(where: { $0.descriptor.id == id }) else { return }
            Task { await appModel.use(engine) }
        }
    }
}

/// Who the engine is and whether it runs here. Check `availability` before slicing, the way
/// apps check `SystemLanguageModel.availability`.
struct EngineSection: View {
    let engine: any SlicingEngine

    var body: some View {
        let descriptor = engine.descriptor
        Section {
            AvailabilityLabel(availability: engine.availability)
            LabeledContent("Slicer", value: descriptor.name)
            LabeledContent("Version", value: "\(descriptor.version) (r\(descriptor.revision))")
            LabeledContent("License", value: descriptor.license)
            DisclosureGroup("Capabilities") {
                ForEach(descriptor.capabilities.map(\.rawValue).sorted(), id: \.self) { capability in
                    Text(capability).font(.callout.monospaced())
                }
            }
        } header: {
            Text("Engine")
        } footer: {
            if descriptor.isPrerelease {
                Text("This is a beta of \(descriptor.name). An app that links an engine takes on the engine's license.")
            } else {
                Text("An app that links an engine takes on the engine's license.")
            }
        }
    }
}

struct AvailabilityLabel: View {
    let availability: EngineAvailability

    var body: some View {
        switch availability {
        case .available:
            Label("Available", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .unavailable(let reason):
            Label(Self.explanation(of: reason), systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
    }

    static func explanation(of reason: EngineAvailability.Reason) -> String {
        switch reason {
        case .abiMismatch(engine: 0, _):
            String(localized: "The engine isn't built for this platform.")
        case .abiMismatch(let engine, let supported):
            String(localized: "The engine implements ABI \(engine); this SlicerKit supports \(supported.lowerBound) to \(supported.upperBound).")
        case .missingResources:
            String(localized: "The engine's resources are missing from the app.")
        case .invalidDescriptor:
            String(localized: "The engine's description of itself can't be read.")
        }
    }
}

/// Printer, process, and filament from the engine's bundled profiles. The process and
/// filament lists show only the profiles meant for the printer.
struct ProfilesSection: View {
    let library: ProfileLibrary
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel
        Section("Profiles") {
            Picker("Printer", selection: $appModel.printer) {
                ForEach(library.printers) { printer in
                    Text(printer.name).tag(PrinterProfile?.some(printer))
                }
            }
            if let printer = appModel.printer {
                Picker("Process", selection: $appModel.process) {
                    if appModel.process == nil { Text("Choose").tag(ProcessProfile?.none) }
                    ForEach(library.processes(for: printer)) { process in
                        Text(process.name).tag(ProcessProfile?.some(process))
                    }
                }
                Picker("Filament", selection: $appModel.filament) {
                    if appModel.filament == nil { Text("Choose").tag(FilamentProfile?.none) }
                    ForEach(library.filaments(for: printer)) { filament in
                        Text(filament.name).tag(FilamentProfile?.some(filament))
                    }
                }
            }
        }
        // The lists are long, so each opens on its own screen.
        .pickerStyle(.navigationLink)
    }
}

/// Settings in SlicerKit's common words, which mean the same in every engine. Shown only
/// when the engine's settings schema maps them.
struct CommonSettingsSection: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel
        Section {
            if appModel.offers(.infillDensity) {
                LabeledContent("Infill") {
                    Text(appModel.infillDensity / 100, format: .percent)
                }
                Slider(value: $appModel.infillDensity, in: 0...100, step: 5) {
                    Text("Infill")
                }
            }
            if appModel.offers(.supports) {
                Picker("Supports", selection: $appModel.supports) {
                    ForEach(appModel.supportChoices) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
            }
        } header: {
            Text("Settings")
        } footer: {
            Text("These apply on top of the process profile.")
        }
    }
}

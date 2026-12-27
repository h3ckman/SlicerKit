// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation
import SlicerKit
import SlicerKitOrca
import UIKit

/// The sample's state: the model to slice, the engine and its profiles, the settings, and
/// the latest estimate and slice. The views read it from the environment.
@Observable @MainActor
final class AppModel {
    /// OrcaSlicer, from SlicerKitOrca. Everything below works with any `SlicingEngine`, so an
    /// app that links more engines can let people pick one.
    let engine: any SlicingEngine = OrcaSlicerEngine()

    // MARK: The model

    /// The bundled sample model and the models the person imported.
    var modelFiles: [ModelFile] = [.sample]
    var modelFile: ModelFile? = .sample

    // MARK: Profiles and settings

    private(set) var library: ProfileLibrary?
    private(set) var schema: SettingsSchema?
    private(set) var profileFailure: Failure?

    var printer: PrinterProfile? {
        didSet { if printer != oldValue { pickProfiles(for: printer) } }
    }
    var process: ProcessProfile?
    var filament: FilamentProfile?

    /// Sparse infill density, in percent.
    var infillDensity = 15.0
    var supports = Supports.processDefault

    // MARK: G-code

    /// The G-code file being read or shown (AppModel+GCode.swift).
    var gcode: (source: UUID, reading: GCodeReading)?
    var gcodeTask: Task<Void, Never>?

    // MARK: Estimate and slice

    /// The latest estimate, with the input it's for (AppModel+Slicing.swift).
    var estimate: EstimateRecord?
    var slice = SliceState.ready

    /// The session of the slice in progress, kept so Cancel can reach it.
    @ObservationIgnored var session: SlicingSession?
    @ObservationIgnored var isCancelRequested = false
    @ObservationIgnored var backgroundTask = UIBackgroundTaskIdentifier.invalid

    /// Loads the engine's bundled profiles and settings schema, once.
    func loadProfiles() async {
        guard library == nil, profileFailure == nil else { return }
        // An unavailable engine has no profiles; the Printer and Settings screen says why.
        guard case .available = engine.availability else { return }
        do {
            // The first load reads and indexes the engine's profile files, so it's async.
            let library = try await engine.bundledProfiles
            schema = try await engine.settingsSchema
            self.library = library
            printer = (try? library.printer(named: Defaults.printer)) ?? library.printers.first
        } catch {
            profileFailure = Failure(error)
        }
    }

    /// Keeps the process and filament meant for the printer: the sample's defaults where the
    /// library has them, otherwise the first compatible profile.
    private func pickProfiles(for printer: PrinterProfile?) {
        guard let library, let printer else {
            process = nil
            filament = nil
            return
        }
        if !(process?.isCompatible(with: printer) ?? false) {
            process = (try? library.process(named: Defaults.process, for: printer)) ?? library.processes(for: printer).first
        }
        if !(filament?.isCompatible(with: printer) ?? false) {
            filament = (try? library.filament(named: Defaults.filament, for: printer)) ?? library.filaments(for: printer).first
        }
    }

    /// Whether the engine maps a common setting to settings of its own. The settings screen
    /// offers only those, because setting one the engine lacks fails the slice with
    /// `.unsupportedSetting`.
    func offers(_ setting: CommonSetting) -> Bool {
        !(schema?.settings(for: setting).isEmpty ?? true)
    }

    /// The support choices this engine can slice: tree supports are a capability.
    var supportChoices: [Supports] {
        Supports.allCases.filter { $0 != .tree || engine.descriptor.capabilities.contains(.treeSupports) }
    }

    /// The configuration for the current choices, or `nil` until the profiles are picked.
    var configuration: SlicingSession.Configuration? {
        guard let printer, let process, let filament else { return nil }
        var configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)
        // Common settings use SlicerKit's words and units, which every engine maps to its own.
        if offers(.infillDensity) {
            configuration.common[.infillDensity] = .percent(infillDensity)
        }
        if offers(.supports), supports != .processDefault {
            configuration.common[.supports] = .choice(supports.rawValue)
        }
        // OrcaSlicer has a bed temperature for each kind of plate, and SlicerKit 0.6.0's engine
        // takes the Cool Plate's (35 °C for PLA) when nobody names one. Newer engines need no
        // help (https://github.com/h3ckman/SlicerKit/issues/144). This is an engine-native
        // override, so it applies only where the engine's schema has the key.
        if schema?[Defaults.plateTypeKey] != nil {
            configuration.overrides[Defaults.plateTypeKey] = Defaults.plateType
        }
        return configuration
    }

    /// What to slice: the plate and configuration, once there's a model and profiles.
    var input: SliceInput? {
        guard let modelFile, let configuration else { return nil }
        return SliceInput(plate: Plate(modelsAt: [modelFile.url]), configuration: configuration)
    }

    /// The estimate for the current input, if there's one.
    var currentEstimate: EstimateRecord.State? {
        guard let estimate, estimate.input == input else { return nil }
        return estimate.state
    }
}

extension AppModel {
    /// Supports in SlicerKit's common words (`CommonSetting.supports`), plus leaving the
    /// process profile's choice alone.
    enum Supports: String, CaseIterable, Identifiable {
        case processDefault, off, normal, tree
        var id: Self { self }

        var label: String {
            switch self {
            case .processDefault: String(localized: "Process Default")
            case .off: String(localized: "Off")
            case .normal: String(localized: "Normal")
            case .tree: String(localized: "Tree")
            }
        }
    }

    /// The profiles the sample starts with: a Creality Ender-3 Pro printing PLA at 0.20 mm.
    enum Defaults {
        static let printer = "Creality Ender-3 Pro 0.4 nozzle"
        static let process = "0.20mm Standard @Creality Ender3 Pro 0.4"
        static let filament = "Generic PLA @System"
        static let plateTypeKey: SettingKey = "curr_bed_type"
        static let plateType = "Textured PEI Plate"
    }
}

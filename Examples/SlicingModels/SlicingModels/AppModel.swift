// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation
import SlicerKit
import UIKit

/// The sample's state: the model to slice, the engine and its profiles, the settings, and
/// the latest estimate and slice. The views read it from the environment.
@Observable @MainActor
final class AppModel {
    /// The slicers the app links (SlicingEngines.swift), and the one in use. Everything below
    /// works with any `SlicingEngine`.
    let engines = SlicingEngines.all
    private(set) var engine: any SlicingEngine = SlicingEngines.all[0]

    // MARK: The model

    /// The bundled sample model and the models the person imported.
    var modelFiles: [ModelFile] = [.sample]
    var modelFile: ModelFile? = .sample

    // MARK: Profiles and settings

    /// What each slicer has loaded, by its id. Loading takes a moment, so a slicer keeps its own.
    private var loaded: [String: LoadedProfiles] = [:]
    /// The person's choices as they were when they left a slicer, for the next one to take.
    private var choicesToCarry: SlicingSession.Configuration?
    /// The printer shown because this slicer has none for the person's own. Their choices wait in
    /// ``choicesToCarry`` until they're back at a slicer that has it, or pick another.
    private var standIn: PrinterProfile?
    /// What moving to another slicer changed, for the person to read.
    private(set) var switchNote: String?

    var library: ProfileLibrary? { loaded[engine.descriptor.id]?.library }
    var schema: SettingsSchema? { loaded[engine.descriptor.id]?.schema }
    var profileFailure: Failure? { loaded[engine.descriptor.id]?.failure }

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

    /// Loads the bundled profiles and settings schema of the slicer in use, once, and picks a printer.
    func loadProfiles() async {
        await load(engine)
        if printer == nil, let library { printer = Self.startingPrinter(in: library) }
    }

    private func load(_ engine: any SlicingEngine) async {
        let id = engine.descriptor.id
        // An unavailable engine has no profiles; the Printer and Settings screen says why.
        guard loaded[id] == nil, case .available = engine.availability else { return }
        do {
            // The first load reads and indexes the engine's profile files, so it's async.
            let library = try await engine.bundledProfiles
            loaded[id] = LoadedProfiles(library: library, schema: try await engine.settingsSchema)
        } catch {
            loaded[id] = LoadedProfiles(failure: Failure(error))
        }
    }

    /// Switches to another of the linked slicers, and moves the choices along: the same printer
    /// there, and the print setting and filament nearest to the ones picked here. Infill and
    /// supports are in SlicerKit's common words, so they stay as they are.
    func use(_ engine: any SlicingEngine) async {
        guard engine.descriptor.id != self.engine.descriptor.id, !isSlicing else { return }
        if let printer, printer != standIn { choicesToCarry = choices }
        standIn = nil
        self.engine = engine
        switchNote = nil
        printer = nil
        await load(engine)
        // The person may have switched again while it loaded, or there and back: then one of the
        // two calls has picked the printer already.
        guard engine.descriptor.id == self.engine.descriptor.id, printer == nil, let library else { return }
        guard let previous = choicesToCarry, let old = previous.printer else {
            printer = Self.startingPrinter(in: library)
            return
        }
        // When several fit equally, such as a plain and a high-flow nozzle of one size, the list
        // has the one the printer is sold with first. The note names it, and the Printer picker has
        // the others.
        let onlyMatch = library.matchingPrinter(for: old)
        let same = onlyMatch
            ?? library.printers(vendor: old.vendor, model: old.model ?? old.name).first { $0.nozzleDiameter == old.nozzleDiameter }
        guard let same, let (carried, report) = try? previous.carried(to: library, for: same) else {
            printer = Self.startingPrinter(in: library)
            standIn = printer
            switchNote = String(localized: "\(engine.descriptor.name) has no profile here for \(old.name). Pick a printer.")
            return
        }
        printer = same
        // What wasn't picked is what this printer's own profile starts with, or still open.
        process = carried.process ?? process
        filament = carried.filament ?? filament
        switchNote = report.substitutions.filter { $0.kind != .printer || onlyMatch == nil }.map { "\($0.from) → \($0.to)" }
            .formatted(.list(type: .and, width: .narrow))
    }

    /// The printer the sample starts with. A real app keeps the person's own, and finds its
    /// profile the same way: by make, model and nozzle, never by a slicer's own name for it.
    private static func startingPrinter(in library: ProfileLibrary) -> PrinterProfile? {
        library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.4) ?? library.printers.first
    }

    /// Keeps the process and filament if they're meant for the printer too. Otherwise takes the
    /// ones it starts with, as its own profile says. When it names none, nothing is picked and the
    /// person chooses: the first that fits could be a very different one.
    private func pickProfiles(for printer: PrinterProfile?) {
        guard let library, let printer else {
            process = nil
            filament = nil
            return
        }
        if !(process?.isCompatible(with: printer) ?? false) {
            process = library.defaultProcess(for: printer)
        }
        if !(filament?.isCompatible(with: printer) ?? false) {
            filament = library.defaultFilament(for: printer)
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
        printer == nil || process == nil || filament == nil ? nil : choices
    }

    /// The current choices, also when some of the profiles aren't picked yet.
    private var choices: SlicingSession.Configuration {
        var configuration = SlicingSession.Configuration()
        configuration.printer = printer
        configuration.process = process
        configuration.filament = filament
        // Common settings use SlicerKit's words and units, which every engine maps to its own.
        if offers(.infillDensity) {
            configuration.common[.infillDensity] = .percent(infillDensity)
        }
        if offers(.supports), supports != .processDefault {
            configuration.common[.supports] = .choice(supports.rawValue)
        }
        // The pictures the printer shows on its screen, in the sizes its profile names.
        if engine.descriptor.capabilities.contains(.thumbnails) {
            configuration.thumbnails = printer?.thumbnails ?? []
        }
        return configuration
    }

    /// What a slice still needs, in the order a person picks it.
    var missing: [String] {
        var missing: [String] = []
        if modelFile == nil { missing.append(String(localized: "a model")) }
        if printer == nil { missing.append(String(localized: "a printer")) }
        if process == nil { missing.append(String(localized: "a process")) }
        if filament == nil { missing.append(String(localized: "a filament")) }
        return missing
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

    /// A slicer's profiles and settings, or why they couldn't be read.
    private struct LoadedProfiles {
        var library: ProfileLibrary?
        var schema: SettingsSchema?
        var failure: Failure?
    }
}

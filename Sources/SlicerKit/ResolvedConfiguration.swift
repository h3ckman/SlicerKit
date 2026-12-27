// SPDX-License-Identifier: MPL-2.0
import Foundation

extension SlicingEngine {
    /// The shared settings that `configuration` comes with, with no model on the plate: what
    /// the profiles say, with the configuration's own common settings and overrides on top.
    ///
    /// Show these beside the profiles a person picks. A setting is missing when the engine
    /// doesn't have it, when the engine's value has no word in SlicerKit (supports painted by
    /// hand, a brim whose width the slicer works out), or when the engine splits it over keys
    /// that disagree (a bed temperature for each kind of plate), so treat a missing one as "set
    /// by the profile".
    ///
    /// ```swift
    /// let settings = try await engine.commonSettings(for: configuration)
    /// if case .number(let height)? = settings[.layerHeight] { layerHeight = height }
    /// ```
    ///
    /// It reads the profiles again on a thread of its own, which can take a moment for a large
    /// library. A configuration without profiles gives the engine's own defaults.
    ///
    /// - Throws: The ``SlicingSession/Error`` a slice with this configuration would fail with.
    public func commonSettings(
        for configuration: SlicingSession.Configuration
    ) async throws -> [CommonSetting: SettingValue] {
        if case .unavailable(let reason) = availability {
            throw SlicingSession.Error.engineUnavailable(reason)
        }
        try configuration.checkProfiles(for: descriptor.id)
        let library = nativeEngine.library
        return try await EngineThread.run(named: "SlicerKit settings (\(descriptor.id))") {
            let instance = try EngineInstance(library: library, maximumThreadCount: 1)
            let schema = try instance.settingsSchema()
            return schema.commonValues(in: try instance.resolvedSettings(for: configuration).settings.values)
        }
    }
}

extension SlicingSession.Configuration {
    /// Refuses profiles from different libraries, or from another engine's.
    func checkProfiles(for engineID: String) throws(SlicingSession.Error) {
        let profiles: [ProfileSource?] = [printer?.source, process?.source, filament?.source]
        guard profiles.contains(where: { $0 != nil }) else { return }
        guard let source = profiles[0], profiles.allSatisfy({ $0 == source }) else {
            throw .engine(message: Localized.string(
                "error.mixedProfiles", default: "The printer, process, and filament must all come from one profile library."))
        }
        guard source.engineID == engineID else {
            throw .engine(message: Localized.string(
                "error.foreignProfiles", default: "The profiles belong to another slicer (%@).", source.engineID))
        }
    }
}

extension EngineInstance {
    /// The flattened configuration and the engine's warnings about it: the profiles, then the
    /// common settings, then the overrides.
    func resolvedSettings(
        for configuration: SlicingSession.Configuration
    ) throws(SlicingSession.Error) -> (settings: SlicingSession.ResolvedSettings, warnings: [SlicingSession.Warning]) {
        let schema = try settingsSchemaIfAvailable()
        var settings: [SettingKey: String] = [:]
        if !configuration.common.isEmpty {
            guard let schema else {
                throw .unsupportedSetting(configuration.common.keys.min { $0.rawValue < $1.rawValue }!)
            }
            settings = try schema.engineValues(for: configuration.common)
        }
        try schema?.check(configuration.overrides)
        settings.merge(configuration.overrides) { _, override in override }

        let flat: [String: String]
        if let printer = configuration.printer, let process = configuration.process,
           let filament = configuration.filament {
            flat = try resolvedConfiguration(printer: printer, process: process, filament: filament,
                                             overrides: settings)
        } else {
            flat = Dictionary(uniqueKeysWithValues: settings.map { ($0.key.rawValue, $0.value) })
        }

        var warnings: [SlicingSession.Warning] = []
        for issue in try validate(flat) ?? [] {
            switch issue.severity {
            case "error":
                guard let key = issue.key else { throw .engine(message: issue.message) }
                throw .invalidSetting(SettingKey(rawValue: key), reason: issue.message)
            case "warning":
                warnings.append(SlicingSession.Warning(code: "setting:\(issue.key ?? "")", message: issue.message, objects: []))
            default:
                continue
            }
        }

        let canonical: String
        do {
            canonical = try ABIJSON.encode(flat)
        } catch {
            throw .engine(message: "Couldn’t encode the configuration: \(error)")
        }
        let values = Dictionary(uniqueKeysWithValues: flat.map { (SettingKey(rawValue: $0.key), $0.value) })
        return (.init(values: values, sha256: SHA256Digest.hex(of: Data(canonical.utf8))), warnings)
    }
}

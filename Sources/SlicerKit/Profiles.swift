// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Where a profile came from: one engine's bundled profiles, or a folder the app loaded.
///
/// Profiles stay in the engine's own format; the engine reads and resolves them. A
/// ``SlicingSession`` uses the source to load the same profiles again in its engine.
public struct ProfileSource: Sendable, Hashable {
    /// The ``EngineDescriptor/id`` of the engine that read the profiles.
    public var engineID: String
    /// The folder the profiles came from, or `nil` for the engine's bundled profiles.
    public var folder: URL?

    public init(engineID: String, folder: URL?) {
        self.engineID = engineID
        self.folder = folder
    }
}

/// A printer: its machine limits, bed, nozzle, and start and end G-code.
public struct PrinterProfile: Sendable, Hashable, Identifiable {
    /// Stable within its library, for example `"Creality/Creality Ender-3 Pro 0.4 nozzle"`.
    public var id: String
    public var name: String
    public var vendor: String
    /// The printer model, for matching printers across engines by vendor and model.
    public var model: String?
    public var nozzleDiameter: Double?
    /// The ``ProcessProfile/id`` of the process the slicer's own profiles start this printer
    /// with, or `nil` when they name none. ``ProfileLibrary/defaultProcess(for:)`` looks it up.
    public var defaultProcessID: String?
    /// The ``FilamentProfile/id`` of the filament the slicer's own profiles start this printer
    /// with, or `nil` when they name none. ``ProfileLibrary/defaultFilament(for:material:)``
    /// looks it up.
    public var defaultFilamentID: String?
    /// The corners of the area this printer prints on, in order, in millimeters, or `nil` when the
    /// slicer's profiles don't say.
    ///
    /// They're in the printer's own coordinates, as in its G-code, so the area needn't start at
    /// zero: a bed can run from 5 to 230 mm. A plate's models are placed around ``bedCenter``.
    public var bedOutline: [SIMD2<Double>]?
    /// How tall a print can be, in millimeters, or `nil` when the slicer's profiles don't say.
    public var printableHeight: Double?
    /// The pictures this printer's screen shows, ready for
    /// ``SlicingSession/Configuration/thumbnails``. It's empty when the slicer's profiles want
    /// none, and `nil` when they don't say.
    public var thumbnails: [SlicingSession.ThumbnailSpecification]?
    /// What else the model is called, when one profile stands for several models.
    /// ``ProfileLibrary/printers(vendor:model:)`` finds the printer by these names too.
    public var otherModelNames: [String]
    public var source: ProfileSource

    public init(id: String, name: String, vendor: String, model: String?, nozzleDiameter: Double?,
                defaultProcessID: String? = nil, defaultFilamentID: String? = nil,
                bedOutline: [SIMD2<Double>]? = nil, printableHeight: Double? = nil,
                thumbnails: [SlicingSession.ThumbnailSpecification]? = nil, otherModelNames: [String] = [],
                source: ProfileSource) {
        self.id = id
        self.name = name
        self.vendor = vendor
        self.model = model
        self.nozzleDiameter = nozzleDiameter
        self.defaultProcessID = defaultProcessID
        self.defaultFilamentID = defaultFilamentID
        self.bedOutline = bedOutline
        self.printableHeight = printableHeight
        self.thumbnails = thumbnails
        self.otherModelNames = otherModelNames
        self.source = source
    }

    /// The middle of the bed in the printer's own coordinates, in millimeters: the point a
    /// ``Plate/Model/transform`` is relative to. `nil` when the profiles don't give the outline.
    public var bedCenter: SIMD2<Double>? {
        guard let bedOutline, let first = bedOutline.first else { return nil }
        let low = bedOutline.reduce(first) { pointwiseMin($0, $1) }
        let high = bedOutline.reduce(first) { pointwiseMax($0, $1) }
        return (low + high) / 2
    }

    /// Every name of the model.
    var modelNames: [String] { [model].compactMap(\.self) + otherModelNames }
}

/// How to print: layer height, walls, infill, speeds. PrusaSlicer calls these print settings.
public struct ProcessProfile: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var vendor: String?
    /// The printers this process is meant for, or `nil` for every printer.
    public var compatiblePrinterIDs: [String]?
    public var source: ProfileSource

    public init(id: String, name: String, vendor: String?, compatiblePrinterIDs: [String]?, source: ProfileSource) {
        self.id = id
        self.name = name
        self.vendor = vendor
        self.compatiblePrinterIDs = compatiblePrinterIDs
        self.source = source
    }

    /// Whether this process is meant for `printer`.
    public func isCompatible(with printer: PrinterProfile) -> Bool {
        compatiblePrinterIDs.map { $0.contains(printer.id) } ?? true
    }
}

/// A filament: temperatures, cooling, flow, density.
public struct FilamentProfile: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var vendor: String?
    /// What it's made of, as the slicer's profiles write it, such as `"PETG"` or `"PLA-CF"`, or
    /// `nil` when they don't say.
    public var material: String?
    /// The printers this filament is meant for, or `nil` for every printer.
    public var compatiblePrinterIDs: [String]?
    public var source: ProfileSource

    public init(id: String, name: String, vendor: String?, material: String? = nil, compatiblePrinterIDs: [String]?,
                source: ProfileSource) {
        self.id = id
        self.name = name
        self.vendor = vendor
        self.material = material
        self.compatiblePrinterIDs = compatiblePrinterIDs
        self.source = source
    }

    /// Whether this filament is meant for `printer`.
    public func isCompatible(with printer: PrinterProfile) -> Bool {
        compatiblePrinterIDs.map { $0.contains(printer.id) } ?? true
    }
}

/// One engine's catalog of printers, processes, and filaments.
///
/// Get one from an engine: ``SlicingEngine/bundledProfiles`` for the profiles in the engine
/// package, or ``SlicingEngine/profiles(contentsOf:)`` for a folder in the engine's format.
///
/// ```swift
/// let library = try await engine.bundledProfiles
/// let printer = try library.printer(named: "Creality Ender-3 Pro 0.4 nozzle")
/// let configuration = SlicingSession.Configuration(
///     printer: printer,
///     process: try library.process(named: "0.20mm Standard @Creality Ender3 Pro 0.4", for: printer),
///     filament: try library.filament(named: "Generic PLA @System", for: printer))
/// ```
public final class ProfileLibrary: Sendable {
    /// Where the profiles came from, including the engine that read them.
    public let source: ProfileSource
    public let printers: [PrinterProfile]
    public let processes: [ProcessProfile]
    public let filaments: [FilamentProfile]

    /// The ``EngineDescriptor/id`` of the engine that read the profiles.
    public var engineID: String { source.engineID }

    public init(source: ProfileSource, printers: [PrinterProfile], processes: [ProcessProfile],
                filaments: [FilamentProfile]) {
        self.source = source
        self.printers = printers
        self.processes = processes
        self.filaments = filaments
    }

    /// The processes meant for `printer`.
    public func processes(for printer: PrinterProfile) -> [ProcessProfile] {
        processes.filter { $0.isCompatible(with: printer) }
    }

    /// The filaments meant for `printer`.
    public func filaments(for printer: PrinterProfile) -> [FilamentProfile] {
        filaments.filter { $0.isCompatible(with: printer) }
    }

    /// The process the slicer's own profiles start `printer` with, or `nil` when they name
    /// none that fits it. Then nothing should be picked: let the person choose from
    /// ``processes(for:)``.
    public func defaultProcess(for printer: PrinterProfile) -> ProcessProfile? {
        printer.defaultProcessID.flatMap { id in processes(for: printer).first { $0.id == id } }
    }

    /// The filament to start `printer` with: the one the slicer's own profiles name, or, when
    /// the person prefers a material, a filament of that material.
    ///
    /// With a `material`, the printer's own default is still the answer when it's of that
    /// material. Otherwise it's the plainest filament of that material that's meant for the
    /// printer, generic ones first. What a filament is made of is its
    /// ``FilamentProfile/material``; only when the slicer's profiles don't say is it read from the
    /// name. A grade may be in the name alone: `"PLA Silk"` finds a silk filament that's listed as
    /// `"PLA"`. Filled materials are materials of their own: `"PLA"` never picks a PLA-CF, which
    /// needs a hardened nozzle, even when the profile lists a filled filament as `"PLA"`.
    ///
    /// - Parameter material: A material as the profiles write it, such as `"PETG"` or `"PLA-CF"`,
    ///   with a grade if one is wanted, such as `"PLA Silk"`, or `nil` for the slicer's own
    ///   choice. Capitals and punctuation don't matter.
    /// - Returns: `nil` when the profiles name no filament that fits the printer, or have none
    ///   of that material for it; never a filament of another material.
    public func defaultFilament(for printer: PrinterProfile, material: String? = nil) -> FilamentProfile? {
        let candidates = filaments(for: printer)
        let named = printer.defaultFilamentID.flatMap { id in candidates.first { $0.id == id } }
        guard let material else { return named }
        if let named, Self.isMaterial(material, named) { return named }
        return plainestFilament(of: material, among: candidates, for: printer)
    }

    /// The printer with this name (or id).
    public func printer(named name: String) throws(LookupError) -> PrinterProfile {
        guard let printer = printers.first(where: { $0.name == name || $0.id == name }) else {
            throw .notFound(kind: .printer, name: name)
        }
        return printer
    }

    /// The process with this name (or id) that's meant for `printer`.
    public func process(named name: String, for printer: PrinterProfile) throws(LookupError) -> ProcessProfile {
        guard let process = processes(for: printer).first(where: { $0.name == name || $0.id == name }) else {
            throw .notFound(kind: .process, name: name)
        }
        return process
    }

    /// The filament with this name (or id) that's meant for `printer`.
    public func filament(named name: String, for printer: PrinterProfile) throws(LookupError) -> FilamentProfile {
        guard let filament = filaments(for: printer).first(where: { $0.name == name || $0.id == name }) else {
            throw .notFound(kind: .filament, name: name)
        }
        return filament
    }

    /// A profile that isn't in the library (or isn't meant for the printer).
    public enum LookupError: Swift.Error, LocalizedError, Sendable, Equatable {
        public enum Kind: String, Sendable {
            case printer, process, filament
        }

        case notFound(kind: Kind, name: String)

        public var errorDescription: String? {
            switch self {
            case .notFound(let kind, let name):
                return "There's no \(kind.rawValue) profile named \(name) for this printer."
            }
        }
    }
}

extension ProfileLibrary {
    /// Builds a library from the engine's catalog document.
    convenience init(source: ProfileSource, catalog: CatalogDocument) {
        self.init(
            source: source,
            printers: catalog.printers.map {
                PrinterProfile(id: $0.id, name: $0.name, vendor: $0.vendor, model: $0.model,
                               nozzleDiameter: $0.nozzleDiameter, defaultProcessID: $0.defaultProcess,
                               defaultFilamentID: $0.defaultFilament, bedOutline: $0.bedOutline,
                               printableHeight: $0.printableHeight, thumbnails: Self.pictures($0.thumbnails),
                               otherModelNames: $0.otherModelNames ?? [], source: source)
            },
            processes: catalog.processes.map {
                ProcessProfile(id: $0.id, name: $0.name, vendor: $0.vendor,
                               compatiblePrinterIDs: $0.compatiblePrinters, source: source)
            },
            filaments: catalog.filaments.map {
                FilamentProfile(id: $0.id, name: $0.name, vendor: $0.vendor, material: $0.material,
                                compatiblePrinterIDs: $0.compatiblePrinters, source: source)
            })
    }

    /// The pictures in formats this version knows. A newer engine may list others, which mustn't
    /// keep its profiles from loading. When it lists only others it's `nil`, not "wants none".
    private static func pictures(_ listed: [JobDocument.Thumbnail]?) -> [SlicingSession.ThumbnailSpecification]? {
        let known = listed?.compactMap { picture in
            SlicingSession.ThumbnailSpecification.Format(rawValue: picture.format).map {
                SlicingSession.ThumbnailSpecification(width: picture.width, height: picture.height, format: $0)
            }
        }
        return known?.isEmpty == true && listed?.isEmpty == false ? nil : known
    }
}

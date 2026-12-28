// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A slicer engine an app can slice with: OrcaSlicer, PrusaSlicer, or any other engine
/// that implements SlicerKit's engine ABI.
///
/// Apps get engines from engine packages (`OrcaSlicerEngine()` from SlicerKitOrca) and
/// check ``availability`` before use. An engine package's adapter wraps a ``NativeEngine``
/// and forwards to it.
public protocol SlicingEngine: Sendable {
    /// Identity, version, license, and capabilities.
    var descriptor: EngineDescriptor { get }
    /// Whether the engine can be used in this process, and why not.
    var availability: EngineAvailability { get }
    /// The native engine that does the work. Engine packages return the ``NativeEngine``
    /// they wrap; ``SlicingSession`` drives it through the ABI.
    var nativeEngine: NativeEngine { get }
    /// The engine's settings, from its own option registry.
    var settingsSchema: SettingsSchema { get async throws }
    /// The profiles that come with the engine package.
    var bundledProfiles: ProfileLibrary { get async throws }
    /// The profiles in `folder`, in the engine's own format.
    func profiles(contentsOf folder: URL) async throws -> ProfileLibrary
}

extension SlicingEngine {
    public var settingsSchema: SettingsSchema {
        get async throws { try await nativeEngine.settingsSchema }
    }

    public var bundledProfiles: ProfileLibrary {
        get async throws { try await nativeEngine.loadProfiles(folder: nil) }
    }

    public func profiles(contentsOf folder: URL) async throws -> ProfileLibrary {
        try await nativeEngine.loadProfiles(folder: folder)
    }
}

/// Who an engine is: what `info_json` reports.
///
/// Every ``GCodeFile`` records the descriptor of the engine that produced it, so a file
/// can always be traced to an engine version and binary revision.
public struct EngineDescriptor: Sendable, Hashable, Codable {
    /// The upstream project an engine's binary is built from.
    public struct Upstream: Sendable, Hashable, Codable {
        /// GitHub `owner/name`, for example `"OrcaSlicer/OrcaSlicer"`.
        public var repository: String?
        public var tag: String?
        public var commit: String?

        public init(repository: String?, tag: String?, commit: String?) {
            self.repository = repository
            self.tag = tag
            self.commit = commit
        }

        enum CodingKeys: String, CodingKey {
            case repository = "repo", tag, commit
        }
    }

    /// Lowercase identifier, for example `"orcaslicer"`.
    public var id: String
    /// Display name, for example `"OrcaSlicer"`.
    public var name: String
    /// The engine's own version, for example `"2.5.3"`.
    public var version: String
    /// The engine binary's revision. It counts the builds of the binary, so G-code files with
    /// the same version and revision came from the same binary.
    public var revision: Int
    /// SPDX license identifier, for example `"AGPL-3.0-only"`.
    public var license: String
    public var upstream: Upstream?
    /// The engine's profile format, for example `"orca-json"`.
    public var profileFormat: String?
    public var capabilities: Set<EngineCapability>

    /// Whether this is a beta or another early version: its ``version`` has a part after the
    /// number, as in `"3.0.0-beta1"`. Tell people before they slice with it.
    public var isPrerelease: Bool {
        // What follows a "+" is build metadata (Semantic Versioning, items 9 and 10).
        version.prefix { $0 != "+" }.contains("-")
    }

    public init(id: String, name: String, version: String, revision: Int, license: String,
                upstream: Upstream? = nil, profileFormat: String? = nil,
                capabilities: Set<EngineCapability>) {
        self.id = id
        self.name = name
        self.version = version
        self.revision = revision
        self.license = license
        self.upstream = upstream
        self.profileFormat = profileFormat
        self.capabilities = capabilities
    }

    /// Coding keys match `info_json` (abi/schemas/info.schema.json).
    enum CodingKeys: String, CodingKey {
        case id, name, version, revision, license, upstream
        case profileFormat = "profile_format"
        case capabilities
    }
}

/// Something an engine may or may not support. Apps hide what an engine lacks.
///
/// The names are SlicerKit's (docs/engines.md › Capabilities); engines never invent their own.
public struct EngineCapability: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let cancel = EngineCapability(rawValue: "cancel")
    public static let estimate = EngineCapability(rawValue: "estimate")
    public static let progress = EngineCapability(rawValue: "progress")
    public static let meshInput = EngineCapability(rawValue: "mesh_input")
    public static let stlInput = EngineCapability(rawValue: "input:stl")
    public static let threeMFInput = EngineCapability(rawValue: "input:3mf")
    public static let objInput = EngineCapability(rawValue: "input:obj")
    public static let objectLabels = EngineCapability(rawValue: "object_labels")
    public static let thumbnails = EngineCapability(rawValue: "thumbnails")
    public static let treeSupports = EngineCapability(rawValue: "tree_supports")
    public static let organicSupports = EngineCapability(rawValue: "organic_supports")
    public static let arachneWalls = EngineCapability(rawValue: "arachne_walls")
    public static let multiMaterial = EngineCapability(rawValue: "multi_material")
    public static let painting = EngineCapability(rawValue: "painting")
    public static let arrange = EngineCapability(rawValue: "arrange")
    public static let autoOrient = EngineCapability(rawValue: "auto_orient")
    public static let meshRepair = EngineCapability(rawValue: "mesh_repair")
    public static let previewData = EngineCapability(rawValue: "preview_data")
    public static let binaryGCode = EngineCapability(rawValue: "binary_gcode")
}

/// Whether an engine can be used, like Foundation Models' `SystemLanguageModel.availability`.
public enum EngineAvailability: Sendable, Equatable {
    case available
    case unavailable(Reason)

    public enum Reason: Sendable, Equatable {
        /// The engine doesn't implement an ABI version this SlicerKit supports. `engine` is the
        /// major version its table reports, or 0 when it returned no table at all.
        case abiMismatch(engine: UInt32, supported: ClosedRange<UInt32>)
        case missingResources
        /// The engine's `info_json` isn't a valid descriptor document.
        case invalidDescriptor
    }
}

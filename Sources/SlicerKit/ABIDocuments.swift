// SPDX-License-Identifier: MPL-2.0
import Foundation

// The JSON documents that cross the engine ABI (docs/engines.md › Documents at the boundary).
// Their schemas live in abi/schemas/; the keys here must match them.

/// `create`'s options (abi/schemas/create-options.schema.json).
struct CreateOptionsDocument: Codable, Equatable {
    var resourcesDirectory: String
    var temporaryDirectory: String
    var maximumThreadCount: Int
    var logLevel: String

    enum CodingKeys: String, CodingKey {
        case resourcesDirectory = "resources_dir"
        case temporaryDirectory = "temp_dir"
        case maximumThreadCount = "max_threads"
        case logLevel = "log_level"
    }
}

/// `job_create`'s job (abi/schemas/job.schema.json).
struct JobDocument: Codable, Equatable {
    struct Object: Codable, Equatable {
        var name: String
        /// A model file, or
        var path: String?
        /// the name of a mesh passed with job_add_mesh.
        var mesh: String?
        /// Column-major 4x4; left out for the identity.
        var transform: [Double]?
        var copies: Int
    }

    struct Outputs: Codable, Equatable {
        var gcodePath: String

        enum CodingKeys: String, CodingKey {
            case gcodePath = "gcode_path"
        }
    }

    struct Thumbnail: Codable, Equatable {
        var width: Int
        var height: Int
        var format: String
    }

    struct Options: Codable, Equatable {
        var labelObjects: Bool
        var thumbnails: [Thumbnail]
        var maximumThreadCount: Int

        enum CodingKeys: String, CodingKey {
            case labelObjects = "label_objects"
            case thumbnails
            case maximumThreadCount = "max_threads"
        }
    }

    /// The flattened engine configuration: resolve_profiles' output when the configuration
    /// names profiles, otherwise just its overrides.
    var config: [String: String]
    var objects: [Object]
    var outputs: Outputs
    var options: Options
}

/// `job_result_json` (abi/schemas/job-result.schema.json).
struct JobResultDocument: Codable, Equatable {
    struct Statistics: Codable, Equatable {
        var durationSeconds: Double
        var filamentMillimeters: Double
        var filamentGrams: Double
        var layers: Int

        enum CodingKeys: String, CodingKey {
            case durationSeconds = "duration_s"
            case filamentMillimeters = "filament_mm"
            case filamentGrams = "filament_g"
            case layers
        }
    }

    struct Warning: Codable, Equatable {
        var code: String
        var message: String
        var objects: [String]?
    }

    var gcodePath: String
    var statistics: Statistics
    var warnings: [Warning]
    var resolvedSettingsSHA256: String?
    var previewDataPath: String?

    enum CodingKeys: String, CodingKey {
        case gcodePath = "gcode_path"
        case statistics, warnings
        case resolvedSettingsSHA256 = "resolved_settings_sha256"
        case previewDataPath = "preview_data_path"
    }
}

/// `last_error_json`, ABI 1.1 (abi/schemas/error.schema.json).
struct ErrorDocument: Codable, Equatable {
    var code: String
    var message: String
    var objects: [String]?
    var heightMillimeters: Double?
    var setting: String?

    enum CodingKeys: String, CodingKey {
        case code, message, objects, setting
        case heightMillimeters = "height_mm"
    }
}

/// `job_estimate` (abi/schemas/job-estimate.schema.json).
struct JobEstimateDocument: Codable, Equatable {
    var triangles: Int
    var objects: Int
    var peakBytesEstimate: Int64
    var notes: [String]

    enum CodingKeys: String, CodingKey {
        case triangles, objects, notes
        case peakBytesEstimate = "peak_bytes_estimate"
    }
}

/// `validate_config`'s issues (abi/schemas/config-issues.schema.json).
struct ConfigIssuesDocument: Codable, Equatable {
    struct Issue: Codable, Equatable {
        var key: String?
        var severity: String
        var message: String
    }

    var issues: [Issue]
}

/// `load_profiles`' catalog (abi/schemas/catalog.schema.json).
struct CatalogDocument: Codable, Equatable {
    struct Printer: Codable, Equatable {
        var id: String
        var name: String
        var vendor: String
        var model: String?
        var nozzleDiameter: Double?
        var defaultProcess: String?
        var defaultFilament: String?
        var otherModelNames: [String]?
        var bedOutline: [SIMD2<Double>]?
        var printableHeight: Double?
        var thumbnails: [JobDocument.Thumbnail]?

        enum CodingKeys: String, CodingKey {
            case id, name, vendor, model, thumbnails
            case otherModelNames = "other_model_names"
            case nozzleDiameter = "nozzle_diameter"
            case bedOutline = "bed_outline"
            case printableHeight = "printable_height"
            case defaultProcess = "default_process"
            case defaultFilament = "default_filament"
        }
    }

    struct Profile: Codable, Equatable {
        var id: String
        var name: String
        var vendor: String?
        /// Filaments only.
        var material: String?
        var compatiblePrinters: [String]?

        enum CodingKeys: String, CodingKey {
            case id, name, vendor, material
            case compatiblePrinters = "compatible_printers"
        }
    }

    var printers: [Printer]
    var processes: [Profile]
    var filaments: [Profile]
}

/// `resolve_profiles`' selection (abi/schemas/profile-selection.schema.json).
struct ProfileSelectionDocument: Codable, Equatable {
    var printer: String
    var process: String
    var filaments: [String]
    var overrides: [String: String]
}

enum ABIJSON {
    static func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, from json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}

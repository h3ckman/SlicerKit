// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A JSON value decoded with JSONDecoder, which keeps booleans and numbers apart on every
/// platform (JSONSerialization's NSNumber doesn't).
indirect enum JSONValue: Decodable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    init(json: String) throws {
        self = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    init(contentsOf url: URL) throws {
        self = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { return members[key] }
        return nil
    }
}

/// A small JSON Schema (2020-12) checker for SlicerKit's ABI schemas: no third-party library.
///
/// It understands the keywords those schemas use and fails on any other, so a schema can't
/// quietly use something this checker would ignore. Validation keywords: `type`, `required`,
/// `properties`, `additionalProperties`, `items`, `minItems`, `maxItems`, `enum`, `minimum`,
/// `maximum`, `minLength`, `pattern`, `oneOf`, `$ref` (local `#/$defs/…` only).
///
/// TODO(M1): move into SlicerKitConformance so engine packages validate their documents too.
struct SchemaValidator {
    struct UnsupportedKeyword: Error, CustomStringConvertible {
        var keyword: String
        var description: String { "The schema uses \"\(keyword)\", which SchemaValidator doesn't check." }
    }

    static let annotations: Set<String> = ["$schema", "$id", "$comment", "$defs", "title", "description", "default"]
    static let keywords: Set<String> = ["type", "required", "properties", "additionalProperties", "items", "minItems",
                                        "maxItems", "enum", "minimum", "maximum", "minLength", "pattern", "oneOf", "$ref"]

    let root: JSONValue

    /// Returns every problem found; an empty array means the instance is valid.
    func validate(_ instance: JSONValue) throws -> [String] {
        var problems: [String] = []
        try check(instance, against: root, at: "$", problems: &problems)
        return problems
    }

    private func check(_ instance: JSONValue, against schema: JSONValue, at path: String, problems: inout [String]) throws {
        guard case .object(let rules) = schema else { return }  // `true`-like or annotation-only
        for keyword in rules.keys where !Self.annotations.contains(keyword) && !Self.keywords.contains(keyword) {
            throw UnsupportedKeyword(keyword: keyword)
        }
        if case .string(let reference)? = rules["$ref"] {
            try check(instance, against: resolve(reference), at: path, problems: &problems)
        }
        if let type = rules["type"] {
            let allowed: [String]
            switch type {
            case .string(let name): allowed = [name]
            case .array(let names): allowed = names.compactMap { if case .string(let n) = $0 { n } else { nil } }
            default: allowed = []
            }
            if !allowed.contains(where: { Self.matches(instance, type: $0) }) {
                problems.append("\(path): expected \(allowed.joined(separator: " or ")), found \(Self.typeName(instance))")
                return
            }
        }
        if case .array(let options)? = rules["enum"], !options.contains(instance) {
            problems.append("\(path): \(instance) is not one of the allowed values")
        }
        switch instance {
        case .object(let members):
            if case .array(let required)? = rules["required"] {
                for case .string(let key) in required where members[key] == nil {
                    problems.append("\(path): missing required key \"\(key)\"")
                }
            }
            let properties: [String: JSONValue]
            if case .object(let declared)? = rules["properties"] { properties = declared } else { properties = [:] }
            for (key, value) in members.sorted(by: { $0.key < $1.key }) {
                if let property = properties[key] {
                    try check(value, against: property, at: "\(path).\(key)", problems: &problems)
                } else if let additional = rules["additionalProperties"] {
                    if additional == .bool(false) {
                        problems.append("\(path): unexpected key \"\(key)\"")
                    } else {
                        try check(value, against: additional, at: "\(path).\(key)", problems: &problems)
                    }
                }
            }
        case .array(let items):
            if case .number(let minimum)? = rules["minItems"], Double(items.count) < minimum {
                problems.append("\(path): fewer than \(Int(minimum)) items")
            }
            if case .number(let maximum)? = rules["maxItems"], Double(items.count) > maximum {
                problems.append("\(path): more than \(Int(maximum)) items")
            }
            if let itemSchema = rules["items"] {
                for (index, item) in items.enumerated() {
                    try check(item, against: itemSchema, at: "\(path)[\(index)]", problems: &problems)
                }
            }
        case .number(let number):
            if case .number(let minimum)? = rules["minimum"], number < minimum {
                problems.append("\(path): \(number) is below \(minimum)")
            }
            if case .number(let maximum)? = rules["maximum"], number > maximum {
                problems.append("\(path): \(number) is above \(maximum)")
            }
        case .string(let string):
            if case .number(let minimum)? = rules["minLength"], Double(string.count) < minimum {
                problems.append("\(path): shorter than \(Int(minimum))")
            }
            if case .string(let pattern)? = rules["pattern"], string.range(of: pattern, options: .regularExpression) == nil {
                problems.append("\(path): \"\(string)\" doesn't match \(pattern)")
            }
        default:
            break
        }
        if case .array(let branches)? = rules["oneOf"] {
            var passing = 0
            for branch in branches {
                var branchProblems: [String] = []
                try check(instance, against: branch, at: path, problems: &branchProblems)
                if branchProblems.isEmpty { passing += 1 }
            }
            if passing != 1 {
                problems.append("\(path): matches \(passing) of the oneOf branches, not exactly one")
            }
        }
    }

    private func resolve(_ reference: String) throws -> JSONValue {
        let prefix = "#/$defs/"
        guard reference.hasPrefix(prefix), let target = root["$defs"]?[String(reference.dropFirst(prefix.count))] else {
            throw UnsupportedKeyword(keyword: "$ref \(reference)")
        }
        return target
    }

    private static func matches(_ instance: JSONValue, type: String) -> Bool {
        switch (type, instance) {
        case ("null", .null), ("boolean", .bool), ("number", .number), ("string", .string),
             ("array", .array), ("object", .object):
            return true
        case ("integer", .number(let number)):
            return number.rounded() == number
        default:
            return false
        }
    }

    private static func typeName(_ instance: JSONValue) -> String {
        switch instance {
        case .null: "null"
        case .bool: "boolean"
        case .number: "number"
        case .string: "string"
        case .array: "array"
        case .object: "object"
        }
    }
}

/// The ABI's JSON Schemas (abi/schemas/), bundled with the conformance kit.
enum ABISchemas {
    static var directory: URL {
        Bundle.module.url(forResource: "Schemas", withExtension: nil)
            ?? Bundle.module.bundleURL.appendingPathComponent("Schemas", isDirectory: true)
    }

    static let names = ["info", "create-options", "settings-schema", "catalog", "profile-selection", "config",
                        "config-issues", "job", "job-estimate", "job-result"]

    static func validator(_ name: String) throws -> SchemaValidator {
        SchemaValidator(root: try JSONValue(contentsOf: directory.appendingPathComponent("\(name).schema.json")))
    }

    /// The problems with a document, or one problem if it isn't JSON at all.
    static func problems(_ json: String, against name: String) -> [String] {
        do {
            return try validator(name).validate(JSONValue(json: json))
        } catch {
            return ["\(name): \(error)"]
        }
    }
}

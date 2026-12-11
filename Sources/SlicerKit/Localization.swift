// SPDX-License-Identifier: MPL-2.0
import Foundation

/// User-facing text from the package's string catalog (`Resources/Localizable.xcstrings`).
///
/// Keys are stable identifiers; the English text is both the catalog's source and the
/// fallback where no catalog is bundled (Linux). Placeholders are `%@` (in order) or
/// `%1$@` (by position); arguments are already formatted strings, so this works the same
/// on every platform without `String(format:)`.
enum Localized {
    static func string(_ key: String, default english: String, _ arguments: String...) -> String {
        #if canImport(Darwin)
        let format = Bundle.module.localizedString(forKey: key, value: english, table: nil)
        #else
        let format = english
        #endif
        return substitute(format, arguments)
    }

    static func substitute(_ format: String, _ arguments: [String]) -> String {
        var result = ""
        var next = 0
        var index = format.startIndex
        while index < format.endIndex {
            let character = format[index]
            guard character == "%" else {
                result.append(character)
                index = format.index(after: index)
                continue
            }
            let rest = format[format.index(after: index)...]
            if rest.hasPrefix("@") {
                result += next < arguments.count ? arguments[next] : ""
                next += 1
                index = format.index(index, offsetBy: 2)
            } else if rest.hasPrefix("%") {
                result.append("%")
                index = format.index(index, offsetBy: 2)
            } else if let dollar = rest.firstIndex(of: "$"), let position = Int(rest[..<dollar]),
                      format[format.index(after: dollar)...].hasPrefix("@") {
                result += position >= 1 && position <= arguments.count ? arguments[position - 1] : ""
                index = format.index(dollar, offsetBy: 2)
            } else {
                result.append(character)
                index = format.index(after: index)
            }
        }
        return result
    }

    /// A byte count for people: "1.5 GB".
    static func bytes(_ count: Int64) -> String {
        #if canImport(Darwin)
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .memory)
        #else
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        var value = Double(count)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return unit == 0 ? "\(count) bytes" : String(format: "%.1f", value) + " " + units[unit]
        #endif
    }
}

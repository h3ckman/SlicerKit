// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// PrusaSlicer and the third-party things its engine carries, each with its license text.
///
/// Show them in your app, for example on an acknowledgements screen: an app that ships
/// SlicerKitPrusa has to pass these notices on. They're read from the app's own bundle, so they
/// work offline.
///
/// ```swift
/// for notice in try SlicerKitPrusaLicenses.notices() {
///     print(notice.name, notice.version, notice.license)
///     print(notice.text)
/// }
/// ```
public enum SlicerKitPrusaLicenses {
    /// One thing the engine carries, and the license it comes under.
    public struct Notice: Sendable, Hashable, Identifiable {
        /// A stable name for the thing, such as `openvdb`.
        public let id: String
        /// The name to show, such as "OpenVDB".
        public let name: String
        /// The version the engine is built with: its own, or that of the PrusaSlicer whose sources hold it.
        public let version: String
        /// The license as an SPDX expression, such as `MPL-2.0 AND BSD-3-Clause`.
        public let license: String
        /// Where the source of that version is.
        public let source: URL
        /// The full license text, with the thing's own notice where it has one.
        public let text: String
    }

    /// Why the notices can't be read.
    public enum Error: Swift.Error, Hashable, LocalizedError {
        /// The engine's framework isn't in this build; it exists for iOS, the iOS Simulator and the Mac.
        case engineUnavailable
        /// A license text is missing from the app's bundle, or isn't readable text.
        case missingText(String)

        public var errorDescription: String? {
            switch self {
            case .engineUnavailable:
                String(localized: "PrusaSlicer's engine isn't in this build, so it has no license notices.",
                       bundle: .module, comment: "Error: the license notices were asked for where there's no engine, such as Linux")
            case .missingText(let file):
                String(localized: "The license text \(file) is missing from the app.",
                       bundle: .module, comment: "Error: a license text can't be read; the placeholder is its file")
            }
        }

        public var recoverySuggestion: String? {
            switch self {
            case .engineUnavailable:
                String(localized: "Read the notices on iOS, in the iOS Simulator or on the Mac.",
                       bundle: .module, comment: "How to recover: the license notices were asked for where there's no engine")
            case .missingText:
                String(localized: "Build the app again with SlicerKitPrusa's framework and resources unchanged.",
                       bundle: .module, comment: "How to recover: a license text can't be read")
            }
        }
    }

    /// Every notice, PrusaSlicer's own first and the rest by name.
    ///
    /// Each call reads every text from disk, so keep the result.
    ///
    /// - Throws: ``Error/engineUnavailable`` where there's no engine binary (Linux), and
    ///   ``Error/missingText(_:)`` when a text isn't in the app.
    public static func notices() throws -> [Notice] {
        guard let engine = PrusaEngineBundle.bundle?.resourceURL else { throw Error.engineUnavailable }
        return try LicenseEntry.all.map { entry in
            let texts = try entry.files.map { try text($0, in: engine) }
            guard let source = URL(string: entry.source) else { preconditionFailure("\(entry.source) isn't a URL") }
            return Notice(id: entry.id, name: entry.name, version: entry.version, license: entry.license,
                          source: source, text: texts.joined(separator: separator))
        }
    }

    /// Between the texts of a notice that has several.
    private static let separator = "\n\n" + String(repeating: "-", count: 72) + "\n\n"

    /// A text in the framework's `Licenses/` folder. They're UTF-8, except oneTBB's list of
    /// third-party programs, which is Windows-1252.
    private static func text(_ path: String, in resources: URL) throws -> String {
        let file = resources.appendingPathComponent("Licenses/\(path)")
        guard let text = (try? String(contentsOf: file, encoding: .utf8))
            ?? (try? String(contentsOf: file, encoding: .windowsCP1252))
        else { throw Error.missingText(path) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Error.missingText(path) }
        return trimmed
    }
}

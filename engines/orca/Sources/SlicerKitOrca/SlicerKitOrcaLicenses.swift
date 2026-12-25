// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// OrcaSlicer and the third-party things its engine carries, each with its license text.
///
/// Show them in your app, for example on an acknowledgements screen: an app that ships
/// SlicerKitOrca has to pass these notices on. They're read from the app's own bundle, so they
/// work offline.
///
/// ```swift
/// for notice in try SlicerKitOrcaLicenses.notices() {
///     print(notice.name, notice.version, notice.license)
///     print(notice.text)
/// }
/// ```
public enum SlicerKitOrcaLicenses {
    /// One thing the engine carries, and the license it comes under.
    public struct Notice: Sendable, Hashable, Identifiable {
        /// A stable name for the thing, such as `assimp`: the id of its row in SlicerKit's
        /// `third-party.json`, where it has one.
        public let id: String
        /// The name to show, such as "OpenCV".
        public let name: String
        /// The version the engine is built with: a release, or a repository and commit.
        public let version: String
        /// The license as an SPDX expression, such as `Apache-2.0 AND BSD-3-Clause`.
        public let license: String
        /// Where the source of that version is.
        public let source: URL
        /// The full license text, with the thing's own notice where it has one.
        public let text: String
    }

    /// Why the notices can't be read.
    public enum Error: Swift.Error, Hashable, LocalizedError {
        /// The engine's framework isn't in this build; it exists for iOS and the iOS Simulator.
        case engineUnavailable
        /// A license text is missing from the app's bundle, or isn't readable text.
        case missingText(String)

        public var errorDescription: String? {
            switch self {
            case .engineUnavailable:
                String(localized: "OrcaSlicer's engine isn't in this build, so it has no license notices.",
                       bundle: .module, comment: "Error: the license notices were asked for where there's no engine, such as the Mac")
            case .missingText(let file):
                String(localized: "The license text \(file) is missing from the app.",
                       bundle: .module, comment: "Error: a license text can't be read; the placeholder is its file")
            }
        }

        public var recoverySuggestion: String? {
            switch self {
            case .engineUnavailable:
                String(localized: "Read the notices on iOS or in the iOS Simulator.",
                       bundle: .module, comment: "How to recover: the license notices were asked for where there's no engine")
            case .missingText:
                String(localized: "Build the app again with SlicerKitOrca's framework and resources unchanged.",
                       bundle: .module, comment: "How to recover: a license text can't be read")
            }
        }
    }

    /// Every notice, OrcaSlicer's own first and the rest by name.
    ///
    /// Each call reads every text from disk, so keep the result.
    ///
    /// - Throws: ``Error/engineUnavailable`` where there's no engine binary (the Mac), and
    ///   ``Error/missingText(_:)`` when a text isn't in the app.
    public static func notices() throws -> [Notice] {
        guard let engine = OrcaEngineBundle.bundle?.resourceURL else { throw Error.engineUnavailable }
        guard let package = Bundle.module.resourceURL else { throw Error.missingText("Licenses") }
        return try LicenseEntry.all.map { entry in
            let texts = try entry.files.map { file in
                switch file {
                case .engine(let path): try text(path, in: engine)
                case .package(let path): try text(path, in: package)
                }
            }
            guard let source = URL(string: entry.source) else { preconditionFailure("\(entry.source) isn't a URL") }
            return Notice(id: entry.id, name: entry.name, version: entry.version, license: entry.license,
                          source: source, text: texts.joined(separator: separator))
        }
    }

    /// Between the texts of a notice that has several.
    private static let separator = "\n\n" + String(repeating: "-", count: 72) + "\n\n"

    private static func text(_ path: String, in resources: URL) throws -> String {
        guard let text = try? String(contentsOf: resources.appendingPathComponent("Licenses/\(path)"), encoding: .utf8)
        else { throw Error.missingText(path) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Error.missingText(path) }
        return trimmed
    }
}

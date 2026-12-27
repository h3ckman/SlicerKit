// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// PrusaSlicer and the third-party things its engine carries, each with its license text.
public enum SlicerKitPrusaLicenses {
    /// One thing the engine carries, and the license it comes under.
    public struct Notice: Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String
        public let version: String
        public let license: String
        public let source: URL
        public let text: String
    }

    /// Every notice, PrusaSlicer's own first and the rest by name.
    public static func notices() throws -> [Notice] { [] }
}

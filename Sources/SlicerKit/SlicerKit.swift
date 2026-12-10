// SPDX-License-Identifier: MPL-2.0

// One import covers G-code parsing too, the way MapKit brings Core Location's types.
@_exported import GCodeKit

/// Facts about this build of SlicerKit.
enum SlicerKitInfo {
    /// Recorded in every ``GCodeFile``. TODO(M1): set from the release tag.
    static let version = "0.1.0-dev"
}

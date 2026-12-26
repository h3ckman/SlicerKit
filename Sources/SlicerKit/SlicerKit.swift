// SPDX-License-Identifier: MPL-2.0

// One import covers G-code parsing too, the way MapKit brings Core Location's types.
@_exported import GCodeKit

/// Facts about this build of SlicerKit.
package enum SlicerKitInfo {
    /// The SlicerKit release this source is, or was last released as; recorded in every
    /// ``GCodeFile``. The Release workflow writes it (`scripts/release-version.sh`).
    package static let version = "0.6.0"
}

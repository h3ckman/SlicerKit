// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The engine's framework, which holds the profiles, the data files and most license texts.
enum OrcaEngineBundle {
    /// Nil where there's no engine binary (macOS until its slice is built).
    static var bundle: Bundle? {
        #if canImport(OrcaEngineCore)
        Bundle(identifier: "io.github.h3ckman.slicerkit.OrcaEngineCore")
        #else
        nil
        #endif
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The engine's framework, which holds the profiles and the license texts.
enum PrusaEngineBundle {
    /// Nil where there's no engine binary (Linux).
    static var bundle: Bundle? {
        #if canImport(PrusaEngineCore)
        Bundle(identifier: "io.github.h3ckman.slicerkit.PrusaEngineCore")
        #else
        nil
        #endif
    }
}

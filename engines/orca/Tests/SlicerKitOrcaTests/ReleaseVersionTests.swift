// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKit
import Testing

/// The Release workflow writes one version in two places, in one commit: the source, which every
/// slice records, and engine.lock.json, which names the release's engine binary.
@Suite("The release's version")
struct ReleaseVersionTests {
    @Test("The source names the release engine.lock.json names")
    func sourceMatchesLock() throws {
        struct Lock: Decodable {
            struct Binary: Decodable { let release: String }
            let binary: Binary
        }
        let engine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let lock = try JSONDecoder().decode(Lock.self, from: Data(contentsOf: engine.appendingPathComponent("engine.lock.json")))
        #expect(SlicerKitInfo.version == lock.binary.release)
    }
}

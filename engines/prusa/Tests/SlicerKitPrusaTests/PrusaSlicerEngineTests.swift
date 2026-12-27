// SPDX-License-Identifier: AGPL-3.0-only
//
// PrusaSlicer through SlicerKit, on the real engine binary (scripts/build-engine.sh): the iPhone,
// the simulator and the Mac.
import Foundation
import SlicerKit
import SlicerKitPrusa
import Testing

@Suite("PrusaSlicer's engine")
struct PrusaSlicerEngineTests {
    @Test("It loads, and says who it is")
    func identity() throws {
        struct Lock: Decodable {
            struct Upstream: Decodable { let tag, commit: String }
            struct Binary: Decodable { let revision: Int }
            let upstream: Upstream
            let binary: Binary
        }
        let engine = PrusaSlicerEngine()
        #expect(engine.availability == .available)
        let descriptor = engine.descriptor
        #expect(descriptor.id == "prusaslicer")
        #expect(descriptor.name == "PrusaSlicer")
        #expect(descriptor.license == "AGPL-3.0-only")

        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let lock = try JSONDecoder().decode(Lock.self, from: Data(contentsOf: folder.appendingPathComponent("engine.lock.json")))
        #expect("version_" + descriptor.version == lock.upstream.tag)
        #expect(descriptor.revision == lock.binary.revision)
        #expect(descriptor.upstream == .init(repository: "prusa3d/PrusaSlicer", tag: lock.upstream.tag,
                                             commit: lock.upstream.commit))
    }

    @Test("It's a beta, and says so")
    func beta() {
        #expect(PrusaSlicerEngine().descriptor.isPrerelease)
    }
}

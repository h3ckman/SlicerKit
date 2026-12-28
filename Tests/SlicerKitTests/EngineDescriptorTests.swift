// SPDX-License-Identifier: MPL-2.0
import SlicerKit
import Testing

@Suite("What an engine says about itself")
struct EngineDescriptorTests {
    static func descriptor(version: String) -> EngineDescriptor {
        EngineDescriptor(id: "test", name: "Test", version: version, revision: 1, license: "MPL-2.0", capabilities: [])
    }

    @Test("A version with a part after the number is a prerelease",
          arguments: ["3.0.0-beta1", "3.0.0-alpha11", "2.6.0-rc", "1.0-dev+20261227"])
    func prerelease(version: String) {
        #expect(Self.descriptor(version: version).isPrerelease)
    }

    @Test("A plain number is a release, and so is one with only build metadata",
          arguments: ["2.5.4", "2.9", "2.5.4+build-7", ""])
    func release(version: String) {
        #expect(!Self.descriptor(version: version).isPrerelease)
    }
}

// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKit
@testable import SlicerKitConformance
import Testing

@Suite("Conformance fixtures")
struct FixtureTests {

    @Test("Every fixture is a closed solid facing out, resting on Z = 0", arguments: ConformanceFixture.extended)
    func closedSolid(fixture: ConformanceFixture) {
        for part in fixture.parts {
            let mesh = part.mesh
            // Closed and consistently wound: each edge is used once in each direction.
            var edges: [Edge: Int] = [:]
            for t in 0..<mesh.triangleCount {
                let corners = (0..<3).map { mesh.indices[3 * t + $0] }
                for k in 0..<3 { edges[Edge(from: corners[k], to: corners[(k + 1) % 3]), default: 0] += 1 }
            }
            let unpaired = edges.filter { $0.value != 1 || edges[Edge(from: $0.key.to, to: $0.key.from)] != 1 }
            #expect(unpaired.isEmpty, "\(part.name): \(unpaired.count) edges not shared by exactly two triangles")

            // A positive volume means the triangles face out.
            var volume: Float = 0
            for t in 0..<mesh.triangleCount {
                let a = mesh.vertices[Int(mesh.indices[3 * t])], b = mesh.vertices[Int(mesh.indices[3 * t + 1])]
                let c = mesh.vertices[Int(mesh.indices[3 * t + 2])]
                volume += (a.x * (b.y * c.z - b.z * c.y) - a.y * (b.x * c.z - b.z * c.x) + a.z * (b.x * c.y - b.y * c.x)) / 6
            }
            #expect(volume > 0, "\(part.name): volume \(volume)")
            #expect(mesh.vertices.map(\.z).min() == 0, "\(part.name) doesn't rest on Z = 0")
        }
    }

    @Test("The extended set adds four models to the standard set, with unique ids")
    func extendedSet() {
        let ids = ConformanceFixture.extended.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Array(ids.prefix(ConformanceFixture.standard.count)) == ConformanceFixture.standard.map(\.id))
        #expect(ids.suffix(4) == ["mini_32mm", "vase_twisted_128", "knurl_25x20mm", "wave_spring_36mm"])
    }

    struct Edge: Hashable {
        var from: UInt32
        var to: UInt32
    }
}

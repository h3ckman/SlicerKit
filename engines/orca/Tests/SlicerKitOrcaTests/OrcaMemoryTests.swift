// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
@testable import SlicerKit
import Testing

/// When SlicerKit stops one of OrcaSlicer's slices for the app's memory limit. The simulator has no such
/// limit, so what's left is made up.
extension OrcaSlicerEngineTests {
    /// What the app may still use: 1,500 MB until OrcaSlicer has reported 70% for the first object, and 800 MB
    /// soon after, as if the second object's supports had taken the rest.
    private final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var progress: Progress?
        private var readsSinceSupports = 0

        func follow(_ progress: Progress) { lock.withLock { self.progress = progress } }

        func read() -> Int64? {
            lock.withLock {
                if let progress, progress.completedUnitCount >= 700 { readsSinceSupports += 1 }
                return (readsSinceSupports > 6 ? 800 : 1500) << 20
            }
        }

        /// Whether it was asked long enough after 70% to matter.
        var wentDown: Bool { lock.withLock { readsSinceSupports > 6 } }
    }

    /// A flat top on a thin leg, which needs supports all around it.
    private func table() -> Plate.Mesh {
        func box(_ from: SIMD3<Float>, _ to: SIMD3<Float>) -> Plate.Mesh {
            var box = Plate.Mesh.cube(size: 1)
            box.vertices = box.vertices.map { from + $0 * (to - from) }
            return box
        }
        let leg = box([25, 25, 0], [35, 35, 41]), top = box([0, 0, 40], [60, 60, 44])
        return Plate.Mesh(vertices: leg.vertices + top.vertices,
                          indices: leg.indices + top.indices.map { $0 + UInt32(leg.vertices.count) })
    }

    @Test("What tree supports take isn't counted as G-code")
    func treeSupportsOnTwoObjects() async throws {
        var configuration = try await configuration()
        configuration.common[.supports] = .choice("tree")
        let memory = Memory()
        let plate = Plate(models: [Plate.Model(mesh: table(), name: "One"), Plate.Model(mesh: table(), name: "Two")])
        let session = try SlicingSession(engine: engine, plate: plate, configuration: configuration,
                                         memoryReading: { memory.read() })
        memory.follow(session.progress)
        try session.process(requests: [.gcode(to: try folder().appendingPathComponent("tables.gcode"))])
        for try await output in session.outputs {
            switch output {
            case .requestError(_, let error): Issue.record(error)
            case .processingCancelled: Issue.record("cancelled with 800 MB left")
            case .processingComplete: break
            default: continue
            }
            break
        }
        #expect(memory.wentDown)
    }
}

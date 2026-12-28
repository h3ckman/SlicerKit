// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
@testable import SlicerKit
import Testing

/// When SlicerKit stops one of OrcaSlicer's slices for the app's memory limit. The simulator has no such
/// limit, so what's left is made up.
extension OrcaSlicerEngineTests {
    /// What the app may still use: 1,500 MB, and 800 MB from OrcaSlicer's second report between 70% and 80%,
    /// as if the second object's supports had taken the rest.
    private final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var megabytes: Int64 = 1500
        private var readCount = 0, reportCount = 0

        func read() -> Int64? {
            lock.withLock {
                readCount += 1
                return megabytes << 20
            }
        }

        /// Takes a report on OrcaSlicer's thread, and holds it until the watch has seen both amounts,
        /// however fast OrcaSlicer is.
        func report(_ progress: Progress) {
            guard (700..<800).contains(progress.completedUnitCount) else { return }
            let isSecond = lock.withLock { reportCount += 1; return reportCount == 2 }
            guard isSecond else { return }
            waitForReads(3)
            lock.withLock { megabytes = 800 }
            waitForReads(10)
        }

        private func waitForReads(_ count: Int) {
            let last = lock.withLock { readCount } + count, deadline = Date(timeIntervalSinceNow: 10)
            while lock.withLock({ readCount }) < last, Date() < deadline { usleep(1000) }
        }

        var wentDown: Bool { lock.withLock { megabytes == 800 } }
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
        let reports = session.progress.observe(\.completedUnitCount) { progress, _ in memory.report(progress) }
        defer { reports.invalidate() }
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

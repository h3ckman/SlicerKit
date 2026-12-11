// SPDX-License-Identifier: MPL-2.0
//
// Writes the conformance kit's fixtures as binary STL files, one folder per fixture, so
// tools outside Swift (a desktop slicer's command line, another engine's benchmark) slice
// the same models: swift run conformance-fixtures <folder>
import Foundation
import SlicerKitConformance

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 1, let path = arguments.first else {
    FileHandle.standardError.write(Data("usage: conformance-fixtures <folder>\n".utf8))
    exit(2)
}
let root = URL(fileURLWithPath: path, isDirectory: true)
for fixture in ConformanceFixture.standard {
    let folder = root.appendingPathComponent(fixture.id, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let plate = try fixture.plate(writingFilesTo: folder)
    print("\(fixture.id): \(plate.models.count) model(s), \(fixture.triangleCount) triangles")
}

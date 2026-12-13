// SPDX-License-Identifier: MPL-2.0
import Foundation
import SlicerKit

/// The models every engine slices in the conformance kit, generated rather than stored so
/// the kit carries no files: millimeters, Z up, resting on Z = 0.
public struct ConformanceFixture: Sendable, Hashable, Identifiable {
    /// A stable name, used in reports and on the scoreboard, such as `"cube_20mm"`.
    public var id: String
    /// The models and where they sit, relative to the first one.
    public var parts: [Part]

    public struct Part: Sendable, Hashable {
        public var name: String
        public var mesh: Plate.Mesh
        public var translation: SIMD3<Float>
        public var copies: Int

        public init(name: String, mesh: Plate.Mesh, translation: SIMD3<Float> = .zero, copies: Int = 1) {
            self.name = name
            self.mesh = mesh
            self.translation = translation
            self.copies = copies
        }
    }

    public init(id: String, parts: [Part]) {
        self.id = id
        self.parts = parts
    }

    /// Triangles on the plate, each part counted once.
    public var triangleCount: Int { parts.reduce(0) { $0 + $1.mesh.triangleCount } }

    /// A 20 mm calibration cube.
    public static let cube = ConformanceFixture(id: "cube_20mm", parts: [Part(name: "cube_20mm", mesh: .cube(size: 20))])
    /// A 30 mm icosahedron (a twenty-sided die) resting on a face: sloped walls and overhangs.
    public static let d20 = ConformanceFixture(id: "d20_30mm", parts: [Part(name: "d20_30mm", mesh: icosahedron(diameter: 30))])
    /// A 20 mm by 30 mm cylinder of 96 sides: curves.
    public static let cylinder = ConformanceFixture(id: "cylinder_20x30mm",
                                                    parts: [Part(name: "cylinder_20x30mm", mesh: cylinder(diameter: 20, height: 30, sides: 96))])
    /// Four 10 mm cubes, as four objects: a multi-object plate.
    public static let fourCubes = ConformanceFixture(id: "plate_4x_cube_10mm", parts: [
        Part(name: "cube_a", mesh: .cube(size: 10), translation: [-15, -15, 0]),
        Part(name: "cube_b", mesh: .cube(size: 10), translation: [15, -15, 0]),
        Part(name: "cube_c", mesh: .cube(size: 10), translation: [-15, 15, 0]),
        Part(name: "cube_d", mesh: .cube(size: 10), translation: [15, 15, 0]),
    ])

    /// A 90 mm vase, solid, whose cross-section is an eight-lobed star that bulges and turns a
    /// sixth of a turn as it rises: 61 rings of `segments` points, closed by a fan at the base
    /// and the rim. A smooth, many-sided outline (h3ckman/SlicerKit#66).
    public static func twistedVase(segments: Int = 128) -> ConformanceFixture {
        let id = "vase_twisted_\(segments)"
        return ConformanceFixture(id: id, parts: [Part(name: id, mesh: twistedVaseMesh(rings: 61, segments: segments))])
    }

    /// A 32 mm figure on a 25 mm round base, turned like a chess piece: a robe with five
    /// folds, shoulders, a neck and a head, none overhanging more than 45°. Small curved
    /// detail for fine layers.
    public static let mini = ConformanceFixture(id: "mini_32mm", parts: [Part(name: "mini_32mm", mesh: miniMesh())])

    /// A 25 mm by 20 mm cylinder knurled all round: 40 ridges 0.6 mm deep that cross in
    /// diamonds every 4 mm of height. Fine surface texture.
    public static let knurledCylinder = ConformanceFixture(id: "knurl_25x20mm",
                                                           parts: [Part(name: "knurl_25x20mm", mesh: knurledCylinderMesh())])

    /// A 36 mm wave spring 6 mm tall: a closed band 0.8 mm thick (measured along the radius)
    /// that waves in and out six times. A thin part meant to flex.
    public static let waveSpring = ConformanceFixture(id: "wave_spring_36mm", parts: [Part(name: "wave_spring_36mm", mesh: waveSpringMesh())])

    /// The fixtures every engine slices.
    public static let standard: [ConformanceFixture] = [.cube, .d20, .cylinder, .fourCubes]

    /// ``standard`` and models that exercise particular parts of a slicer: fine detail
    /// (``mini``), a smooth outline for spiral vase mode (``twistedVase(segments:)`` at 128),
    /// surface texture (``knurledCylinder``) and thin walls (``waveSpring``). Engines'
    /// golden tests slice these with the profiles each model calls for.
    public static let extended: [ConformanceFixture] = standard + [.mini, .twistedVase(segments: 128), .knurledCylinder, .waveSpring]

    /// Writes each part as a binary STL in `folder` and returns a plate of those files.
    public func plate(writingFilesTo folder: URL) throws -> Plate {
        Plate(models: try parts.map { part in
            let url = folder.appendingPathComponent("\(part.name).stl")
            try STL.binary(part.mesh, name: part.name).write(to: url)
            return Plate.Model(url: url, name: part.name, copies: part.copies,
                               transform: part.translation == .zero ? .identity : .init(translation: part.translation))
        })
    }

    /// The same plate with the meshes in memory.
    public var meshPlate: Plate {
        Plate(models: parts.map { part in
            Plate.Model(mesh: part.mesh, name: part.name, copies: part.copies,
                        transform: part.translation == .zero ? .identity : .init(translation: part.translation))
        })
    }

    /// The plate with each mesh in memory the way many apps' STL importers give it: three
    /// vertices per triangle, none shared, centered on its own bounds and placed by its
    /// transform. Engines join the vertices themselves (`job_add_mesh` in `sk_engine.h`).
    public var soupPlate: Plate {
        Plate(models: parts.map { part in
            let corners = part.mesh.indices.map { part.mesh.vertices[Int($0)] }
            let low = corners.reduce(SIMD3<Float>(repeating: .infinity)) { pointwiseMin($0, $1) }
            let high = corners.reduce(SIMD3<Float>(repeating: -.infinity)) { pointwiseMax($0, $1) }
            let center = (low + high) / 2
            let mesh = Plate.Mesh(vertices: corners.map { $0 - center }, indices: Array(0..<UInt32(corners.count)))
            return Plate.Model(mesh: mesh, name: part.name, copies: part.copies,
                               transform: .init(translation: part.translation + [0, 0, center.z]))
        })
    }

    // MARK: Meshes

    static func cylinder(diameter: Float, height: Float, sides: Int) -> Plate.Mesh {
        let r = diameter / 2
        var vertices: [SIMD3<Float>] = [[r, r, 0], [r, r, height]]
        for i in 0..<sides {
            let angle = Float(i) / Float(sides) * 2 * .pi
            let x = r + r * cos(angle), y = r + r * sin(angle)
            vertices.append([x, y, 0])
            vertices.append([x, y, height])
        }
        var indices: [UInt32] = []
        for i in 0..<sides {
            let j = (i + 1) % sides
            let b0 = UInt32(2 + 2 * i), t0 = b0 + 1, b1 = UInt32(2 + 2 * j), t1 = b1 + 1
            indices += [0, b1, b0]          // bottom, facing down
            indices += [1, t0, t1]          // top, facing up
            indices += [b0, b1, t1, b0, t1, t0]
        }
        return Plate.Mesh(vertices: vertices, indices: indices)
    }

    static func twistedVaseMesh(rings: Int, segments: Int, height: Double = 90) -> Plate.Mesh {
        func radius(_ angle: Double, _ z: Double) -> Double {
            let t = z / height
            let base = 22 + 10 * sin(.pi * (0.15 + 0.95 * t))
            return base * (1 + 0.085 * cos(8 * (angle - t * 2 * .pi / 6)))
        }
        // The outline is centered on (r, r) so the model sits in the positive quadrant.
        return stackedRings(center: [36, 36], segments: segments, levels: (0..<rings).map { ring in
            let z = Double(ring) / Double(rings - 1) * height
            return (z, { radius($0, z) })
        })
    }

    static func miniMesh(segments: Int = 120) -> Plate.Mesh {
        // The outline from the base's rim up to the top of the head: (radius, height) in mm.
        // The step at 2.4 mm is the base's top; the robe folds between the base and the waist.
        let outline: [(r: Double, z: Double)] = [
            (12.5, 0), (12.5, 2.4), (8, 2.4), (7.6, 6), (7, 12), (6.2, 16), (6, 18), (7.5, 21), (6.5, 22.6),
            (5, 23.5), (2.6, 24.5), (2.6, 25.5), (4, 27), (4.4, 28.5), (4, 30), (3, 31.2), (1.5, 31.8),
        ]
        return stackedRings(center: [12.5, 12.5], segments: segments, levels: outline.map { point in
            let folds = point.z > 2.4 && point.z < 18 ? 0.05 * sin(.pi * (point.z - 2.4) / 15.6) : 0
            return (point.z, { point.r * (1 + folds * cos(5 * $0)) })
        })
    }

    static func knurledCylinderMesh(segments: Int = 320, height: Double = 20) -> Plate.Mesh {
        let rings = Int(height / 0.25) + 1
        return stackedRings(center: [12.8, 12.8], segments: segments, levels: (0..<rings).map { ring in
            let z = Double(ring) / Double(rings - 1) * height
            return (z, { 12.5 + 0.3 * sin(40 * $0) * cos(2 * .pi * z / 4) })
        })
    }

    static func waveSpringMesh(segments: Int = 360, height: Float = 6) -> Plate.Mesh {
        let center = 18.0
        func loop(_ offset: Double) -> [SIMD2<Float>] {
            (0..<segments).map { i in
                let angle = Double(i) / Double(segments) * 2 * .pi
                let r = 16 + 1.5 * sin(6 * angle) + offset
                return [Float(center + r * cos(angle)), Float(center + r * sin(angle))]
            }
        }
        let outer = loop(0.4), inner = loop(-0.4), n = UInt32(segments)
        // Outer bottom, outer top, inner bottom, inner top: `segments` vertices each.
        var vertices: [SIMD3<Float>] = []
        for (points, z) in [(outer, 0), (outer, height), (inner, 0), (inner, height)] {
            vertices += points.map { [$0.x, $0.y, z] }
        }
        var indices: [UInt32] = []
        for i in 0..<n {
            let j = (i + 1) % n
            let (ob0, ob1, ot0, ot1) = (i, j, n + i, n + j)
            let (ib0, ib1, it0, it1) = (2 * n + i, 2 * n + j, 3 * n + i, 3 * n + j)
            indices += [ob0, ob1, ot1, ob0, ot1, ot0]   // outside, facing out
            indices += [ib0, it1, ib1, ib0, it0, it1]   // inside, facing the axis
            indices += [ot0, ot1, it1, ot0, it1, it0]   // top, facing up
            indices += [ob0, ib1, ob1, ob0, ib0, ib1]   // bottom, facing down
        }
        return Plate.Mesh(vertices: vertices, indices: indices)
    }

    /// A closed solid from horizontal outlines stacked bottom to top: each level is a height
    /// and a radius for each angle around `center`, sampled at `segments` angles. Neighboring
    /// levels are joined by quads, and the lowest and highest are closed by a fan to their
    /// center. Vertices: the bottom center, the top center, then each level's ring.
    static func stackedRings(center: SIMD2<Double>, segments: Int,
                             levels: [(z: Double, radius: (Double) -> Double)]) -> Plate.Mesh {
        let bottom = levels[0].z, top = levels[levels.count - 1].z
        var vertices: [SIMD3<Float>] = [[Float(center.x), Float(center.y), Float(bottom)],
                                        [Float(center.x), Float(center.y), Float(top)]]
        for level in levels {
            for i in 0..<segments {
                let angle = Double(i) / Double(segments) * 2 * .pi
                let r = level.radius(angle)
                vertices.append([Float(center.x + r * cos(angle)), Float(center.y + r * sin(angle)), Float(level.z)])
            }
        }
        func index(_ i: Int, _ ring: Int) -> UInt32 { UInt32(2 + ring * segments + i % segments) }
        var indices: [UInt32] = []
        for ring in 0..<(levels.count - 1) {
            for i in 0..<segments {
                let a = index(i, ring), b = index(i + 1, ring), c = index(i + 1, ring + 1), d = index(i, ring + 1)
                indices += [a, b, c, a, c, d]
            }
        }
        for i in 0..<segments {
            indices += [0, index(i + 1, 0), index(i, 0)]                                  // base, facing down
            indices += [1, index(i, levels.count - 1), index(i + 1, levels.count - 1)]    // top, facing up
        }
        return Plate.Mesh(vertices: vertices, indices: indices)
    }

    static func icosahedron(diameter: Float) -> Plate.Mesh {
        let p = (1 + Float(5).squareRoot()) / 2
        var vertices: [SIMD3<Float>] = [
            [-1, p, 0], [1, p, 0], [-1, -p, 0], [1, -p, 0], [0, -1, p], [0, 1, p],
            [0, -1, -p], [0, 1, -p], [p, 0, -1], [p, 0, 1], [-p, 0, -1], [-p, 0, 1],
        ]
        let faces: [UInt32] = [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2,
                               10, 7, 6, 7, 1, 8, 3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5,
                               2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
        // Rest on the first face: turn its outward normal to point straight down.
        let (a, b, c) = (vertices[Int(faces[0])], vertices[Int(faces[1])], vertices[Int(faces[2])])
        let normal = normalize(cross(b - a, c - a))
        let down: SIMD3<Float> = [0, 0, -1]
        let axis = cross(normal, down)
        let sine = length(axis), cosine = dot(normal, down)
        if sine > 1e-6 {
            let k = axis / sine
            vertices = vertices.map { v in
                v * cosine + cross(k, v) * sine + k * dot(k, v) * (1 - cosine)
            }
        }
        let radius = length(vertices[0])
        let scale = diameter / 2 / radius
        vertices = vertices.map { $0 * scale }
        let minimum = vertices.reduce(SIMD3<Float>(repeating: .infinity)) { pointwiseMin($0, $1) }
        vertices = vertices.map { $0 - minimum }
        return Plate.Mesh(vertices: vertices, indices: faces)
    }

    private static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        [a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x]
    }

    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
    private static func length(_ a: SIMD3<Float>) -> Float { dot(a, a).squareRoot() }
    private static func normalize(_ a: SIMD3<Float>) -> SIMD3<Float> { a / length(a) }
}

/// STL files from meshes.
enum STL {
    /// A binary STL: an 80-byte header, a little-endian triangle count, then 50 bytes per
    /// triangle (normal, three vertices, a zero attribute).
    static func binary(_ mesh: Plate.Mesh, name: String) -> Data {
        var data = Data(count: 80)
        let header = Array("SlicerKit conformance fixture \(name)".utf8.prefix(80))
        data.replaceSubrange(0..<header.count, with: header)
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append(_ value: Float) { append(value.bitPattern) }
        append(UInt32(mesh.triangleCount))
        for t in 0..<mesh.triangleCount {
            let a = mesh.vertices[Int(mesh.indices[3 * t])]
            let b = mesh.vertices[Int(mesh.indices[3 * t + 1])]
            let c = mesh.vertices[Int(mesh.indices[3 * t + 2])]
            let u = b - a, v = c - a
            var n: SIMD3<Float> = [u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x]
            let magnitude = (n * n).sum().squareRoot()
            if magnitude > 0 { n /= magnitude }
            for vector in [n, a, b, c] {
                append(vector.x)
                append(vector.y)
                append(vector.z)
            }
            data.append(contentsOf: [0, 0])
        }
        return data
    }
}

/// Wavefront OBJ files from meshes: vertices, then faces with 1-based indices.
enum OBJ {
    static func text(_ mesh: Plate.Mesh, name: String) -> Data {
        var text = "# SlicerKit conformance fixture \(name)\no \(name)\n"
        for vertex in mesh.vertices { text += "v \(vertex.x) \(vertex.y) \(vertex.z)\n" }
        for t in 0..<mesh.triangleCount {
            text += "f \(mesh.indices[3 * t] + 1) \(mesh.indices[3 * t + 1] + 1) \(mesh.indices[3 * t + 2] + 1)\n"
        }
        return Data(text.utf8)
    }
}

/// 3MF files from meshes: a ZIP package (stored, not compressed) with the content types,
/// the relationship to the model part, and one object in millimeters.
enum ThreeMF {
    static func archive(_ mesh: Plate.Mesh, name: String) -> Data {
        var model = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
         <resources>
          <object id="1" type="model" name="\(name)">
           <mesh>
            <vertices>

        """
        for vertex in mesh.vertices { model += "     <vertex x=\"\(vertex.x)\" y=\"\(vertex.y)\" z=\"\(vertex.z)\"/>\n" }
        model += "    </vertices>\n    <triangles>\n"
        for t in 0..<mesh.triangleCount {
            model += "     <triangle v1=\"\(mesh.indices[3 * t])\" v2=\"\(mesh.indices[3 * t + 1])\" v3=\"\(mesh.indices[3 * t + 2])\"/>\n"
        }
        model += "    </triangles>\n   </mesh>\n  </object>\n </resources>\n <build>\n  <item objectid=\"1\"/>\n </build>\n</model>\n"
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
         <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
         <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
        </Types>

        """
        let relationships = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
         <Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
        </Relationships>

        """
        return ZIP.stored([("[Content_Types].xml", Data(contentTypes.utf8)), ("_rels/.rels", Data(relationships.utf8)),
                           ("3D/3dmodel.model", Data(model.utf8))])
    }
}

/// ZIP archives whose entries are stored as they are (method 0), enough for a 3MF package.
enum ZIP {
    static func stored(_ entries: [(name: String, data: Data)]) -> Data {
        var archive = Data(), directory = Data()
        func append16(_ value: Int, to data: inout Data) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        func append32(_ value: UInt32, to data: inout Data) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let date = 0x21  // 1980-01-01, the earliest a ZIP can say
        for (name, data) in entries {
            let offset = UInt32(archive.count), crc = crc32(data), size = UInt32(data.count)
            let nameBytes = Data(name.utf8)
            append32(0x0403_4b50, to: &archive)
            for value in [20, 0, 0, 0, date] { append16(value, to: &archive) }
            for value in [crc, size, size] { append32(value, to: &archive) }
            append16(nameBytes.count, to: &archive)
            append16(0, to: &archive)
            archive.append(nameBytes)
            archive.append(data)

            append32(0x0201_4b50, to: &directory)
            for value in [20, 20, 0, 0, 0, date] { append16(value, to: &directory) }
            for value in [crc, size, size] { append32(value, to: &directory) }
            for value in [nameBytes.count, 0, 0, 0, 0] { append16(value, to: &directory) }
            append32(0, to: &directory)
            append32(offset, to: &directory)
            directory.append(nameBytes)
        }
        let directoryOffset = UInt32(archive.count)
        archive.append(directory)
        append32(0x0605_4b50, to: &archive)
        for value in [0, 0, entries.count, entries.count] { append16(value, to: &archive) }
        append32(UInt32(directory.count), to: &archive)
        append32(directoryOffset, to: &archive)
        append16(0, to: &archive)
        return archive
    }

    /// CRC-32 as ZIP uses it (the IEEE polynomial, reflected).
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
}

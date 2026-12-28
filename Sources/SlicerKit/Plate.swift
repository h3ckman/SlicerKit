// SPDX-License-Identifier: MPL-2.0
import Foundation
#if canImport(simd)
import simd
#endif

/// The models to slice together, in millimeters with Z up.
///
/// A model is a file the engine reads (STL, 3MF, or OBJ, as its capabilities allow) or a
/// mesh in memory, such as one an app built or repaired; either can be moved with a
/// transform and printed several times.
///
/// ```swift
/// let plate = Plate(models: [
///     Plate.Model(url: bracketURL, copies: 4),
///     Plate.Model(mesh: scan, name: "Scan", transform: .init(translation: [40, 0, 0])),
/// ])
/// ```
public struct Plate: Sendable, Hashable {
    /// One model on the plate.
    public struct Model: Sendable, Hashable {
        /// Where a model's geometry comes from.
        public enum Source: Sendable, Hashable {
            /// A model file the engine reads.
            case file(URL)
            /// A mesh in memory (capability ``EngineCapability/meshInput``).
            case mesh(Mesh)
        }

        public var source: Source
        /// The object's name in the G-code (object labels) and in warnings and errors. The G-code has
        /// it on one line, with spaces for line breaks and other control characters. A name with
        /// nothing to read becomes "Object" and the model's number there, and a changed name that
        /// another model has gets a number: "Bracket (2)". Warnings and errors list the name as you set it.
        public var name: String
        /// How many instances to print. Engines slice copies once and place instances.
        public var copies: Int
        /// Moves the model on the plate, in millimeters, relative to the center of the bed:
        /// a model with a translation of zero sits as authored around the bed's center.
        /// A model left at ``Transform/identity`` is placed by the engine.
        public var transform: Transform

        /// A model file.
        public init(url: URL, name: String? = nil, copies: Int = 1, transform: Transform = .identity) {
            self.source = .file(url)
            self.name = name ?? url.deletingPathExtension().lastPathComponent
            self.copies = copies
            self.transform = transform
        }

        /// A mesh in memory.
        public init(mesh: Mesh, name: String, copies: Int = 1, transform: Transform = .identity) {
            self.source = .mesh(mesh)
            self.name = name
            self.copies = copies
            self.transform = transform
        }

        /// The model file, for a model read from one.
        public var url: URL? {
            if case .file(let url) = source { return url }
            return nil
        }
    }

    /// A triangle mesh in millimeters, Z up.
    public struct Mesh: Sendable, Hashable {
        public var vertices: [SIMD3<Float>]
        /// Three indices into `vertices` per triangle, counter-clockwise seen from outside.
        public var indices: [UInt32]

        public init(vertices: [SIMD3<Float>], indices: [UInt32]) {
            self.vertices = vertices
            self.indices = indices
        }

        public var triangleCount: Int { indices.count / 3 }

        /// A cube with one corner at the origin, for tests and samples.
        public static func cube(size: Float) -> Mesh {
            let s = size
            let vertices: [SIMD3<Float>] = [[0, 0, 0], [s, 0, 0], [s, s, 0], [0, s, 0],
                                            [0, 0, s], [s, 0, s], [s, s, s], [0, s, s]]
            let indices: [UInt32] = [0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
                                     1, 2, 6, 1, 6, 5, 2, 3, 7, 2, 7, 6, 3, 0, 4, 3, 4, 7]
            return Mesh(vertices: vertices, indices: indices)
        }
    }

    /// An affine transform in millimeters: a 4×4 matrix, column-major (simd's order).
    public struct Transform: Sendable, Hashable {
        /// The 16 elements, column by column; the translation is elements 12, 13, and 14.
        public var columns: SIMD16<Float>

        public init(columns: SIMD16<Float>) {
            self.columns = columns
        }

        public static let identity = Transform(columns: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])

        /// A move by `translation` millimeters.
        public init(translation: SIMD3<Float>) {
            var columns = Transform.identity.columns
            columns[12] = translation.x
            columns[13] = translation.y
            columns[14] = translation.z
            self.columns = columns
        }

        /// A rotation about the Z axis (counter-clockwise seen from above), then a move.
        public init(rotationAboutZ radians: Float, translation: SIMD3<Float> = .zero) {
            let c = cos(radians), s = sin(radians)
            self.columns = [c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, translation.x, translation.y, translation.z, 1]
        }

        /// A scale about the origin, per axis.
        public init(scale: SIMD3<Float>) {
            self.columns = [scale.x, 0, 0, 0, 0, scale.y, 0, 0, 0, 0, scale.z, 0, 0, 0, 0, 1]
        }

        #if canImport(simd)
        /// A transform from a simd matrix.
        public init(_ matrix: simd_float4x4) {
            let (a, b, c, d) = matrix.columns
            self.columns = [a.x, a.y, a.z, a.w, b.x, b.y, b.z, b.w, c.x, c.y, c.z, c.w, d.x, d.y, d.z, d.w]
        }
        #endif

        var elements: [Float] { (0..<16).map { columns[$0] } }
    }

    public var models: [Model]

    public init(models: [Model]) {
        self.models = models
    }

    /// A plate with one copy of each model file.
    public init(modelsAt urls: [URL]) {
        self.init(models: urls.map { Model(url: $0) })
    }
}

extension Plate {
    /// The models' names as the engine gets them: each on one line, because engines write them into
    /// the G-code, where a line break would start a command. A name with nothing left to read
    /// becomes "Object" and the model's number, since an engine may take a file's name for an empty one.
    ///
    /// A name that needs no change stays as it is. A changed one is unlike all the others, so what
    /// the engine says about it leads back to its model. Except that an engine numbers the objects of a
    /// file itself: the second one in "part" is "part 2", which another model may be called too.
    var engineNames: [String] {
        let readable = models.enumerated().map { index, model in
            let name = Self.oneLine(model.name)
            let isBlank = name.unicodeScalars.allSatisfy {
                $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint      // zero-width characters
            }
            return isBlank ? "Object \(index + 1)" : name
        }
        var taken = Set(zip(models, readable).filter { $0.name == $1 }.map(\.1))
        return zip(models, readable).map { model, name in
            guard model.name != name else { return name }
            var unique = name, number = 2
            while !taken.insert(unique).inserted {
                unique = "\(name) (\(number))"
                number += 1
            }
            return unique
        }
    }

    /// `name` with a space for each control character (the ASCII line breaks and U+0085 are among
    /// them) and for Unicode's line and paragraph separators.
    private static func oneLine(_ name: String) -> String {
        var line = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: line.append(" ")
            default: line.append(scalar)
            }
        }
        return String(line)
    }

    /// The model that the engine calls `engineName`, or the first of those that the app calls the same.
    private func model(named engineName: String) -> Model? {
        zip(models, engineNames).first { $1 == engineName }?.0
    }

    /// An object's name as the app set it, from the name that the engine gives in a warning or an
    /// error. An engine may add a number for each object in a model file ("Plate 2"). A name that
    /// isn't a model's stays as it is.
    func appName(for engineName: String) -> String {
        if let model = model(named: engineName) { return model.name }
        guard let space = engineName.lastIndex(of: " "), Int(engineName[space...].dropFirst()) != nil,
              let model = model(named: String(engineName[..<space])) else { return engineName }
        return model.name + engineName[space...]
    }

    /// The model that an engine's message is about: the one with the longest name in it.
    func model(in message: String) -> Model? {
        engineNames.filter { message.contains($0) }.max { $0.count < $1.count }.flatMap(model(named:))
    }

    /// The model file that an engine's message is about: the one with the longest path in it.
    func file(in message: String) -> URL? {
        models.compactMap(\.url).filter { message.contains($0.path) }.max { $0.path.count < $1.path.count }
    }

    /// The input capability each model needs from an engine.
    var requiredCapabilities: [EngineCapability] {
        models.map { model in
            switch model.source {
            case .mesh:
                return .meshInput
            case .file(let url):
                switch url.pathExtension.lowercased() {
                case "3mf": return .threeMFInput
                case "obj": return .objInput
                default: return .stlInput
                }
            }
        }
    }

    /// Triangles on the plate, counting each model once (copies are instances), from the
    /// files' headers where it's cheap. For estimates when an engine gives none.
    func triangleCount() -> Int {
        models.reduce(0) { total, model in
            switch model.source {
            case .mesh(let mesh): return total + mesh.triangleCount
            case .file(let url): return total + Self.stlTriangleCount(url)
            }
        }
    }

    /// A binary STL's count from its header; an ASCII STL's facets, counted while streaming.
    static func stlTriangleCount(_ url: URL) -> Int {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: 0)
        if size >= 84, let header = try? handle.read(upToCount: 84), header.count == 84 {
            let count = header[80..<84].reversed().reduce(0) { $0 << 8 | Int($1) }
            if 84 + 50 * UInt64(count) == size { return count }
        }
        try? handle.seek(toOffset: 0)
        var facets = 0
        var carry = Data()
        let needle = Data("facet".utf8)
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            let data = carry + chunk
            var range = data.startIndex..<data.endIndex
            while let found = data.range(of: needle, in: range) {
                facets += 1
                range = found.upperBound..<data.endIndex
            }
            carry = data.suffix(needle.count - 1)
        }
        // "endfacet" lines contain the word too.
        return facets / 2
    }
}

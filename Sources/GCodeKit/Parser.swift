// SPDX-License-Identifier: MPL-2.0
import Foundation

extension GCodeDocument {
    /// Consumes G-code one line at a time. Internal for now; the streaming reader in M1
    /// feeds it chunks instead of a whole file.
    struct Parser {
        private var metadata = Metadata()
        private var layers: [Layer] = []
        /// Non-extruding moves since the last extrusion; they join the layer of the next one.
        private var pending: [Move] = []

        private var position = SIMD3<Double>(0, 0, 0)
        private var extruder = 0.0
        private var feedRate: Double?
        private var relativePositions = false
        private var relativeExtrusion = false
        private var totalWeightSeen = false
        /// The thumbnail block being read, if inside one.
        private var thumbnail: (format: Thumbnail.Format, width: Int, height: Int, base64: String)?

        /// Two heights closer than this are the same layer (slicers print three decimals).
        private static let zTolerance = 1e-4

        mutating func consume(_ line: Substring) {
            let code: Substring
            if let semicolon = line.firstIndex(of: ";") {
                code = line[..<semicolon]
                readComment(line[line.index(after: semicolon)...].trimmingCharacters(in: .whitespaces))
            } else {
                code = line
            }
            let words = Self.words(in: code)
            guard let (letter, number) = words.first else { return }
            let parameters = Dictionary(words.dropFirst().map { ($0.letter, $0.value) }, uniquingKeysWith: { first, _ in first })
            switch (letter, number) {
            case ("G", 0), ("G", 1): move(parameters)
            case ("G", 28): home(parameters)
            case ("G", 90): relativePositions = false; relativeExtrusion = false
            case ("G", 91): relativePositions = true; relativeExtrusion = true
            case ("G", 92): setPosition(parameters)
            case ("M", 82): relativeExtrusion = false
            case ("M", 83): relativeExtrusion = true
            default: break
            }
        }

        func finish() -> GCodeDocument {
            var layers = self.layers
            if !pending.isEmpty, !layers.isEmpty {
                layers[layers.count - 1].moves += pending  // trailing travel (park, lift)
            }
            return GCodeDocument(metadata: metadata, layers: layers)
        }

        // MARK: Moves

        private mutating func move(_ parameters: [Character: Double]) {
            if let f = parameters["F"] { feedRate = f }
            var end = position
            for (axis, index) in [("X", 0), ("Y", 1), ("Z", 2)] as [(Character, Int)] {
                if let value = parameters[axis] {
                    end[index] = relativePositions ? position[index] + value : value
                }
            }
            var extrusion = 0.0
            if let e = parameters["E"] {
                extrusion = relativeExtrusion ? e : e - extruder
                extruder = relativeExtrusion ? extruder + e : e
            }
            let movesInPlane = end.x != position.x || end.y != position.y
            let kind: Move.Kind
            if extrusion > 0, movesInPlane {
                kind = .extrusion
            } else if extrusion != 0, !movesInPlane {
                kind = .retraction
            } else {
                kind = .travel
            }
            guard end != position || extrusion != 0 else {
                return  // a feed-rate-only line
            }
            let move = Move(kind: kind, start: position, end: end, extrusion: extrusion, feedRate: feedRate)
            position = end
            guard kind == .extrusion else {
                pending.append(move)
                return
            }
            if let current = layers.last, abs(current.z - end.z) <= Self.zTolerance {
                layers[layers.count - 1].moves += pending + [move]
            } else {
                let below = layers.last?.z ?? 0
                layers.append(Layer(z: end.z, height: end.z - below, moves: pending + [move]))
            }
            pending.removeAll(keepingCapacity: true)
        }

        private mutating func home(_ parameters: [Character: Double]) {
            let axes: [(Character, Int)] = [("X", 0), ("Y", 1), ("Z", 2)]
            let named = axes.filter { parameters[$0.0] != nil }
            for (_, index) in named.isEmpty ? axes : named {
                position[index] = 0
            }
        }

        private mutating func setPosition(_ parameters: [Character: Double]) {
            for (axis, index) in [("X", 0), ("Y", 1), ("Z", 2)] as [(Character, Int)] {
                if let value = parameters[axis] { position[index] = value }
            }
            if let e = parameters["E"] { extruder = e }
        }

        /// Splits a line's code part into letter-number words; tolerates missing spaces (`G1X10Y5`).
        static func words(in code: Substring) -> [(letter: Character, value: Double)] {
            var words: [(letter: Character, value: Double)] = []
            var index = code.startIndex
            while index < code.endIndex {
                let character = code[index]
                guard character.isLetter, character.isASCII else {
                    index = code.index(after: index)
                    continue
                }
                var end = code.index(after: index)
                while end < code.endIndex, code[end].isNumber || "+-.".contains(code[end]) {
                    end = code.index(after: end)
                }
                if let value = Double(code[code.index(after: index)..<end]) {
                    words.append((Character(character.uppercased()), value))
                }
                index = end
            }
            return words
        }

        // MARK: Header comments

        private mutating func readComment(_ text: String) {
            guard !text.isEmpty else { return }
            let lowered = text.lowercased()
            if readThumbnail(text, lowered: lowered) { return }
            if lowered.hasPrefix("generated by ") {
                // OrcaSlicer and PrusaSlicer: "generated by OrcaSlicer 2.4.2 on 2026-12-01 at 10:00:00 UTC"
                var generator = String(text.dropFirst("generated by ".count))
                if let on = generator.range(of: " on ") { generator = String(generator[..<on.lowerBound]) }
                setGenerator(generator)
                return
            }
            if lowered.hasPrefix("generated with ") {
                setGenerator(String(text.dropFirst("generated with ".count)))  // Cura
                return
            }
            if let total = lowered.range(of: "total estimated time:") {
                // OrcaSlicer: "model printing time: 46m 14s; total estimated time: 52m 47s"
                let value = text[total.upperBound...].trimmingCharacters(in: .whitespaces)
                if let duration = Self.duration(value) { metadata.estimatedDuration = duration }
                return
            }
            let separator = text.range(of: " = ") ?? text.range(of: ":")
            guard let separator else { return }
            let key = text[..<separator.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            let value = text[separator.upperBound...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "estimated printing time (normal mode)":
                metadata.estimatedDuration = Self.duration(value) ?? metadata.estimatedDuration
            case "time":  // Cura: whole seconds
                if let seconds = Double(value) { metadata.estimatedDuration = .seconds(seconds) }
            case "filament used [mm]":
                metadata.filamentMillimeters = Self.sum(value)
            case "filament used":  // Cura: "1.23456m", one per extruder
                metadata.filamentMillimeters = Self.sum(value.replacingOccurrences(of: "m", with: "")).map { $0 * 1000 }
            case "filament used [g]":
                if !totalWeightSeen { metadata.filamentGrams = Self.sum(value) }
            case "total filament used [g]":
                metadata.filamentGrams = Self.sum(value)
                totalWeightSeen = metadata.filamentGrams != nil
            case "layer_height", "layer height":
                metadata.layerHeight = Double(value) ?? metadata.layerHeight
            case "total layer number", "layer_count":
                metadata.layerCount = Int(value) ?? metadata.layerCount
            case "flavor":
                if metadata.dialect == .unknown { metadata.dialect = .cura }
            default:
                break
            }
        }

        /// Embedded previews: `thumbnail begin 300x300 12345`, base64 lines, `thumbnail end`
        /// (PNG); `thumbnail_JPG` and `thumbnail_QOI` the same way. Returns true if the line
        /// belonged to a thumbnail block.
        private mutating func readThumbnail(_ text: String, lowered: String) -> Bool {
            if var current = thumbnail {
                if lowered.hasPrefix("thumbnail"), lowered.hasSuffix(" end") {
                    if let data = Data(base64Encoded: current.base64) {
                        metadata.thumbnails.append(Thumbnail(format: current.format, width: current.width, height: current.height, data: data))
                    }
                    thumbnail = nil
                } else {
                    current.base64 += text
                    thumbnail = current
                }
                return true
            }
            guard lowered.hasPrefix("thumbnail") else { return false }
            let parts = lowered.split(separator: " ")
            guard parts.count >= 3, parts[1] == "begin" else { return false }
            let format: Thumbnail.Format
            switch parts[0] {
            case "thumbnail", "thumbnail_png": format = .png
            case "thumbnail_jpg", "thumbnail_jpeg": format = .jpeg
            case "thumbnail_qoi": format = .qoi
            default: return false
            }
            let size = parts[2].split(separator: "x").compactMap { Int($0) }
            guard size.count == 2 else { return false }
            thumbnail = (format, size[0], size[1], "")
            return true
        }

        /// Forgets a thumbnail block left open, e.g. when a reader skips the middle of a file.
        mutating func abandonThumbnail() { thumbnail = nil }

        /// The metadata gathered so far; an unfinished thumbnail block is dropped.
        var currentMetadata: Metadata { metadata }

        private mutating func setGenerator(_ generator: String) {
            let generator = generator.trimmingCharacters(in: .whitespaces)
            metadata.generator = generator
            let lowered = generator.lowercased()
            if lowered.hasPrefix("orcaslicer") {
                metadata.dialect = .orcaSlicer
            } else if lowered.hasPrefix("prusaslicer") {
                metadata.dialect = .prusaSlicer
            } else if lowered.hasPrefix("cura") {
                metadata.dialect = .cura
            }
        }

        /// "1.5, 2.25" → 3.75: slicers list one value per extruder.
        static func sum(_ list: String) -> Double? {
            let values = list.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else { return nil }
            return values.reduce(0) { $0 + $1! }
        }

        /// "1d 2h 3m 4s", "52m 47s", "12s" → a duration.
        static func duration(_ text: String) -> Duration? {
            var seconds = 0.0
            var matched = false
            for token in text.split(separator: " ") {
                guard let unit = token.last, let value = Double(token.dropLast()) else { return nil }
                switch unit {
                case "d": seconds += value * 86_400
                case "h": seconds += value * 3_600
                case "m": seconds += value * 60
                case "s": seconds += value
                default: return nil
                }
                matched = true
            }
            return matched ? .seconds(seconds) : nil
        }
    }
}

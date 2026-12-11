// SPDX-License-Identifier: MPL-2.0
import Foundation

extension GCodeDocument {
    /// Consumes G-code bytes a chunk at a time and builds a document.
    ///
    /// Works on raw bytes, not `String`: a full plate is tens of megabytes, and this path runs
    /// once per line. Comments are only turned into strings when they aren't one of the
    /// frequent per-move markers (`;TYPE:`, `;WIDTH:`, `;HEIGHT:`, layer markers).
    struct Parser {
        private var metadata = Metadata()
        private var builder = Toolpath.Builder()

        // Machine state. `position` is in the file's coordinates; `offset` undoes G92, so the
        // nozzle is at `position + offset`.
        private var position = SIMD3<Double>(0, 0, 0)
        private var offset = SIMD3<Double>(0, 0, 0)
        private var extruder = 0.0
        private var feedRate = Double.nan
        private var relativePositions = false
        /// M83 is in effect. E is relative when this is set or coordinates are relative
        /// (G91), as Klipper and Marlin read it: G90 and G91 never change M82/M83.
        private var relativeExtrusionMode = false
        private var relativeExtrusion: Bool { relativePositions || relativeExtrusionMode }
        private var unitScale = 1.0
        private var fan: UInt8 = 0
        private var tool: UInt8 = 0
        private var feature: UInt8
        private var featureCache: [String: UInt8] = [:]
        private var commentWidth: Float?
        private var commentHeight: Float?
        private var lineNumber: UInt32 = 0
        private var carry: [UInt8] = []

        // Layers two ways; `finish()` uses the slicer's markers if the file has any.
        private struct LayerMark { var start: Int; var z: Double?; var height: Double? }
        private var heightLayers: [LayerMark] = []
        /// The first move after the last extrusion; travel before a new height joins that layer.
        private var pendingStart = 0
        private var markerLayers: [LayerMark] = []

        private var totalWeightSeen = false
        /// The thumbnail block being read, if inside one.
        private var thumbnail: (format: Thumbnail.Format, width: Int, height: Int, base64: String)?

        /// Two heights closer than this are the same layer (slicers print three decimals).
        private static let zTolerance = 1e-4

        init() {
            feature = builder.featureNumber(.unknown)
        }

        mutating func reserve(forBytes count: Int) {
            builder.reserve(count / 28)  // G-code moves average 25–40 bytes per line
        }

        // MARK: Lines

        /// Consumes a chunk; a line cut at the end waits for the next chunk.
        mutating func consume(_ bytes: UnsafeBufferPointer<UInt8>) {
            guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
            var start = 0
            while start < bytes.count {
                guard let found = memchr(base + start, 0x0A, bytes.count - start) else { break }
                let end = base.distance(to: UnsafePointer(found.assumingMemoryBound(to: UInt8.self)))
                if carry.isEmpty {
                    line(UnsafeBufferPointer(start: base + start, count: end - start))
                } else {
                    carry.append(contentsOf: UnsafeBufferPointer(start: base + start, count: end - start))
                    let pending = carry
                    carry.removeAll(keepingCapacity: true)
                    pending.withUnsafeBufferPointer { line($0) }
                }
                start = end + 1
            }
            if start < bytes.count {
                carry.append(contentsOf: UnsafeBufferPointer(start: base + start, count: bytes.count - start))
            }
        }

        /// Consumes one line (used by the header-only reader).
        mutating func consume(_ text: Substring) {
            var copy = String(text)
            copy.withUTF8 { line($0) }
        }

        mutating func finish() -> GCodeDocument {
            if !carry.isEmpty {
                let pending = carry
                carry.removeAll()
                pending.withUnsafeBufferPointer { line($0) }
            }
            let toolpath = builder.points.isEmpty ? Toolpath.empty : Toolpath(builder)
            var marks = markerLayers.isEmpty ? heightLayers : markerLayers
            if !markerLayers.isEmpty {
                marks[0].start = 0  // start G-code joins the first layer
                var below = 0.0
                for index in marks.indices {
                    let z = marks[index].z ?? below
                    marks[index].z = z
                    if marks[index].height == nil { marks[index].height = z - below }
                    below = z
                }
            }
            var layers: [Layer] = []
            layers.reserveCapacity(marks.count)
            for (index, mark) in marks.enumerated() {
                let end = index + 1 < marks.count ? marks[index + 1].start : toolpath.count
                let range = min(mark.start, end)..<end
                layers.append(Layer(z: mark.z ?? 0, height: mark.height ?? 0, moves: Moves(toolpath, range)))
            }
            return GCodeDocument(metadata: metadata, layers: layers, toolpath: toolpath)
        }

        private mutating func line(_ raw: UnsafeBufferPointer<UInt8>) {
            lineNumber &+= 1
            var end = raw.count
            while end > 0, raw[end - 1] == 0x0D || raw[end - 1] == 0x20 || raw[end - 1] == 0x09 { end -= 1 }
            var i = 0
            while i < end, raw[i] == 0x20 || raw[i] == 0x09 { i += 1 }
            guard i < end else { return }
            if raw[i] == UInt8(ascii: ";") {
                comment(raw, from: i + 1, to: end)
                return
            }
            guard let letter = Self.letter(raw[i]) else { return }
            i += 1
            guard let command = Self.number(raw, &i, end), command == command.rounded(), command >= 0 else { return }
            var words = Words()
            while i < end {
                let byte = raw[i]
                if byte == UInt8(ascii: ";") || byte == UInt8(ascii: "(") || byte == UInt8(ascii: "*") { break }
                i += 1
                if let parameter = Self.letter(byte), let value = Self.number(raw, &i, end) {
                    words.set(parameter, value)
                }
            }
            switch (letter, Int(command)) {
            case (UInt8(ascii: "G"), 0), (UInt8(ascii: "G"), 1): linear(words)
            case (UInt8(ascii: "G"), 2): arc(words, clockwise: true)
            case (UInt8(ascii: "G"), 3): arc(words, clockwise: false)
            case (UInt8(ascii: "G"), 20): unitScale = 25.4
            case (UInt8(ascii: "G"), 21): unitScale = 1
            case (UInt8(ascii: "G"), 28): home(words)
            case (UInt8(ascii: "G"), 90): relativePositions = false
            case (UInt8(ascii: "G"), 91): relativePositions = true
            case (UInt8(ascii: "G"), 92): setPosition(words)
            case (UInt8(ascii: "M"), 82): relativeExtrusionMode = false
            case (UInt8(ascii: "M"), 83): relativeExtrusionMode = true
            case (UInt8(ascii: "M"), 106):
                if words.has(.p), words.p != 0 { break }  // another fan
                fan = UInt8(clamping: Int((words.has(.s) ? words.s : 255).rounded()))
            case (UInt8(ascii: "M"), 107):
                if words.has(.p), words.p != 0 { break }
                fan = 0
            case (UInt8(ascii: "T"), let number):
                tool = UInt8(clamping: number)
            default:
                break
            }
        }

        // MARK: Moves

        private mutating func linear(_ words: Words) {
            if words.has(.f) { feedRate = words.f * unitScale }
            let end = target(words)
            let extrusion = extrude(words)
            emit(to: end, extrusion: extrusion)
        }

        private mutating func arc(_ words: Words, clockwise: Bool) {
            if words.has(.f) { feedRate = words.f * unitScale }
            let start = position
            let end = target(words)
            let extrusion = extrude(words)
            guard let arc = Self.arc(from: SIMD2(start.x, start.y), to: SIMD2(end.x, end.y), clockwise: clockwise,
                                     radius: words.has(.r) ? words.r * unitScale : nil,
                                     centerOffset: SIMD2(words.has(.i) ? words.i * unitScale : 0,
                                                         words.has(.j) ? words.j * unitScale : 0)) else {
                emit(to: end, extrusion: extrusion)
                return
            }
            let pieces = arc.pieces
            for piece in 1...pieces {
                let t = Double(piece) / Double(pieces)
                let point: SIMD3<Double>
                if piece == pieces {
                    point = end
                } else {
                    let xy = arc.point(at: t)
                    point = SIMD3(xy.x, xy.y, start.z + (end.z - start.z) * t)
                }
                emit(to: point, extrusion: extrusion / Double(pieces))
            }
        }

        /// The circle a `G2` or `G3` follows in the XY plane: around `start + centerOffset`
        /// (`I`, `J`), or with `radius` (`R`; negative for the longer way round). `nil` when the
        /// arc is degenerate and the move is a straight line.
        static func arc(from start: SIMD2<Double>, to end: SIMD2<Double>, clockwise: Bool, radius: Double?,
                        centerOffset: SIMD2<Double>) -> Arc? {
            let center: SIMD2<Double>
            if let radius {
                let d = end - start
                let chord = (d.x * d.x + d.y * d.y).squareRoot()
                guard chord > 0, abs(radius) * 2 >= chord - 1e-9 else { return nil }
                let rise = max(0, radius * radius - chord * chord / 4).squareRoot()
                // The center lies left of the chord for a counter-clockwise arc with positive R.
                let side: Double = (clockwise == (radius > 0)) ? -1 : 1
                center = SIMD2(start.x + d.x / 2 - side * rise * d.y / chord, start.y + d.y / 2 + side * rise * d.x / chord)
            } else {
                center = start + centerOffset
            }
            let r = ((start.x - center.x) * (start.x - center.x) + (start.y - center.y) * (start.y - center.y)).squareRoot()
            guard r > 1e-6 else { return nil }
            let a0 = atan2(start.y - center.y, start.x - center.x)
            let a1 = atan2(end.y - center.y, end.x - center.x)
            var sweep = a1 - a0
            if clockwise {
                if sweep >= -1e-9 { sweep -= 2 * .pi }
            } else {
                if sweep <= 1e-9 { sweep += 2 * .pi }
            }
            return Arc(center: center, radius: r, startAngle: a0, sweep: sweep)
        }

        struct Arc {
            var center: SIMD2<Double>
            var radius: Double
            var startAngle: Double
            /// Radians; negative is clockwise.
            var sweep: Double

            /// Length in the XY plane.
            var length: Double { abs(sweep) * radius }

            /// Pieces of at most 7.5°, and no shorter than 0.1 mm on small arcs.
            var pieces: Int {
                let byAngle = (abs(sweep) / (.pi / 24)).rounded(.up)
                let byLength = (abs(sweep) * radius / 0.1).rounded(.up)
                return Int(min(128, max(1, min(byAngle, byLength))))
            }

            /// The point a fraction `t` of the way along.
            func point(at t: Double) -> SIMD2<Double> {
                let angle = startAngle + sweep * t
                return SIMD2(center.x + radius * cos(angle), center.y + radius * sin(angle))
            }
        }

        private func target(_ words: Words) -> SIMD3<Double> {
            var end = position
            if words.has(.x) { end.x = relativePositions ? position.x + words.x * unitScale : words.x * unitScale }
            if words.has(.y) { end.y = relativePositions ? position.y + words.y * unitScale : words.y * unitScale }
            if words.has(.z) { end.z = relativePositions ? position.z + words.z * unitScale : words.z * unitScale }
            return end
        }

        private mutating func extrude(_ words: Words) -> Double {
            guard words.has(.e) else { return 0 }
            let e = words.e * unitScale
            let extrusion = relativeExtrusion ? e : e - extruder
            extruder = relativeExtrusion ? extruder + e : e
            return extrusion
        }

        private mutating func emit(to end: SIMD3<Double>, extrusion: Double) {
            let movesInPlane = end.x != position.x || end.y != position.y
            let kind: UInt8
            if extrusion > 0, movesInPlane {
                kind = Toolpath.extrusion
            } else if extrusion != 0, !movesInPlane {
                kind = Toolpath.retraction
            } else {
                kind = Toolpath.travel
            }
            guard end != position || extrusion != 0 else { return }  // a feed-rate-only line
            let from = position + offset
            let to = end + offset
            position = end
            append(kind: kind, from: from, to: to, extrusion: extrusion)
        }

        private mutating func append(kind: UInt8, from: SIMD3<Double>, to: SIMD3<Double>, extrusion: Double) {
            let index = builder.count
            var width: Float = 0
            var height: Float = 0
            if kind == Toolpath.extrusion {
                startLayerIfNeeded(at: index, z: to.z)
                pendingStart = index + 1
                height = commentHeight ?? Float(currentLayerHeight)
                width = commentWidth ?? Self.width(extrusion: extrusion, from: from, to: to, height: Double(height),
                                                   filamentDiameter: metadata.filamentDiameter ?? 1.75)
            }
            builder.append(kind: kind, from: SIMD3<Float>(from), to: SIMD3<Float>(to), extrusion: Float(extrusion),
                           feedRate: Float(feedRate), feature: feature, width: width, height: height, fan: fan,
                           tool: tool, line: lineNumber)
        }

        /// Width of a line from the filament it used: the cross-section the slicers assume, a
        /// rectangle with half-round sides, `area = (width - height) * height + π height² / 4`.
        static func width(extrusion: Double, from: SIMD3<Double>, to: SIMD3<Double>, height: Double,
                          filamentDiameter: Double) -> Float {
            let d = to - from
            let length = (d.x * d.x + d.y * d.y).squareRoot()
            guard length > 0, height > 0 else { return 0 }
            let area = extrusion * Double.pi * filamentDiameter * filamentDiameter / 4 / length
            return Float(max(0, area / height + height * (1 - Double.pi / 4)))
        }

        private mutating func startLayerIfNeeded(at index: Int, z: Double) {
            if heightLayers.last.map({ abs($0.z! - z) > Self.zTolerance }) ?? true {
                let below = heightLayers.last?.z ?? 0
                heightLayers.append(LayerMark(start: pendingStart, z: z, height: z - below))
            }
            if let last = markerLayers.indices.last, markerLayers[last].z == nil {
                markerLayers[last].z = z
            }
        }

        private var currentLayerHeight: Double {
            if let last = markerLayers.last {
                if let height = last.height { return height }
                let below = markerLayers.count > 1 ? markerLayers[markerLayers.count - 2].z ?? 0 : 0
                if let z = last.z, z > below { return z - below }
            } else if let height = heightLayers.last?.height, height > 0 {
                return height
            }
            return metadata.layerHeight ?? 0.2
        }

        private mutating func home(_ words: Words) {
            let from = position + offset
            let all = !words.has(.x) && !words.has(.y) && !words.has(.z)
            if all || words.has(.x) { position.x = 0; offset.x = 0 }
            if all || words.has(.y) { position.y = 0; offset.y = 0 }
            if all || words.has(.z) { position.z = 0; offset.z = 0 }
            let to = position + offset
            if to != from { append(kind: Toolpath.travel, from: from, to: to, extrusion: 0) }
        }

        private mutating func setPosition(_ words: Words) {
            // The nozzle stays put; only the coordinates the file uses change.
            if words.has(.x) { let value = words.x * unitScale; offset.x += position.x - value; position.x = value }
            if words.has(.y) { let value = words.y * unitScale; offset.y += position.y - value; position.y = value }
            if words.has(.z) { let value = words.z * unitScale; offset.z += position.z - value; position.z = value }
            if words.has(.e) { extruder = words.e * unitScale }
        }

        // MARK: Comments

        private mutating func comment(_ raw: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) {
            var i = start
            while i < end, raw[i] == 0x20 || raw[i] == 0x09 { i += 1 }
            guard i < end else { return }
            if thumbnail == nil {
                let text = UnsafeBufferPointer(rebasing: raw[i..<end])
                if let value = Self.value(text, after: "TYPE:") ?? Self.value(text, after: "FEATURE:") {
                    setFeature(String(decoding: value, as: UTF8.self))
                    return
                }
                if let value = Self.value(text, after: "WIDTH:") ?? Self.value(text, after: "LINE_WIDTH:") {
                    var j = 0
                    if let width = Self.number(value, &j, value.count) { commentWidth = Float(width) }
                    return
                }
                if let value = Self.value(text, after: "HEIGHT:") ?? Self.value(text, after: "LAYER_HEIGHT:") {
                    var j = 0
                    if let height = Self.number(value, &j, value.count) {
                        commentHeight = Float(height)
                        if let last = markerLayers.indices.last, markerLayers[last].height == nil {
                            markerLayers[last].height = height
                        }
                    }
                    return
                }
                if Self.value(text, after: "LAYER_CHANGE") != nil || Self.value(text, after: "CHANGE_LAYER") != nil
                    || Self.value(text, after: "LAYER:") != nil {
                    markerLayers.append(LayerMark(start: builder.count, z: nil, height: nil))
                    commentHeight = nil
                    return
                }
                if let value = Self.value(text, after: "Z:") ?? Self.value(text, after: "Z_HEIGHT:") {
                    var j = 0
                    if let z = Self.number(value, &j, value.count), let last = markerLayers.indices.last,
                       markerLayers[last].z == nil {
                        markerLayers[last].z = z
                    }
                    return
                }
            }
            readComment(String(decoding: UnsafeBufferPointer(rebasing: raw[i..<end]), as: UTF8.self))
        }

        private mutating func setFeature(_ name: String) {
            if let cached = featureCache[name] {
                feature = cached
            } else {
                feature = builder.featureNumber(Feature(slicerName: name))
                featureCache[name] = feature
            }
        }

        /// The bytes after `prefix` with leading spaces dropped, if `text` starts with it.
        static func value(_ text: UnsafeBufferPointer<UInt8>, after prefix: StaticString) -> UnsafeBufferPointer<UInt8>? {
            let count = prefix.utf8CodeUnitCount
            guard text.count >= count, memcmp(text.baseAddress!, prefix.utf8Start, count) == 0 else { return nil }
            var i = count
            while i < text.count, text[i] == 0x20 { i += 1 }
            return UnsafeBufferPointer(rebasing: text[i...])
        }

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
            case "filament_diameter":
                metadata.filamentDiameter = Self.first(value) ?? metadata.filamentDiameter
            case "nozzle_diameter":
                metadata.nozzleDiameter = Self.first(value) ?? metadata.nozzleDiameter
            case "printable_height", "max_print_height":
                metadata.printableHeight = Double(value) ?? metadata.printableHeight
            case "printable_area", "bed_shape":
                // "0x0,220x0,220x220,0x220"
                let points = value.split(separator: ",").map { pair -> SIMD2<Double>? in
                    let xy = pair.split(separator: "x").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                    return xy.count == 2 ? SIMD2(xy[0], xy[1]) : nil
                }
                if points.count >= 3, points.allSatisfy({ $0 != nil }), key == "printable_area" || metadata.bedShape == nil {
                    metadata.bedShape = points.map { $0! }
                }
            case "filament_colour":
                let colors = value.split(whereSeparator: { $0 == ";" || $0 == "," })
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
                    .filter { $0.hasPrefix("#") }
                if !colors.isEmpty { metadata.filamentColors = colors }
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

        // MARK: Numbers

        /// "1.5, 2.25" → 3.75: slicers list one value per extruder.
        static func sum(_ list: String) -> Double? {
            let values = list.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else { return nil }
            return values.reduce(0) { $0 + $1! }
        }

        /// "1.75,1.75" → 1.75: the first extruder's value.
        static func first(_ list: String) -> Double? {
            list.split(separator: ",").first.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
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

        /// An ASCII letter, uppercased.
        static func letter(_ byte: UInt8) -> UInt8? {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): byte
            case UInt8(ascii: "a")...UInt8(ascii: "z"): byte - 32
            default: nil
            }
        }

        private static let powersOfTen: [Double] = (0...18).map { pow(10, Double($0)) }

        /// A decimal number (`-12.5`, `.4`, `7`) starting at `i`, which moves past it. No
        /// exponents: in G-code an `E` after a number is the extruder axis (`X1E2`).
        static func number(_ text: UnsafeBufferPointer<UInt8>, _ i: inout Int, _ end: Int) -> Double? {
            while i < end, text[i] == 0x20 { i += 1 }
            var negative = false
            if i < end, text[i] == UInt8(ascii: "-") || text[i] == UInt8(ascii: "+") {
                negative = text[i] == UInt8(ascii: "-")
                i += 1
            }
            var mantissa: UInt64 = 0
            var digits = 0
            var fraction = 0
            var seenPoint = false
            while i < end {
                let byte = text[i]
                if byte >= 0x30, byte <= 0x39 {
                    if digits < 18 {
                        mantissa = mantissa * 10 + UInt64(byte - 0x30)
                        digits += 1
                        if seenPoint { fraction += 1 }
                    } else if !seenPoint {
                        return nil  // absurdly long; not a coordinate
                    }
                } else if byte == UInt8(ascii: "."), !seenPoint {
                    seenPoint = true
                } else {
                    break
                }
                i += 1
            }
            guard digits > 0 else { return nil }
            let value = Double(mantissa) / powersOfTen[fraction]
            return negative ? -value : value
        }
    }

    /// The parameters of one G-code line, by letter.
    private struct Words {
        enum Letter: UInt32 { case x, y, z, e, f, i, j, r, s, p }
        private var mask: UInt32 = 0
        var x = 0.0, y = 0.0, z = 0.0, e = 0.0, f = 0.0, i = 0.0, j = 0.0, r = 0.0, s = 0.0, p = 0.0

        func has(_ letter: Letter) -> Bool { mask & (1 << letter.rawValue) != 0 }

        mutating func set(_ byte: UInt8, _ value: Double) {
            let letter: Letter
            switch byte {
            case UInt8(ascii: "X"): letter = .x; x = value
            case UInt8(ascii: "Y"): letter = .y; y = value
            case UInt8(ascii: "Z"): letter = .z; z = value
            case UInt8(ascii: "E"): letter = .e; e = value
            case UInt8(ascii: "F"): letter = .f; f = value
            case UInt8(ascii: "I"): letter = .i; i = value
            case UInt8(ascii: "J"): letter = .j; j = value
            case UInt8(ascii: "R"): letter = .r; r = value
            case UInt8(ascii: "S"): letter = .s; s = value
            case UInt8(ascii: "P"): letter = .p; p = value
            default: return
            }
            mask |= 1 << letter.rawValue
        }
    }
}

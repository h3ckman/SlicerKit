// SPDX-License-Identifier: MPL-2.0
import Foundation

extension GCodeGuard {
    /// Follows a file line by line the way firmware would and collects issues.
    ///
    /// Works on raw bytes like ``GCodeDocument``'s parser and shares its number and comment
    /// helpers, but reads every command the rules need (temperatures, limits, macros) and
    /// reports what the parser silently skips. Its memory doesn't grow with the file: the
    /// machine's state, a bounded line buffer, and a capped list of issues.
    struct Checker {
        private typealias Parser = GCodeDocument.Parser

        private let configuration: Configuration
        private let metadata: GCodeDocument.Metadata
        private let bed: Bed?
        private let filamentArea: Double
        private let maximumCrossSection: Double
        private let startMacros: Set<String>
        private let endMacros: Set<String>

        // Report
        private var findings: Findings
        /// What only start code may do. Start code ends at the first layer marker, so only that
        /// marker shows these were start code, and it drops them. In a file without one they
        /// could be the print, so they're reported at the end of the file.
        private var held: Findings

        // Reading
        private var lineNumber = 0
        private var carry: [UInt8] = []
        /// The most of a line kept from one chunk to the next; the rest of a longer line, which
        /// can't be G-code, is dropped so memory stays bounded.
        private static let maximumLineLength = 64 * 1024

        // Motion. `position` is in the file's coordinates; `offset` undoes G92, so the nozzle
        // is at `position + offset`. Bits 0, 1, 2 of the masks are X, Y, Z.
        private var position = SIMD3<Double>(0, 0, 0)
        private var offset = SIMD3<Double>(0, 0, 0)
        private var known: UInt8 = 0
        private var homed: UInt8 = 0
        private var homingAssumed: UInt8 = 0
        private var homingMacro: (name: String, line: Int)?
        private var homingNoticed = false
        private var unhomedReported: UInt8 = 0
        private var relativePositions = false
        private var relativeExtrusion = false
        private var extruder = 0.0
        private var unitScale = 1.0
        private var feedRate: Double?
        private var volumetricDiameter: Double?
        private var tool = 0
        private var moved = false

        // Heat
        private struct Hotend {
            /// °C; NaN when a start macro heats it to a temperature the file doesn't say.
            var target = 0.0
            /// Whether the file waited for a target at or above the minimum extrusion temperature.
            var ready = false
            var setLine: Int?
            var setCommand = ""
            var assumed = false
            var reportedCold = false
            var warnedTarget: Double?
        }
        private var hotends = [Hotend()]
        private var bedTarget = 0.0
        private var bedSetLine = 0
        private var bedWaited = false
        private var bedWaitWarned = false
        private var bedWarnedTarget: Double?
        private var heatingMacro: (name: String, line: Int)?
        private var heatingNoticed = false

        // Layers
        private var markerCount = 0
        private var markerZ: Double?
        private var markerNumber: Double?
        private var heightLayers = 0
        private var heightLayerZ: Double?
        /// The highest extrusion since the current object started.
        private var floorZ: Double?

        // Speeds above the machine's: XY, Z, E.
        private struct Excess { var line: Int; var layer: Int; var position: SIMD3<Double>; var maximum: Double; var count: Int }
        private var excess: [Excess?] = [nil, nil, nil]

        // Start and end
        private var extruded = false
        private var lastCommandExtruded = false
        private var lastExtrusionLine = 0
        private var endMacro: (name: String, line: Int)?
        private var executableBlockStarted = false
        private var executableBlockEnded = false
        private var prusaConfigEnded = false
        private var curaEnded = false

        init(configuration: Configuration, metadata: GCodeDocument.Metadata) {
            self.configuration = configuration
            self.metadata = metadata
            bed = configuration.bedShape.flatMap(Bed.init)
            let filament = configuration.filamentDiameter ?? 1.75
            filamentArea = Double.pi * filament * filament / 4
            let nozzle = configuration.nozzleDiameter ?? 0.4
            maximumCrossSection = configuration.maximumCrossSection ?? 4 * nozzle * nozzle
            startMacros = Set(configuration.startMacros.map { $0.uppercased() })
            endMacros = Set(configuration.endMacros.map { $0.uppercased() })
            findings = Findings(limit: max(1, configuration.maximumIssuesPerRule))
            held = findings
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
                    keep(UnsafeBufferPointer(start: base + start, count: end - start))
                    flushCarry()
                }
                start = end + 1
            }
            if start < bytes.count {
                keep(UnsafeBufferPointer(start: base + start, count: bytes.count - start))
            }
        }

        private mutating func keep(_ bytes: UnsafeBufferPointer<UInt8>) {
            let room = Self.maximumLineLength - carry.count
            carry.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[..<min(bytes.count, room)]))
        }

        private mutating func flushCarry() {
            let pending = carry
            carry.removeAll(keepingCapacity: true)
            pending.withUnsafeBufferPointer { line($0) }
        }

        mutating func finish() -> Report {
            if !carry.isEmpty { flushCarry() }
            findings.merge(held)
            finishSpeeds()
            finishEnd()
            finishNotices()
            return Report(issues: findings.ordered, omittedIssueCounts: findings.omitted, configuration: configuration,
                          lineCount: lineNumber)
        }

        private mutating func line(_ raw: UnsafeBufferPointer<UInt8>) {
            lineNumber += 1
            var end = raw.count
            while end > 0, raw[end - 1] == 0x0D || raw[end - 1] == 0x20 || raw[end - 1] == 0x09 { end -= 1 }
            var i = 0
            while i < end, raw[i] == 0x20 || raw[i] == 0x09 { i += 1 }
            guard i < end else { return }
            if raw[i] == UInt8(ascii: ";") {
                comment(UnsafeBufferPointer(rebasing: raw[(i + 1)..<end]))
                return
            }
            // A line number from a host protocol (`N123 G1 …*45`).
            if Parser.letter(raw[i]) == UInt8(ascii: "N"), i + 1 < end, Self.isDigit(raw[i + 1]) {
                i += 1
                _ = Parser.number(raw, &i, end)
                while i < end, raw[i] == 0x20 || raw[i] == 0x09 { i += 1 }
                guard i < end else { return }
            }
            let letter = Parser.letter(raw[i])
            if letter == UInt8(ascii: "G") || letter == UInt8(ascii: "M") || letter == UInt8(ascii: "T"),
               i + 1 < end, Self.isDigit(raw[i + 1]) {
                i += 1
                guard let code = Parser.number(raw, &i, end) else { return }
                lastCommandExtruded = false
                guard code == code.rounded(), code < 10_000 else { return }  // G29.1 and the like
                command(letter!, Int(code), raw, i, end)
            } else if letter != nil || raw[i] == UInt8(ascii: "_") {
                lastCommandExtruded = false
                extended(String(decoding: UnsafeBufferPointer(rebasing: raw[i..<end]), as: UTF8.self))
            }
        }

        private static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }

        // MARK: Commands

        private mutating func command(_ letter: UInt8, _ code: Int, _ raw: UnsafeBufferPointer<UInt8>, _ i: Int, _ end: Int) {
            if letter == UInt8(ascii: "T") {
                if code < 256 { tool = code; growHotends(to: code) }
                return
            }
            let g = letter == UInt8(ascii: "G")
            switch (g, code) {
            case (true, 0), (true, 1), (true, 2), (true, 3), (true, 20), (true, 21), (true, 28), (true, 90),
                 (true, 91), (true, 92), (false, 82), (false, 83), (false, 104), (false, 109), (false, 116),
                 (false, 140), (false, 190), (false, 200), (false, 201), (false, 203), (false, 204):
                break
            default:
                return
            }
            guard let words = words(raw, i, end, command: (letter, code), allowsBareLetters: g && code == 28) else { return }
            switch (g, code) {
            case (true, 0), (true, 1): linear(words)
            case (true, 2): arc(words, clockwise: true)
            case (true, 3): arc(words, clockwise: false)
            case (true, 20): unitScale = 25.4
            case (true, 21): unitScale = 1
            case (true, 28): home(words)
            case (true, 90): relativePositions = false
            case (true, 91): relativePositions = true
            case (true, 92): setPosition(words)
            case (false, 82): relativeExtrusion = false
            case (false, 83): relativeExtrusion = true
            case (false, 104), (false, 109):
                let value = words.has(.s) ? words.s : words.has(.r) ? words.r : nil
                let index = words.has(.t) ? Self.toolIndex(words.t) ?? tool : tool
                setHotend(index, to: value, wait: code == 109, command: Self.name(letter, code))
            case (false, 116): waitForAll()
            case (false, 140), (false, 190):
                setBed(to: words.has(.s) ? words.s : words.has(.r) ? words.r : nil, wait: code == 190, command: Self.name(letter, code))
            case (false, 200):
                if words.has(.d) { volumetricDiameter = words.d > 0 ? words.d * unitScale : nil }
                if words.has(.s), words.s == 0 { volumetricDiameter = nil }
            case (false, 201):
                for (word, axis) in [(Words.Letter.x, "X"), (.y, "Y")] where words.has(word) {
                    acceleration(words[word], limit: configuration.maximumAcceleration, "\(Self.name(letter, code)) sets the \(axis) acceleration")
                }
                if words.has(.z) { acceleration(words.z, limit: configuration.maximumZAcceleration, "\(Self.name(letter, code)) sets the Z acceleration") }
                if words.has(.e) { acceleration(words.e, limit: configuration.maximumExtruderAcceleration, "\(Self.name(letter, code)) sets the extruder acceleration") }
            case (false, 203):
                for (word, axis) in [(Words.Letter.x, "X"), (.y, "Y")] where words.has(word) {
                    speedLimit(words[word], limit: configuration.maximumSpeed, "\(Self.name(letter, code)) sets the \(axis) speed limit")
                }
                if words.has(.z) { speedLimit(words.z, limit: configuration.maximumZSpeed, "\(Self.name(letter, code)) sets the Z speed limit") }
                if words.has(.e) { speedLimit(words.e, limit: configuration.maximumExtruderSpeed, "\(Self.name(letter, code)) sets the extruder speed limit") }
            case (false, 204):
                for word in [Words.Letter.s, .p, .t] where words.has(word) {
                    acceleration(words[word], limit: configuration.maximumAcceleration, "\(Self.name(letter, code)) sets the acceleration")
                }
                if words.has(.r) { acceleration(words.r, limit: configuration.maximumExtruderAcceleration, "\(Self.name(letter, code)) sets the retraction acceleration") }
            default:
                break
            }
        }

        /// `G1`, `M104`: built only when needed, not for every move.
        private static func name(_ letter: UInt8, _ code: Int) -> String {
            "\(Character(Unicode.Scalar(letter)))\(code)"
        }

        /// Reads a command's parameters, or reports why they're malformed and returns `nil`, so
        /// the command is skipped: there's no telling what firmware would make of it.
        private mutating func words(_ raw: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int,
                                    command: (letter: UInt8, code: Int), allowsBareLetters: Bool) -> Words? {
            var words = Words()
            var i = start
            while i < end {
                let byte = raw[i]
                if byte == UInt8(ascii: ";") || byte == UInt8(ascii: "*") { break }
                if byte == UInt8(ascii: "(") {
                    while i < end, raw[i] != UInt8(ascii: ")") { i += 1 }
                    i += 1
                    continue
                }
                guard let letter = Parser.letter(byte) else { i += 1; continue }
                let wordStart = i
                i += 1
                let valueStart = i
                if let value = Parser.number(raw, &i, end) {
                    if i < end, Self.isDigit(raw[i]) || raw[i] == UInt8(ascii: ".") || raw[i] == UInt8(ascii: "-")
                        || raw[i] == UInt8(ascii: "+") {
                        malformed(raw, wordStart, end, "isn't a number", command: command)
                        return nil
                    }
                    if abs(value) > configuration.maximumMagnitude {
                        let word = Self.token(raw, wordStart, end)
                        report(.wellFormed, .failure,
                               "\(word) is absurdly large (more than \(Self.format(configuration.maximumMagnitude))), so \(Self.name(command.letter, command.code)) is skipped.",
                               limit: configuration.maximumMagnitude, value: abs(value))
                        return nil
                    }
                    words.set(letter, value)
                    continue
                }
                var j = valueStart
                while j < end, raw[j] == 0x20 { j += 1 }
                if j < end, raw[j] == UInt8(ascii: "-") || raw[j] == UInt8(ascii: "+") { j += 1 }
                if j < end, Self.isDigit(raw[j]) {
                    malformed(raw, wordStart, end, "has too many digits", command: command)
                    return nil
                }
                if Self.hasPrefix(raw, j, end, "nan") || Self.hasPrefix(raw, j, end, "inf") {
                    malformed(raw, wordStart, end, "isn't a finite number", command: command)
                    return nil
                }
                let bare = valueStart >= end || raw[valueStart] == 0x20 || raw[valueStart] == 0x09
                    || raw[valueStart] == UInt8(ascii: ";") || Parser.letter(raw[valueStart]) != nil
                if allowsBareLetters, bare {
                    words.setBare(letter)
                    i = valueStart
                    continue
                }
                malformed(raw, wordStart, end, "has no number", command: command)
                return nil
            }
            return words
        }

        private mutating func malformed(_ raw: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int, _ problem: String,
                                        command: (letter: UInt8, code: Int)) {
            let word = Self.token(raw, start, end)
            report(.wellFormed, .failure, "\(word) \(problem), so \(Self.name(command.letter, command.code)) is skipped.")
        }

        /// The word starting at `start`, up to the next space or comment.
        private static func token(_ raw: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int) -> String {
            var stop = start
            while stop < end, stop - start < 48, raw[stop] != 0x20, raw[stop] != 0x09, raw[stop] != UInt8(ascii: ";") {
                stop += 1
            }
            return String(decoding: UnsafeBufferPointer(rebasing: raw[start..<stop]), as: UTF8.self)
        }

        private static func hasPrefix(_ raw: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int, _ prefix: String) -> Bool {
            let bytes = Array(prefix.utf8)
            guard end - start >= bytes.count else { return false }
            for (offset, byte) in bytes.enumerated() where raw[start + offset] | 0x20 != byte { return false }
            return true
        }

        private static func toolIndex(_ value: Double) -> Int? {
            value >= 0 && value < 256 && value == value.rounded() ? Int(value) : nil
        }

        // MARK: Klipper commands and macros

        private mutating func extended(_ text: String) {
            let body = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let parts = body.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first else { return }
            let name = first.uppercased()
            var parameters: [(key: String, value: Substring)] = []
            for part in parts.dropFirst() {
                guard let equals = part.firstIndex(of: "=") else { continue }
                parameters.append((part[..<equals].uppercased(), part[part.index(after: equals)...]))
            }
            func number(_ key: String) -> Double? {
                guard let value = parameters.last(where: { $0.key == key })?.value else { return nil }
                return checkedNumber(key, value, command: name)
            }
            if startMacros.contains(name) {
                startMacro(name, parameters)
            } else if endMacros.contains(name) {
                if heatersOn { endMacro = (name, lineNumber) }
                turnOffHeaters()
            } else {
                switch name {
                case "SET_HEATER_TEMPERATURE":
                    let heater = parameters.last(where: { $0.key == "HEATER" })?.value.lowercased() ?? ""
                    let target = number("TARGET") ?? 0
                    if heater == "heater_bed" {
                        setBed(to: target, wait: false, command: name)
                    } else if let index = Self.extruderIndex(heater) {
                        setHotend(index, to: target, wait: false, command: name)
                    }
                case "TEMPERATURE_WAIT":
                    let sensor = parameters.last(where: { $0.key == "SENSOR" })?.value.lowercased() ?? ""
                    guard let minimum = number("MINIMUM") else { return }
                    if sensor == "heater_bed" {
                        bedWaited = true
                    } else if let index = Self.extruderIndex(sensor) {
                        growHotends(to: index)
                        hotends[index].ready = minimum >= configuration.minimumExtrusionTemperature
                        hotends[index].reportedCold = false
                    }
                case "TURN_OFF_HEATERS":
                    turnOffHeaters()
                case "SET_VELOCITY_LIMIT":
                    if let velocity = number("VELOCITY") {
                        speedLimit(velocity, limit: configuration.maximumSpeed, "\(name) sets the speed limit")
                    }
                    if let accel = number("ACCEL") {
                        acceleration(accel, limit: configuration.maximumAcceleration, "\(name) sets the acceleration")
                    }
                default:
                    break
                }
            }
        }

        /// A macro parameter as a number; a malformed one is reported and ignored.
        private mutating func checkedNumber(_ key: String, _ value: Substring, command: String) -> Double? {
            if let number = Double(value), number.isFinite, abs(number) <= configuration.maximumMagnitude { return number }
            report(.wellFormed, .failure, "\(key)=\(value) isn't a number of sane size, so \(command) can't use it.")
            return nil
        }

        /// `extruder` → 0, `extruder1` → 1.
        private static func extruderIndex(_ name: String) -> Int? {
            guard name.hasPrefix("extruder") else { return nil }
            let suffix = name.dropFirst("extruder".count)
            return suffix.isEmpty ? 0 : Int(suffix).flatMap { $0 < 256 ? $0 : nil }
        }

        private static let hotendParameters: Set<String> = [
            "EXTRUDER", "EXTRUDER_TEMP", "EXTRUDER_TEMPERATURE", "HOTEND", "HOTEND_TEMP", "NOZZLE", "NOZZLE_TEMP",
        ]
        private static let bedParameters: Set<String> = ["BED", "BED_TEMP", "BED_TEMPERATURE"]

        private mutating func startMacro(_ name: String, _ parameters: [(key: String, value: Substring)]) {
            homingAssumed = 0b111 & ~homed
            homed = 0b111
            known = 0
            homingMacro = (name, lineNumber)
            heatingMacro = (name, lineNumber)
            var hotend: Double?
            var bed: Double?
            for (key, value) in parameters where Self.hotendParameters.contains(key) || Self.bedParameters.contains(key) {
                guard let number = checkedNumber(key, value, command: name) else { continue }
                if Self.hotendParameters.contains(key) {
                    checkLimit(number, maximum: configuration.maximumHotendTemperature, heater: "the hotend", command: name)
                    hotend = number
                } else {
                    checkLimit(number, maximum: configuration.maximumBedTemperature, heater: "the bed", command: name)
                    bed = number
                }
            }
            hotends[0].target = hotend ?? .nan
            hotends[0].ready = hotend.map { $0 >= configuration.minimumExtrusionTemperature } ?? true
            hotends[0].assumed = true
            hotends[0].setLine = lineNumber
            hotends[0].setCommand = name
            hotends[0].reportedCold = false
            bedTarget = bed ?? .nan
            bedSetLine = lineNumber
            bedWaited = true
        }

        // MARK: Heaters

        private mutating func growHotends(to index: Int) {
            while hotends.count <= index { hotends.append(Hotend()) }
        }

        private mutating func setHotend(_ index: Int, to value: Double?, wait: Bool, command: String) {
            growHotends(to: index)
            var hotend = hotends[index]
            if let value {
                checkLimit(value, maximum: configuration.maximumHotendTemperature, heater: "the hotend", command: command)
                hotend.target = value
                hotend.setLine = lineNumber
                hotend.setCommand = command
                hotend.assumed = false
            }
            let hotEnough = hotend.target.isNaN || hotend.target >= configuration.minimumExtrusionTemperature
            if wait {
                hotend.ready = hotEnough
            } else if !hotEnough {
                hotend.ready = false
            }
            hotend.reportedCold = false
            hotends[index] = hotend
        }

        private mutating func setBed(to value: Double?, wait: Bool, command: String) {
            if let value {
                checkLimit(value, maximum: configuration.maximumBedTemperature, heater: "the bed", command: command)
                if value != bedTarget { bedWaited = false }
                bedTarget = value
                bedSetLine = lineNumber
            }
            if wait { bedWaited = true }
        }

        private mutating func waitForAll() {
            for index in hotends.indices {
                let target = hotends[index].target
                if target.isNaN || target >= configuration.minimumExtrusionTemperature {
                    hotends[index].ready = true
                    hotends[index].reportedCold = false
                }
            }
            bedWaited = true
        }

        private mutating func turnOffHeaters() {
            for index in hotends.indices {
                hotends[index].target = 0
                hotends[index].ready = false
                hotends[index].assumed = false
                hotends[index].setLine = lineNumber
                hotends[index].reportedCold = false
            }
            bedTarget = 0
        }

        private var heatersOn: Bool {
            hotends.contains { $0.target.isNaN || $0.target > 0 } || bedTarget.isNaN || bedTarget > 0
        }

        private mutating func checkLimit(_ value: Double, maximum: Double, heater: String, command: String) {
            if value > maximum {
                report(.temperaturesInRange, .failure,
                       "\(command) sets \(heater) to \(Self.format(value)) °C, above the machine's \(Self.format(maximum)) °C.",
                       limit: maximum, value: value)
            } else if value < 0 {
                report(.temperaturesInRange, .failure, "\(command) sets \(heater) to \(Self.format(value)) °C, below zero.",
                       limit: 0, value: value)
            }
        }

        /// Before filament is pushed: the hotend must be hot and waited for.
        private mutating func checkHeat(at point: SIMD3<Double>) {
            let minimum = configuration.minimumExtrusionTemperature
            var hotend = hotends[tool]
            defer { hotends[tool] = hotend }
            guard hotend.ready else {
                guard !hotend.reportedCold else { return }
                hotend.reportedCold = true
                let toolName = hotends.count > 1 ? " (T\(tool))" : ""
                if let line = hotend.setLine, hotend.target <= 0 {
                    report(.heatsBeforeExtruding, .failure,
                           "Extrudes after the hotend\(toolName) was turned off at line \(line).", position: point)
                } else if hotend.setLine == nil {
                    report(.heatsBeforeExtruding, .failure,
                           "Extrudes before the hotend\(toolName) is heated: set a temperature and wait for it (M109) first.",
                           position: point, limit: minimum)
                } else if hotend.target < minimum {
                    report(.heatsBeforeExtruding, .failure,
                           "Extrudes with the hotend\(toolName) at \(Self.format(hotend.target)) °C, below the minimum extrusion temperature of \(Self.format(minimum)) °C.",
                           position: point, limit: minimum, value: hotend.target)
                } else {
                    report(.heatsBeforeExtruding, .failure,
                           "Extrudes before the hotend\(toolName) is hot: \(hotend.setCommand) at line \(hotend.setLine!) sets \(Self.format(hotend.target)) °C, but nothing waits for it (M109 or M116).",
                           position: point)
                }
                return
            }
            if hotend.assumed, !heatingNoticed, let macro = heatingMacro {
                heatingNoticed = true
                report(.heatsBeforeExtruding, .notice,
                       "Assumes \(macro.name) at line \(macro.line) heats the hotend and waits for it; the guard can't see inside macros.",
                       position: point)
            }
            if let range = configuration.hotendTemperatureRange, hotend.target.isFinite, !range.contains(hotend.target),
               hotend.warnedTarget != hotend.target {
                hotend.warnedTarget = hotend.target
                report(.temperaturesInRange, .warning,
                       "Prints at \(Self.format(hotend.target)) °C, outside the material's \(Self.format(range.lowerBound))–\(Self.format(range.upperBound)) °C.",
                       position: point, limit: hotend.target < range.lowerBound ? range.lowerBound : range.upperBound,
                       value: hotend.target)
            }
            if bedTarget.isNaN || bedTarget > 0, !bedWaited, !bedWaitWarned {
                bedWaitWarned = true
                report(.heatsBeforeExtruding, .warning,
                       "Extrudes before the bed reaches \(Self.format(bedTarget)) °C: line \(bedSetLine) sets it, but nothing waits for it (M190 or M116).",
                       position: point)
            }
            if let range = configuration.bedTemperatureRange, bedTarget.isFinite, !range.contains(bedTarget),
               bedWarnedTarget != bedTarget {
                bedWarnedTarget = bedTarget
                report(.temperaturesInRange, .warning,
                       "Prints with the bed at \(Self.format(bedTarget)) °C, outside the material's \(Self.format(range.lowerBound))–\(Self.format(range.upperBound)) °C.",
                       position: point, limit: bedTarget < range.lowerBound ? range.lowerBound : range.upperBound, value: bedTarget)
            }
        }

        // MARK: Limits

        private mutating func speedLimit(_ value: Double, limit: Double?, _ what: String) {
            guard let limit, value > limit else { return }
            report(.speedsInRange, .warning,
                   "\(what) to \(Self.format(value)) mm/s, above the machine's \(Self.format(limit)) mm/s.",
                   limit: limit, value: value)
        }

        private mutating func acceleration(_ value: Double, limit: Double?, _ what: String) {
            guard let limit, value > limit else { return }
            report(.accelerationsInRange, .warning,
                   "\(what) to \(Self.format(value)) mm/s², above the machine's \(Self.format(limit)) mm/s².",
                   limit: limit, value: value)
        }

        // MARK: Moves

        private mutating func linear(_ words: Words) {
            if words.has(.f) { feedRate = words.f * unitScale }
            let end = target(words)
            let delta = extrusion(words)
            move(to: end, extrusion: delta, arc: nil)
        }

        private mutating func arc(_ words: Words, clockwise: Bool) {
            if words.has(.f) { feedRate = words.f * unitScale }
            let start = position
            let end = target(words)
            let delta = extrusion(words)
            let arc = Parser.arc(from: SIMD2(start.x, start.y), to: SIMD2(end.x, end.y), clockwise: clockwise,
                                 radius: words.has(.r) ? words.r * unitScale : nil,
                                 centerOffset: SIMD2(words.has(.i) ? words.i * unitScale : 0,
                                                     words.has(.j) ? words.j * unitScale : 0))
            move(to: end, extrusion: delta, arc: arc)
        }

        /// Where a move ends, in the file's coordinates; checks the axes it moves are homed.
        private mutating func target(_ words: Words) -> SIMD3<Double> {
            var end = position
            var unhomed: [String] = []
            for (axis, letter, name) in [(0, Words.Letter.x, "X"), (1, .y, "Y"), (2, .z, "Z")] where words.has(letter) {
                let value = words[letter] * unitScale
                end[axis] = relativePositions ? position[axis] + value : value
                if !relativePositions { known |= 1 << axis }
                let bit: UInt8 = 1 << axis
                if homed & bit == 0, unhomedReported & bit == 0 {
                    unhomedReported |= bit
                    unhomed.append(name)
                } else if homingAssumed & bit != 0, !homingNoticed, let macro = homingMacro {
                    homingNoticed = true
                    report(.homesFirst, .notice,
                           "Assumes \(macro.name) at line \(macro.line) homes the printer; the guard can't see inside macros.")
                }
            }
            if !unhomed.isEmpty {
                let axes = unhomed.joined(separator: ", ")
                if relativePositions {
                    report(.homesFirst, .warning, "Moves \(axes) by a relative distance before homing (G28).")
                } else {
                    report(.homesFirst, .failure, "Moves \(axes) before homing (G28), so the printer doesn't know where the nozzle is.")
                }
            }
            return end
        }

        /// The extruder's move, in the unit E is in (millimeters, or mm³ with M200).
        private mutating func extrusion(_ words: Words) -> Double {
            guard words.has(.e) else { return 0 }
            let e = words.e * unitScale
            let relative = relativePositions || relativeExtrusion
            let delta = relative ? e : e - extruder
            extruder = relative ? extruder + e : e
            return delta
        }

        private mutating func home(_ words: Words) {
            var axes: UInt8 = 0
            for (axis, letter) in [(0, Words.Letter.x), (1, .y), (2, .z)] where words.has(letter) { axes |= 1 << axis }
            if axes == 0 { axes = 0b111 }
            for axis in 0..<3 where axes & (1 << axis) != 0 {
                position[axis] = 0
                offset[axis] = 0
            }
            homed |= axes
            homingAssumed &= ~axes
            known |= axes
        }

        private mutating func setPosition(_ words: Words) {
            // The nozzle stays put; only the coordinates the file uses change.
            for (axis, letter) in [(0, Words.Letter.x), (1, .y), (2, .z)] where words.has(letter) {
                let value = words[letter] * unitScale
                offset[axis] += position[axis] - value
                position[axis] = value
            }
            if words.has(.e) { extruder = words.e * unitScale }
        }

        /// Whether no layer marker has come yet: start code, or a file without markers.
        private var beforeFirstMarker: Bool { markerCount == 0 }

        private mutating func passMarker() {
            markerCount += 1
            held.removeAll()
        }

        private var layer: Int { markerCount > 0 ? markerCount - 1 : max(0, heightLayers - 1) }

        private mutating func move(to end: SIMD3<Double>, extrusion delta: Double, arc: Parser.Arc?) {
            let from = position + offset
            let startFile = position
            position = end
            let to = end + offset
            let d = to - from
            let xy = arc?.length ?? (d.x * d.x + d.y * d.y).squareRoot()
            let length = (xy * xy + d.z * d.z).squareRoot()
            guard length > 0 || delta != 0 else { return }  // a feed-rate-only line
            let filament = volumetricDiameter.map { delta / (Double.pi * $0 * $0 / 4) } ?? delta
            let volume = volumetricDiameter == nil ? delta * filamentArea : delta
            let pushes = filament > 0
            let extruding = pushes && xy > 0
            moved = moved || length > 0
            if extruding, heightLayerZ.map({ abs($0 - to.z) > 1e-4 }) ?? true {
                heightLayers += 1
                heightLayerZ = to.z
            }

            checkSpeeds(xy: xy, z: abs(d.z), length: length, filament: filament, at: to)
            if pushes { checkHeat(at: to) }
            checkBounds(from: startFile, to: end, arc: arc, prints: pushes)
            if extruding { checkLayer(at: to) }
            checkExtrusion(filament: filament, volume: volume, xy: xy, at: to)
            if pushes {
                extruded = true
                lastExtrusionLine = lineNumber
            }
            lastCommandExtruded = extruding
        }

        private mutating func checkSpeeds(xy: Double, z: Double, length: Double, filament: Double, at point: SIMD3<Double>) {
            guard let feedRate else { return }  // the firmware's default
            guard feedRate > 0 else {
                report(.speedsInRange, .failure,
                       "Moves at F\(Self.format(feedRate)): Klipper rejects a feed rate that isn't positive, and Marlin crawls.",
                       position: point, limit: 0, value: feedRate)
                return
            }
            let speed = feedRate / 60
            // Firmware applies the feed rate to the XYZ distance, or to E alone for E-only moves.
            let speeds = length > 0
                ? [speed * xy / length, speed * z / length, speed * abs(filament) / length]
                : [0, 0, speed]
            let limits = [configuration.maximumSpeed, configuration.maximumZSpeed, configuration.maximumExtruderSpeed]
            for axis in 0..<3 {
                guard let limit = limits[axis], speeds[axis] > limit + 1e-9 else { continue }
                if var found = excess[axis] {
                    found.count += 1
                    found.maximum = max(found.maximum, speeds[axis])
                    excess[axis] = found
                } else {
                    excess[axis] = Excess(line: lineNumber, layer: layer, position: point, maximum: speeds[axis], count: 1)
                }
            }
        }

        private mutating func finishSpeeds() {
            let names = ["in XY", "in Z", "for the extruder"]
            let limits = [configuration.maximumSpeed, configuration.maximumZSpeed, configuration.maximumExtruderSpeed]
            for axis in 0..<3 {
                guard let found = excess[axis], let limit = limits[axis] else { continue }
                let moves = found.count == 1 ? "1 move asks" : "\(found.count) moves ask"
                report(.speedsInRange, .notice,
                       "\(moves) for up to \(Self.format(found.maximum)) mm/s \(names[axis]), faster than the machine's \(Self.format(limit)) mm/s; the firmware slows them down.",
                       line: found.line, layer: found.layer, position: found.position, limit: limit, value: found.maximum)
            }
        }

        private mutating func checkBounds(from start: SIMD3<Double>, to end: SIMD3<Double>, arc: Parser.Arc?, prints: Bool) {
            guard prints || configuration.checksTravel else { return }
            // Travel, and anything before the first marker, may use the margin around the bed.
            let margin = prints && !beforeFirstMarker ? 0 : configuration.travelMargin
            let limit = margin + configuration.tolerance
            // Only what the move changes: a lift where the head already is was reported getting there.
            let xyKnown = known & 0b011 == 0b011 && (arc != nil || start.x != end.x || start.y != end.y)
            let zKnown = known & 0b100 != 0 && start.z != end.z
            if xyKnown, let bed {
                var worst: (distance: Double, point: SIMD3<Double>)?
                func test(_ point: SIMD3<Double>) {
                    let distance = bed.distanceOutside(SIMD2(point.x, point.y))
                    if distance > limit, distance > worst?.distance ?? 0 { worst = (distance, point) }
                }
                if let arc {
                    let pieces = arc.pieces
                    for piece in 1..<max(1, pieces) {
                        let t = Double(piece) / Double(pieces)
                        let xy = arc.point(at: t)
                        test(SIMD3(xy.x, xy.y, start.z + (end.z - start.z) * t) + offset)
                    }
                }
                test(end + offset)
                if let worst {
                    let point = worst.point
                    let verb = prints ? "Prints at" : "Travels to"
                    let place = "\(verb) X \(Self.format(point.x)) Y \(Self.format(point.y)), \(Self.format(worst.distance)) mm outside the bed (\(bed.size))"
                    let startMargin = max(margin, configuration.startMargin)
                    if beforeFirstMarker, worst.distance > startMargin + configuration.tolerance {
                        report(.insideBed, .failure, "\(place); start code may go \(Self.format(startMargin)) mm beyond it.",
                               position: point, limit: startMargin + configuration.tolerance, value: worst.distance)
                    } else {
                        let allowed = margin > 0 ? "; the head may go \(Self.format(margin)) mm beyond it" : ""
                        report(.insideBed, .failure, "\(place)\(allowed).", position: point, limit: limit, value: worst.distance,
                               unlessStartCode: true)
                    }
                }
            }
            if zKnown {
                let point = end + offset
                if point.z < -configuration.tolerance {
                    report(.insideBed, .failure, "Moves to Z \(Self.format(point.z)), below the bed.",
                           position: point, limit: 0, value: point.z)
                } else if let top = configuration.maximumZ, point.z > top + configuration.tolerance {
                    report(.insideBed, .failure,
                           "Moves to Z \(Self.format(point.z)), above the build volume's \(Self.format(top)) mm.",
                           position: point, limit: top, value: point.z)
                }
            }
        }

        private mutating func checkLayer(at point: SIMD3<Double>) {
            guard markerCount > 0 else { return }  // start G-code: purge lines often sit higher
            if let floor = floorZ, point.z < floor - configuration.layerTolerance {
                report(.noMoveBelowLayer, .failure,
                       "Prints at Z \(Self.format(point.z)), \(Self.format(floor - point.z)) mm below the layer already printed at Z \(Self.format(floor)).",
                       position: point, limit: floor, value: point.z)
            }
            floorZ = max(floorZ ?? point.z, point.z)
        }

        private mutating func checkExtrusion(filament: Double, volume: Double, xy: Double, at point: SIMD3<Double>) {
            if filament > 0, xy > 0 {
                let area = volume / xy
                if area > maximumCrossSection {
                    let startLimit = max(maximumCrossSection, configuration.maximumStartCrossSection)
                    let startCodeMay = area <= startLimit
                    let limit = beforeFirstMarker && !startCodeMay ? startLimit : maximumCrossSection
                    report(.extrusionInRange, .failure,
                           "Pushes \(Self.format(filament)) mm of filament over \(Self.format(xy)) mm: a line \(Self.format(area)) mm² in cross-section, more than \(Self.format(limit)) mm².",
                           position: point, limit: limit, value: area, unlessStartCode: startCodeMay)
                } else if xy > 1, area < configuration.minimumCrossSection {
                    report(.extrusionInRange, .warning,
                           "Pushes \(Self.format(filament)) mm of filament over \(Self.format(xy)) mm: a line \(Self.format(area)) mm² in cross-section, less than \(Self.format(configuration.minimumCrossSection)) mm².",
                           position: point, limit: configuration.minimumCrossSection, value: area)
                }
            }
            if filament > configuration.maximumExtrusionPerMove {
                report(.extrusionInRange, .failure,
                       "Pushes \(Self.format(filament)) mm of filament in one move; the most is \(Self.format(configuration.maximumExtrusionPerMove)) mm.",
                       position: point, limit: configuration.maximumExtrusionPerMove, value: filament)
            } else if -filament > configuration.maximumRetraction {
                report(.extrusionInRange, .warning,
                       "Retracts \(Self.format(-filament)) mm of filament in one move; the most is \(Self.format(configuration.maximumRetraction)) mm.",
                       position: point, limit: configuration.maximumRetraction, value: -filament)
            }
        }

        // MARK: Comments

        private mutating func comment(_ text: UnsafeBufferPointer<UInt8>) {
            var i = 0
            while i < text.count, text[i] == 0x20 || text[i] == 0x09 { i += 1 }
            guard i < text.count else { return }
            let text = UnsafeBufferPointer(rebasing: text[i...])
            if Parser.value(text, after: "LAYER_CHANGE") != nil || Parser.value(text, after: "CHANGE_LAYER") != nil {
                passMarker()
            } else if let value = Parser.value(text, after: "LAYER:") {
                passMarker()
                var j = 0
                if let number = Parser.number(value, &j, value.count) {
                    if let previous = markerNumber, number < previous { floorZ = nil }  // the next object
                    markerNumber = number
                }
            } else if let value = Parser.value(text, after: "Z:") ?? Parser.value(text, after: "Z_HEIGHT:") {
                var j = 0
                if let z = Parser.number(value, &j, value.count) {
                    if let previous = markerZ, z < previous - configuration.layerTolerance { floorZ = nil }  // the next object
                    markerZ = z
                }
            } else if Parser.value(text, after: "EXECUTABLE_BLOCK_START") != nil {
                executableBlockStarted = true
            } else if Parser.value(text, after: "EXECUTABLE_BLOCK_END") != nil {
                executableBlockEnded = true
            } else if Parser.value(text, after: "prusaslicer_config = end") != nil {
                prusaConfigEnded = true
            } else if Parser.value(text, after: "End of Gcode") != nil {
                curaEnded = true
            }
        }

        // MARK: End of file

        private mutating func finishEnd() {
            let end = lineNumber
            if extruded {
                if let macro = endMacro {
                    report(.completeEnd, .notice,
                           "Assumes \(macro.name) at line \(macro.line) turns the heaters off; the guard can't see inside macros.",
                           line: macro.line, layer: layer)
                }
                var on: [String] = []
                for (index, hotend) in hotends.enumerated() where hotend.target.isNaN || hotend.target > 0 {
                    let name = hotends.count > 1 ? "hotend T\(index)" : "hotend"
                    on.append(hotend.target.isNaN ? name : "\(name) at \(Self.format(hotend.target)) °C")
                }
                if bedTarget.isNaN || bedTarget > 0 {
                    on.append(bedTarget.isNaN ? "bed" : "bed at \(Self.format(bedTarget)) °C")
                }
                if !on.isEmpty {
                    report(.completeEnd, .failure,
                           "The file ends with heaters on (\(on.joined(separator: ", "))). End with M104 S0 and M140 S0, or an end macro.",
                           line: end, layer: layer)
                }
            }
            if lastCommandExtruded {
                report(.notTruncated, .failure,
                       "The file ends with an extruding move at line \(lastExtrusionLine), so it looks cut off.",
                       line: lastExtrusionLine, layer: layer)
            }
            let generator = metadata.generator?.lowercased() ?? ""
            if executableBlockStarted, !executableBlockEnded {
                report(.notTruncated, .failure,
                       "The file has `; EXECUTABLE_BLOCK_START` but not the `; EXECUTABLE_BLOCK_END` that goes with it, so it looks cut off.",
                       line: end, layer: layer)
            }
            if generator.hasPrefix("prusaslicer"), !prusaConfigEnded {
                report(.notTruncated, .failure,
                       "The file is from PrusaSlicer but lacks the `; prusaslicer_config = end` footer, so it looks cut off.",
                       line: end, layer: layer)
            }
            if generator.hasPrefix("cura"), !curaEnded {
                report(.notTruncated, .failure,
                       "The file is from Cura but lacks the `;End of Gcode` footer, so it looks cut off.",
                       line: end, layer: layer)
            }
            if let promised = metadata.layerCount, markerCount > 0, markerCount < promised {
                report(.notTruncated, .failure,
                       "The header promises \(promised) layers but the file has \(markerCount), so it looks cut off.",
                       line: end, layer: layer, limit: Double(promised), value: Double(markerCount))
            }
        }

        private mutating func finishNotices() {
            if extruded, markerCount == 0 {
                report(.noMoveBelowLayer, .notice,
                       "The file has no layer markers (;LAYER_CHANGE or ;LAYER:), so extrusion below the current layer isn't checked.",
                       line: nil, layer: nil)
            }
            guard moved else { return }
            if bed == nil {
                report(.insideBed, .notice,
                       "The bed's shape is unknown (not configured, and not in the file), so X and Y aren't checked.",
                       line: nil, layer: nil)
            }
            if configuration.maximumZ == nil {
                report(.insideBed, .notice,
                       "The printable height is unknown (not configured, and not in the file), so only the bottom is checked.",
                       line: nil, layer: nil)
            }
        }

        // MARK: Reporting

        /// Reports a finding at the current line. One that start code is allowed
        /// (`unlessStartCode`) waits in `held` until the first layer marker or the end of the file.
        private mutating func report(_ rule: Rule, _ severity: Severity, _ message: String, position: SIMD3<Double>? = nil,
                                     limit: Double? = nil, value: Double? = nil, unlessStartCode: Bool = false) {
            guard !configuration.disabledRules.contains(rule) else { return }
            let issue = Issue(rule: rule, severity: severity, message: message, line: lineNumber, layer: layer,
                              position: position, limit: limit, value: value)
            if unlessStartCode, beforeFirstMarker { held.add(issue) } else { findings.add(issue) }
        }

        private mutating func report(_ rule: Rule, _ severity: Severity, _ message: String, line: Int?, layer: Int?,
                                     position: SIMD3<Double>? = nil, limit: Double? = nil, value: Double? = nil) {
            guard !configuration.disabledRules.contains(rule) else { return }
            findings.add(Issue(rule: rule, severity: severity, message: message, line: line, layer: layer,
                               position: position, limit: limit, value: value))
        }

        /// Up to three decimals, without trailing zeros: `220`, `0.2`, `1.203`.
        static func format(_ value: Double) -> String {
            let rounded = (value * 1000).rounded() / 1000
            if rounded == rounded.rounded(), abs(rounded) < 1e15 { return String(Int(rounded)) }
            var text = String(format: "%.3f", rounded)
            while text.hasSuffix("0") { text.removeLast() }
            return text
        }
    }

    // MARK: - Findings

    /// Issues in the order they were found, up to a limit per rule and severity; the rest are
    /// counted.
    private struct Findings {
        private struct Key: Hashable { var rule: Rule; var severity: Severity }
        private let limit: Int
        private var issues: [Issue] = []
        private var kept: [Key: Int] = [:]
        private(set) var omitted: [Rule: Int] = [:]

        init(limit: Int) { self.limit = limit }

        /// By line, with issues about the whole file first.
        var ordered: [Issue] {
            issues.enumerated().sorted {
                ($0.element.line ?? -1, $0.offset) < ($1.element.line ?? -1, $1.offset)
            }.map(\.element)
        }

        mutating func add(_ issue: Issue) {
            let key = Key(rule: issue.rule, severity: issue.severity)
            let count = kept[key, default: 0]
            guard count < limit else {
                omitted[issue.rule, default: 0] += 1
                return
            }
            kept[key] = count + 1
            issues.append(issue)
        }

        /// Adds another collection's issues, keeping the first of both by line.
        mutating func merge(_ other: Findings) {
            guard !other.issues.isEmpty else { return }
            omitted.merge(other.omitted, uniquingKeysWith: +)
            issues += other.issues
            let all = ordered
            issues = []
            kept = [:]
            for issue in all { add(issue) }
        }

        mutating func removeAll() { self = Findings(limit: limit) }
    }

    // MARK: - Bed

    /// The bed's outline, with a fast path for the usual rectangle.
    struct Bed {
        let polygon: [SIMD2<Double>]
        let minimum: SIMD2<Double>
        let maximum: SIMD2<Double>
        let isRectangle: Bool

        init?(_ polygon: [SIMD2<Double>]) {
            guard polygon.count >= 3 else { return nil }
            self.polygon = polygon
            minimum = polygon.dropFirst().reduce(polygon[0]) { pointwiseMin($0, $1) }
            maximum = polygon.dropFirst().reduce(polygon[0]) { pointwiseMax($0, $1) }
            let corners = Set(polygon.map { [$0.x, $0.y] })
            isRectangle = corners == [[minimum.x, minimum.y], [maximum.x, minimum.y], [maximum.x, maximum.y], [minimum.x, maximum.y]]
        }

        /// "220 × 220 mm", from the bounding box.
        var size: String {
            "\(Checker.format(maximum.x - minimum.x)) × \(Checker.format(maximum.y - minimum.y)) mm"
        }

        /// How far `point` is outside the outline; zero inside.
        func distanceOutside(_ point: SIMD2<Double>) -> Double {
            if isRectangle {
                let dx = max(minimum.x - point.x, 0, point.x - maximum.x)
                let dy = max(minimum.y - point.y, 0, point.y - maximum.y)
                return (dx * dx + dy * dy).squareRoot()
            }
            var inside = false
            var nearest = Double.infinity
            var previous = polygon[polygon.count - 1]
            for current in polygon {
                if (current.y > point.y) != (previous.y > point.y),
                   point.x < (previous.x - current.x) * (point.y - current.y) / (previous.y - current.y) + current.x {
                    inside.toggle()
                }
                let edge = previous - current
                let lengthSquared = (edge * edge).sum()
                let t = lengthSquared > 0 ? min(1, max(0, ((point - current) * edge).sum() / lengthSquared)) : 0
                let closest = current + edge * t
                let gap = point - closest
                nearest = min(nearest, (gap * gap).sum().squareRoot())
                previous = current
            }
            return inside ? 0 : nearest
        }
    }

    // MARK: - Words

    /// The parameters of one command, by letter.
    struct Words {
        enum Letter: UInt32 { case x, y, z, e, f, i, j, r, s, p, t, d }
        private var mask: UInt32 = 0
        private var values = SIMD16<Double>()

        func has(_ letter: Letter) -> Bool { mask & (1 << letter.rawValue) != 0 }

        subscript(_ letter: Letter) -> Double { values[Int(letter.rawValue)] }

        var x: Double { self[.x] }
        var y: Double { self[.y] }
        var z: Double { self[.z] }
        var e: Double { self[.e] }
        var f: Double { self[.f] }
        var i: Double { self[.i] }
        var j: Double { self[.j] }
        var r: Double { self[.r] }
        var s: Double { self[.s] }
        var t: Double { self[.t] }
        var d: Double { self[.d] }

        private static func letter(_ byte: UInt8) -> Letter? {
            switch byte {
            case UInt8(ascii: "X"): .x
            case UInt8(ascii: "Y"): .y
            case UInt8(ascii: "Z"): .z
            case UInt8(ascii: "E"): .e
            case UInt8(ascii: "F"): .f
            case UInt8(ascii: "I"): .i
            case UInt8(ascii: "J"): .j
            case UInt8(ascii: "R"): .r
            case UInt8(ascii: "S"): .s
            case UInt8(ascii: "P"): .p
            case UInt8(ascii: "T"): .t
            case UInt8(ascii: "D"): .d
            default: nil
            }
        }

        mutating func set(_ byte: UInt8, _ value: Double) {
            guard let letter = Self.letter(byte) else { return }
            values[Int(letter.rawValue)] = value
            mask |= 1 << letter.rawValue
        }

        /// A letter without a number, as in `G28 X Y`.
        mutating func setBare(_ byte: UInt8) {
            guard let letter = Self.letter(byte) else { return }
            mask |= 1 << letter.rawValue
        }
    }
}

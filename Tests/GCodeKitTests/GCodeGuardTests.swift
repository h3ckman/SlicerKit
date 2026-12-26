// SPDX-License-Identifier: MPL-2.0
import Foundation
import GCodeKit
import Testing

// The G-code below is written for these tests; it isn't copied from any slicer's output.

/// A 220 × 220 × 250 mm machine: an Ender-3-class printer.
private func ender3() -> GCodeGuard.Configuration {
    var configuration = GCodeGuard.Configuration()
    configuration.bedShape = [SIMD2(0, 0), SIMD2(220, 0), SIMD2(220, 220), SIMD2(0, 220)]
    configuration.maximumZ = 250
    configuration.maximumHotendTemperature = 260
    configuration.maximumBedTemperature = 100
    return configuration
}

/// Homes, heats, and waits; then the first layer marker.
private let start = """
    G28
    G90
    M83
    M140 S60
    M104 S200
    M190 S60
    M109 S200
    ;LAYER_CHANGE
    ;Z:0.2
    G1 Z0.2 F600
    G1 X10 Y10 F9000

    """

/// Turns the heaters off.
private let end = """

    G1 Z10 F600
    M104 S0
    M140 S0

    """

private func check(_ text: String, _ configure: (inout GCodeGuard.Configuration) -> Void = { _ in }) -> GCodeGuard.Report {
    var configuration = ender3()
    configure(&configuration)
    return GCodeGuard(configuration: configuration).check(string: text)
}

private func issues(_ report: GCodeGuard.Report, _ rule: GCodeGuard.Rule) -> [GCodeGuard.Issue] {
    report.issues.filter { $0.rule == rule }
}

@Suite("G-code guard: a clean file")
struct GuardBasicsTests {
    @Test("A complete, sane file passes with no issues")
    func clean() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\nG1 X20 Y20 E0.4\n" + end)
        #expect(report.issues == [])
        #expect(report.isPassing)
        #expect(report.lineCount == 17)
        #expect(report.failures.isEmpty && report.warnings.isEmpty && report.notices.isEmpty)
    }

    @Test("Data and String give the same report")
    func dataAndString() {
        let text = start + "G1 X20 Y10 E0.4 F1800\n" + "G1 X300 Y10 E0.4\n" + end
        let guardian = GCodeGuard(configuration: ender3())
        #expect(guardian.check(data: Data(text.utf8)) == guardian.check(string: text))
    }

    @Test("Windows line endings, line numbers, checksums, and comments are understood")
    func syntax() {
        let text = (start + "N10 G1 X20 Y10 E0.4 F1800*57\nN11\n\tg1 x20 y20 e0.4 ; lower case \nG1 X10 (comment) Y20 E0.4\n;\n;   \n" + end)
            .replacingOccurrences(of: "\n", with: "\r\n")
        let report = check(text)
        #expect(report.issues == [])
    }

    @Test("Rules have stable identifiers")
    func identifiers() {
        #expect(GCodeGuard.Rule.allKnown.map(\.rawValue) == [
            "well_formed", "homes_first", "inside_bed", "no_move_below_layer", "temperatures_in_range",
            "heats_before_extruding", "extrusion_in_range", "speeds_in_range", "accelerations_in_range",
            "complete_end", "not_truncated",
        ])
        #expect(GCodeGuard.Rule(rawValue: "inside_bed") == .insideBed)
        #expect(GCodeGuard.Rule.insideBed.description == "inside_bed")
        #expect(GCodeGuard.Severity.failure > .warning && GCodeGuard.Severity.warning > .notice)
    }

    @Test("Issues are capped per rule and severity, and the rest are counted")
    func cap() {
        let moves = (1...30).map { "G1 X\(300 + $0) Y10 E0.4" }.joined(separator: "\n")
        let report = check(start + moves + end) { $0.maximumIssuesPerRule = 5 }
        let outside = issues(report, .insideBed)
        #expect(outside.count == 5)
        #expect(report.omittedIssueCounts[.insideBed] == 25)
        #expect(outside.compactMap(\.line) == outside.compactMap(\.line).sorted())
        #expect(!report.isPassing)
    }

    @Test("Disabled rules report nothing")
    func disabled() {
        let report = check(start + "G1 X300 Y10 E0.4 F1800\n" + end) { $0.disabledRules = [.insideBed] }
        #expect(issues(report, .insideBed).isEmpty)
        #expect(report.isPassing)
    }

    @Test("A report can be made by hand, for previews and tests")
    func handMade() {
        let issue = GCodeGuard.Issue(rule: .completeEnd, severity: .failure, message: "Heaters left on.", line: 12)
        let report = GCodeGuard.Report(issues: [issue], configuration: .init(), lineCount: 12)
        #expect(!report.isPassing)
        #expect(report.failures == [issue])
        #expect(issue.layer == nil && issue.position == nil && issue.limit == nil && issue.value == nil)
    }
}

@Suite("G-code guard: well-formed numbers")
struct WellFormedTests {
    @Test("NaN and infinity are malformed", arguments: ["G1 Xnan Y10 E0.4", "G1 X10 Y-inf E0.4", "M104 SNaN"])
    func notANumber(line: String) {
        let found = issues(check(start + line + "\n" + end), .wellFormed)
        #expect(found.count == 1)
        #expect(found.first?.severity == .failure)
        #expect(found.first?.line == 12)
        #expect(found.first?.message.lowercased().contains(line.contains("inf") ? "inf" : "nan") == true)
    }

    @Test("A word without a number is malformed, unless the command allows it")
    func missingNumber() {
        let report = check(start + "G1 X Y10 E0.4\nM104 S{first_layer_temperature[0]}\nG28 X Y\nM84 X Y E\n" + end)
        let found = issues(report, .wellFormed)
        #expect(found.map(\.line) == [12, 13])
        #expect(found[1].message.contains("{first_layer_temperature[0]}"))
    }

    @Test("Garbled and absurd numbers are malformed")
    func garbled() {
        let report = check(start + "G1 X1.2.3 Y10\nG1 X10 Y1-2\nG1 X1234567 Y10\nG1 X10 Y1234567890123456789012\n" + end)
        let found = issues(report, .wellFormed)
        #expect(found.map(\.line) == [12, 13, 14, 15])
        #expect(found[2].value == 1_234_567)
        #expect(found[2].limit == 1_000_000)
    }

    @Test("Free-text commands and unknown commands are left alone")
    func freeText() {
        let report = check(start + "M117 nan inf X\nM118 E1 hello\nM73 P5 R10\nG4 S1\nSOME_MACRO A=1 B\n_HIDDEN_MACRO\nG29.1\nG1234567890123456789012\nT1000\n" + end)
        #expect(report.issues == [])
    }

    @Test("Klipper macro parameters are checked")
    func macroParameters() {
        let report = check("PRINT_START BED=60 EXTRUDER=nan\nG1 X10 Y10 Z0.2 F600\nG1 X20 Y10 E0.4\nPRINT_END\n")
        #expect(issues(report, .wellFormed).map(\.line) == [1])
    }
}

@Suite("G-code guard: homing")
struct HomingTests {
    @Test("A move before G28 fails")
    func noHoming() {
        let report = check("M140 S60\nM190 S60\nM109 S200\nG1 X10 Y10 Z0.2 F600\nG28 W\nG1 X20 Y10 E0.4\n" + end)
        let found = issues(report, .homesFirst)
        #expect(found.count == 1)
        #expect(found.first?.severity == .failure)
        #expect(found.first?.line == 4)
    }

    @Test("Homing some axes leaves the others unhomed")
    func partial() {
        let report = check("G28 X Y\nM190 S60\nM109 S200\nG1 X10 Y10 F600\nG1 Z0.2\n" + end)
        let found = issues(report, .homesFirst)
        #expect(found.map(\.line) == [5])
        #expect(found.first?.message.contains("Z") == true)
    }

    @Test("A relative move before homing is a warning")
    func relativeLift() {
        let report = check("G91\nG1 Z5 F600\nG90\n" + start + "G1 X20 Y10 E0.4\n" + end)
        let found = issues(report, .homesFirst)
        #expect(found.map(\.severity) == [.warning])
        #expect(found.first?.line == 2)
    }

    @Test("A start macro is assumed to home, with a notice")
    func startMacro() {
        let report = check("PRINT_START BED=60 EXTRUDER=210\nG1 X10 Y10 Z0.2 F600\nG1 X20 Y10 E0.4\nPRINT_END\n")
        #expect(issues(report, .homesFirst).map(\.severity) == [.notice])
        #expect(report.isPassing)
    }
}

@Suite("G-code guard: bed and build volume")
struct BoundsTests {
    @Test("Printing outside the bed fails with where, the limit, and the value")
    func outside() {
        let report = check(start + "G1 X230 Y10 E0.4 F1800\n" + end)
        let found = issues(report, .insideBed)
        #expect(found.count == 1)
        let issue = found[0]
        #expect(issue.severity == .failure)
        #expect(issue.line == 12)
        #expect(issue.layer == 0)
        #expect(issue.position == SIMD3(230, 10, 0.2))
        #expect(issue.value.map { abs($0 - 10) < 1e-9 } == true)
        #expect(issue.limit == 0.01)
        #expect(issue.message.contains("220 × 220"))
    }

    @Test("Travel may leave the printable area by the margin, but no further")
    func travel() {
        let within = check(start + "G0 X224 Y10\nG0 X10 Y10\n" + end)
        #expect(issues(within, .insideBed).isEmpty)
        let beyond = check(start + "G0 X240 Y10\nG0 X10 Y10\n" + end)
        #expect(issues(beyond, .insideBed).map(\.line) == [12])
        let unchecked = check(start + "G0 X240 Y10\nG0 X10 Y10\n" + end) { $0.checksTravel = false }
        #expect(issues(unchecked, .insideBed).isEmpty)
    }

    @Test("A purge line in the start G-code may use the margin")
    func purge() {
        let report = check("G28\nM190 S60\nM109 S200\nM83\nG1 X10 Y-3 Z0.3 F3000\nG1 X100 Y-3 E10 F1500\n"
                           + ";LAYER_CHANGE\n;Z:0.2\nG1 X10 Y10 Z0.2\nG1 X20 Y10 E0.4\n" + end)
        #expect(issues(report, .insideBed).isEmpty)
    }

    @Test("Above the build volume and below the bed fail")
    func height() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\nG1 Z260\nG1 Z-0.5\n" + end)
        let found = issues(report, .insideBed)
        #expect(found.map(\.line) == [13, 14])
        #expect(found[0].value == 260)
        #expect(found[0].limit == 250)
        #expect(found[1].value == -0.5)
    }

    @Test("The file's bed shape and height are used when the configuration has none")
    func fromFile() {
        let text = start + "G1 X120 Y10 E0.4 F1800\nG1 Z90\n" + end + """
            ; printable_area = 0x0,100x0,100x100,0x100
            ; printable_height = 80
            """
        let report = GCodeGuard().check(string: text)
        #expect(issues(report, .insideBed).map(\.line) == [12, 13])
        #expect(report.configuration.bedShape?.count == 4)
        #expect(report.configuration.maximumZ == 80)
    }

    @Test("Without a bed shape or height, XY and the top aren't checked, with a notice")
    func unknownBed() {
        var configuration = GCodeGuard.Configuration()
        configuration.bedShape = [SIMD2(0, 0), SIMD2(220, 220)]  // not a shape
        let report = GCodeGuard(configuration: configuration).check(string: start + "G1 X900 Y10 E0.4 F1800\nG1 Z900\n" + end)
        let found = issues(report, .insideBed)
        #expect(found.map(\.severity) == [.notice, .notice])
        #expect(found.allSatisfy { $0.line == nil })
        #expect(report.isPassing)
    }

    @Test("Arcs that bulge past the bed fail")
    func arc() {
        // Counter-clockwise from (200, 95) around (200, 120) to (200, 145) passes X 225.
        let report = check(start + "G1 X200 Y95\nG3 X200 Y145 I0 J25 E5 F1800\n" + end)
        let found = issues(report, .insideBed)
        #expect(found.count == 1)
        #expect(found.first?.line == 13)
        #expect(found.first?.position.map { $0.x > 220 } == true)
        let inside = check(start + "G1 X100 Y95\nG3 X100 Y145 R25 E5 F1800\nG2 X100 Y95 I0 J-25 E5\nG2 X120 Y95 R-10 E1\n" + end)
        #expect(issues(inside, .insideBed).isEmpty)
    }

    @Test("G92 offsets, relative moves, and inches are followed")
    func coordinates() {
        let offset = check(start + "G92 X0 Y0\nG1 X100 Y0 E4 F1800\n" + end)  // the nozzle is at X 110
        #expect(issues(offset, .insideBed).isEmpty)
        let shifted = check(start + "G92 X0 Y0\nG1 X215 Y0 E8 F1800\n" + end)  // X 225
        #expect(issues(shifted, .insideBed).map(\.line) == [13])
        let relative = check(start + "G91\nG1 X100 E4 F1800\nG1 X150 E6\nG90\n" + end)  // X 110, then 260
        #expect(issues(relative, .insideBed).map(\.line) == [14])
        let inches = check(start + "G20\nG1 X9 Y1 E0.2 F70\nG21\n" + end)  // X 228.6 mm
        #expect(issues(inches, .insideBed).map(\.line) == [13])
    }

    @Test("Round beds are polygons")
    func round() {
        let circle = (0..<36).map { index -> SIMD2<Double> in
            let angle = Double(index) * .pi / 18
            return SIMD2(100 * cos(angle), 100 * sin(angle))
        } + [SIMD2(100, 0)]
        let report = check(start.replacingOccurrences(of: "X10 Y10", with: "X0 Y0") + "G1 X60 Y60 E4 F1800\nG1 X80 Y80 E4\n" + end) {
            $0.bedShape = circle
        }
        #expect(issues(report, .insideBed).map(\.line) == [13])
    }
}

@Suite("G-code guard: no move below the layer")
struct BelowLayerTests {
    @Test("Extruding below the current layer fails")
    func below() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\n;LAYER_CHANGE\n;Z:0.4\nG1 Z0.4\nG1 X20 Y20 E0.4\nG1 Z0.25\nG1 X10 Y20 E0.4\n" + end)
        let found = issues(report, .noMoveBelowLayer)
        #expect(found.count == 1)
        #expect(found.first?.line == 18)
        #expect(found.first?.layer == 1)
        #expect(found.first?.severity == .failure)
        #expect(found.first?.limit.map { abs($0 - 0.4) < 1e-9 } == true)
        #expect(found.first?.value == 0.25)
    }

    @Test("A spiral vase climbs within a layer and passes")
    func vase() {
        var text = start
        for layer in 1...3 {
            let z = 0.2 * Double(layer + 1)
            text += ";LAYER_CHANGE\n;Z:\(z)\n"
            for step in 1...4 {
                let corner = [(20, 10), (20, 20), (10, 20), (10, 10)][step - 1]
                text += "G1 X\(corner.0) Y\(corner.1) Z\(z - 0.2 + 0.05 * Double(step)) E0.4\n"
            }
        }
        #expect(issues(check(text + end), .noMoveBelowLayer).isEmpty)
    }

    @Test("Sequential printing starts the next object from the bed")
    func sequential() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\n;LAYER_CHANGE\n;Z:0.4\nG1 Z0.4\nG1 X20 Y20 E0.4\n"
                           + "G1 Z20\nG1 X100 Y100\n;LAYER_CHANGE\n;Z:0.2\nG1 Z0.2\nG1 X110 Y100 E0.4\n" + end)
        #expect(issues(report, .noMoveBelowLayer).isEmpty)
    }

    @Test("Cura's numbered layers restart for the next object too")
    func numbered() {
        let report = check("G28\nM190 S60\nM109 S200\nM83\n;LAYER:0\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\n;LAYER:1\nG1 Z0.4\nG1 X20 Y20 E0.4\n"
                           + ";LAYER:0\nG1 X100 Y100 Z0.2\nG1 X110 Y100 E0.4\n" + end)
        #expect(issues(report, .noMoveBelowLayer).isEmpty)
    }

    @Test("Without layer markers the rule is skipped, with a notice")
    func noMarkers() {
        let report = check("G28\nM190 S60\nM109 S200\nM83\nG1 X10 Y10 Z0.4 F1800\nG1 X20 Y10 E0.4\nG1 Z0.2\nG1 X20 Y20 E0.4\n" + end)
        #expect(issues(report, .noMoveBelowLayer).map(\.severity) == [.notice])
    }
}

@Suite("G-code guard: temperatures")
struct TemperatureTests {
    @Test("Above the machine's maximum or below zero fails", arguments: [
        ("M104 S280", 280.0), ("M109 S270", 270), ("M109 R265", 265), ("M104 T1 S300", 300),
        ("M140 S110", 110), ("M190 S105", 105), ("M104 S-5", -5),
    ])
    func machine(line: String, value: Double) {
        let found = issues(check(start + line + "\n" + end), .temperaturesInRange)
        #expect(found.count == 1)
        #expect(found.first?.severity == .failure)
        #expect(found.first?.value == value)
        #expect(found.first?.line == 12)
    }

    @Test("Printing outside the material's range warns; a standby temperature doesn't")
    func material() {
        let text = "G28\nM140 S45\nM104 S150\nM190 S45\nM109 S180\nM83\n;LAYER_CHANGE\n;Z:0.2\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nG1 X20 Y20 E0.4\n" + end
        let report = check(text) {
            $0.hotendTemperatureRange = 190...230
            $0.bedTemperatureRange = 50...70
        }
        let found = issues(report, .temperaturesInRange)
        #expect(found.map(\.severity) == [.warning, .warning])
        #expect(found.map(\.line) == [10, 10])
        #expect(Set(found.compactMap(\.value)) == [180, 45])
        #expect(Set(found.compactMap(\.limit)) == [190, 50])
        #expect(report.isPassing)
        let hot = check(start + "M104 S240\nM140 S80\nG1 X20 Y10 E0.4 F1800\n" + end) {
            $0.hotendTemperatureRange = 190...230
            $0.bedTemperatureRange = 50...70
        }
        #expect(Set(issues(hot, .temperaturesInRange).compactMap(\.limit)) == [230, 70])
    }

    @Test("Klipper heater commands are checked too")
    func klipper() {
        let report = check("""
            G28
            SET_HEATER_TEMPERATURE HEATER=extruder TARGET=300
            SET_HEATER_TEMPERATURE HEATER=heater_bed TARGET=150
            SET_HEATER_TEMPERATURE HEATER=extruder1 TARGET=280
            SET_HEATER_TEMPERATURE HEATER=chamber TARGET=400
            SET_HEATER_TEMPERATURE HEATER=extruderX TARGET=400
            SET_HEATER_TEMPERATURE HEATER=extruder TARGET={temp}

            """)
        #expect(issues(report, .temperaturesInRange).map(\.value) == [300, 150, 280])
        #expect(issues(report, .wellFormed).map(\.line) == [7])
    }
}

@Suite("G-code guard: heating before extruding")
struct HeatingTests {
    @Test("Extruding with a cold hotend fails")
    func cold() {
        let found = issues(check("G28\nM83\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nG1 X20 Y20 E0.4\n"), .heatsBeforeExtruding)
        #expect(found.count == 1)
        #expect(found.first?.line == 4)
        #expect(found.first?.severity == .failure)
    }

    @Test("Setting a temperature without waiting for it fails")
    func notWaited() {
        let found = issues(check("G28\nM190 S60\nM104 S200\nM83\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\n" + end), .heatsBeforeExtruding)
        #expect(found.count == 1)
        #expect(found.first?.message.contains("M109") == true)
        #expect(found.first?.message.contains("line 3") == true)
    }

    @Test("M104 then M116 waits")
    func m116() {
        let report = check("G28\nM140 S60\nM104 S200\nM116\nM83\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\n" + end)
        #expect(issues(report, .heatsBeforeExtruding).isEmpty)
    }

    @Test("Waiting for a temperature below the minimum fails")
    func tooCool() {
        let found = issues(check("G28\nM190 S60\nM109 S150\nM83\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\n" + end), .heatsBeforeExtruding)
        #expect(found.first?.limit == 170)
        #expect(found.first?.value == 150)
    }

    @Test("Turning the hotend off and extruding again fails")
    func turnedOff() {
        let found = issues(check(start + "G1 X20 Y10 E0.4 F1800\nM104 S0\nG1 X20 Y20 E0.4\n" + end), .heatsBeforeExtruding)
        #expect(found.map(\.line) == [14])
    }

    @Test("Each tool heats on its own")
    func tools() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\nT1\nG1 X20 Y20 E0.4\nM109 T1 S210\nG1 X10 Y20 E0.4\nT0\nG1 X10 Y10 E0.4\nM104 T1 S0\n" + end)
        #expect(issues(report, .heatsBeforeExtruding).map(\.line) == [14])
    }

    @Test("Not waiting for the bed warns")
    func bed() {
        let found = issues(check("G28\nM140 S60\nM109 S200\nM83\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nG1 X20 Y20 E0.4\n" + end), .heatsBeforeExtruding)
        #expect(found.map(\.severity) == [.warning])
    }

    @Test("A start macro is assumed to heat, with a notice; its parameters are checked")
    func startMacro() {
        let assumed = check("START_PRINT\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nEND_PRINT\n")
        #expect(issues(assumed, .heatsBeforeExtruding).map(\.severity) == [.notice])
        #expect(assumed.isPassing)
        let tooCool = check("PRINT_START EXTRUDER=150 BED=60\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nPRINT_END\n")
        #expect(issues(tooCool, .heatsBeforeExtruding).map(\.severity) == [.failure])
        let tooHot = check("PRINT_START HOTEND_TEMP=290 BED_TEMP=120\n")
        #expect(issues(tooHot, .temperaturesInRange).compactMap(\.value) == [290, 120])
        let custom = check("MY_START\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nMY_END\n") {
            $0.startMacros = ["MY_START"]
            $0.endMacros = ["MY_END"]
        }
        #expect(custom.isPassing)
    }

    @Test("Tool and temperature words: M104 T, M109 R, M190 R, and a malformed tool")
    func words() {
        let report = check("""
            G28
            M140 S60
            M190 R60
            M104 T1.5 S200
            M109 R200
            M83
            ;LAYER_CHANGE
            G1 X10 Y10 Z0.2 F1800
            G1 X20 Y10 E0.4
            M104 T0 S0
            M140 S0

            """)
        #expect(report.issues == [])
    }

    @Test("Waiting without a target, or only for cooling, doesn't heat")
    func waitWithoutTarget() {
        let report = check("""
            G28
            M190
            M109
            TEMPERATURE_WAIT SENSOR=extruder MAXIMUM=50
            M83
            G1 X10 Y10 Z0.2 F1800
            G1 X20 Y10 E0.4

            """)
        #expect(issues(report, .heatsBeforeExtruding).map(\.severity) == [.failure])
    }

    @Test("Klipper's TEMPERATURE_WAIT waits")
    func temperatureWait() {
        let report = check("""
            G28
            SET_HEATER_TEMPERATURE HEATER=heater_bed TARGET=60
            SET_HEATER_TEMPERATURE HEATER=extruder TARGET=210
            TEMPERATURE_WAIT SENSOR=heater_bed MINIMUM=58
            TEMPERATURE_WAIT SENSOR=extruder MINIMUM=205
            TEMPERATURE_WAIT SENSOR=extruder1 MINIMUM=20
            M83
            ;LAYER_CHANGE
            G1 X10 Y10 Z0.2 F1800
            G1 X20 Y10 E0.4
            TURN_OFF_HEATERS

            """)
        #expect(report.issues == [])
    }
}

@Suite("G-code guard: extrusion")
struct ExtrusionTests {
    @Test("Far too much filament for the distance fails")
    func over() {
        let found = issues(check(start + "G1 X20 Y10 E5 F1800\n" + end), .extrusionInRange)
        #expect(found.count == 1)
        #expect(found.first?.severity == .failure)
        #expect(found.first?.limit.map { abs($0 - 0.64) < 1e-9 } == true)
        #expect(found.first?.value.map { $0 > 1 } == true)
    }

    @Test("Far too little warns")
    func under() {
        let found = issues(check(start + "G1 X100 Y10 E0.01 F1800\nG1 X100 Y10.5 E0.00001\n" + end), .extrusionInRange)
        #expect(found.map(\.severity) == [.warning])
        #expect(found.first?.line == 12)
    }

    @Test("A huge single extrusion fails; a long retraction warns")
    func single() {
        let found = issues(check(start + "G1 E150 F300\nG1 E-25 F1800\n" + end), .extrusionInRange)
        #expect(found.map(\.severity) == [.failure, .warning])
        #expect(found.map(\.value) == [150, 25])
    }

    @Test("Absolute extrusion counts the difference")
    func absolute() {
        let report = check(start + "M82\nG92 E1000\nG1 X20 Y10 E1000.4 F1800\nG1 X20 Y20 E1000.8\n" + end)
        #expect(issues(report, .extrusionInRange).isEmpty)
        #expect(report.isPassing)
    }

    @Test("M83 survives G90; G91 makes extrusion relative")
    func modes() {
        // Relative, the retraction is 25 mm; read as absolute it would be 115 or 75.
        let m83 = check(start + "G1 E90 F300\nG90\nG1 E-25\n" + end)
        #expect(issues(m83, .extrusionInRange).map(\.value) == [25])
        let g91 = check(start + "M82\nG92 E0\nG1 E50 F300\nG91\nG1 E-25\nG90\n" + end)
        #expect(issues(g91, .extrusionInRange).map(\.value) == [25])
    }

    @Test("Volumetric extrusion (M200) is in cubic millimeters")
    func volumetric() {
        let report = check(start + "M200 D1.75\nG1 X20 Y10 E1 F1800\nG1 X20 Y20 E1\nM200 S0\nG1 X10 Y20 E0.4\nM200 D0\n" + end)
        #expect(issues(report, .extrusionInRange).isEmpty)
        let over = check(start + "M200 D1.75\nG1 X20 Y10 E9 F1800\n" + end)
        #expect(issues(over, .extrusionInRange).map(\.severity) == [.failure])
    }

    @Test("The nozzle sets the default limit")
    func nozzle() {
        let report = check(start + "G1 X20 Y10 E5 F1800\n" + end) { $0.nozzleDiameter = 1.2 }
        #expect(issues(report, .extrusionInRange).isEmpty)
    }
}

@Suite("G-code guard: speeds and accelerations")
struct SpeedTests {
    @Test("A zero feed rate on a move fails")
    func zero() {
        let found = issues(check(start + "G1 X20 Y10 E0.4 F0\n" + end), .speedsInRange)
        #expect(found.map(\.severity) == [.failure])
    }

    @Test("Moves faster than the machine get one notice per axis")
    func clamped() {
        let report = check(start + "G1 X20 Y10 E0.4 F36000\nG1 X20 Y20 E0.4\nG1 Z0.6 F9000\nG1 Z0.2\nG1 E-1 F6000\n" + end) {
            $0.maximumSpeed = 300
            $0.maximumZSpeed = 10
            $0.maximumExtruderSpeed = 60
        }
        let found = issues(report, .speedsInRange)
        #expect(found.map(\.severity) == [.notice, .notice, .notice])
        #expect(found.map(\.line) == [12, 14, 16])
        #expect(found.map(\.value) == [600, 150, 100])
        #expect(found[0].message.contains("2 moves"))
        #expect(report.isPassing)
    }

    @Test("Raising the firmware's limits above the machine's warns")
    func limits() {
        let report = check(start + "M203 X600 Y600 Z20 E100\nM201 X5000 Y5000 Z200 E9000\nM204 S4000 R6000\nSET_VELOCITY_LIMIT VELOCITY=700 ACCEL=3000\n" + end) {
            $0.maximumSpeed = 500
            $0.maximumZSpeed = 10
            $0.maximumExtruderSpeed = 60
            $0.maximumAcceleration = 2000
            $0.maximumZAcceleration = 100
            $0.maximumExtruderAcceleration = 5000
        }
        #expect(issues(report, .speedsInRange).map(\.line) == [12, 12, 12, 12, 15])
        #expect(issues(report, .accelerationsInRange).map(\.line) == [13, 13, 13, 13, 14, 14, 15])
        #expect((issues(report, .speedsInRange) + issues(report, .accelerationsInRange)).allSatisfy { $0.severity == .warning })
    }

    @Test("Without machine limits only zero feed rates are checked")
    func unlimited() {
        let report = check(start + "G1 X20 Y10 E0.4 F99999\nM204 S99999\n" + end)
        #expect(report.issues == [])
        let noFeedRate = check("G28\nM190 S60\nM109 S200\n;LAYER_CHANGE\nG1 X10 Y10 Z0.2\nG1 X20 Y10 E0.4\n" + end) {
            $0.maximumSpeed = 1
        }
        #expect(noFeedRate.issues == [])
    }
}

@Suite("G-code guard: start and end")
struct EndTests {
    @Test("Heaters left on at the end fail")
    func heatersOn() {
        let found = issues(check(start + "G1 X20 Y10 E0.4 F1800\nG1 Z10\nM104 S0\n"), .completeEnd)
        #expect(found.count == 1)
        #expect(found.first?.severity == .failure)
        #expect(found.first?.message.contains("bed") == true)
        #expect(found.first?.message.contains("hotend") == false)
    }

    @Test("Every hotend left on is named; a start macro's heaters count as on")
    func heatersNamed() {
        let tools = check(start + "M109 T1 S210\nG1 X20 Y10 E0.4 F1800\nM104 T0 S0\nM140 S0\nG1 Z10\n")
        #expect(issues(tools, .completeEnd).first?.message.contains("hotend T1 at 210 °C") == true)
        let macro = check("PRINT_START\nG1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nG1 Z10\n")
        #expect(issues(macro, .completeEnd).first?.message.contains("(hotend, bed)") == true)
    }

    @Test("An end macro after the heaters are off needs no notice")
    func endMacroAfterOff() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\n" + end + "PRINT_END\n")
        #expect(issues(report, .completeEnd).isEmpty)
    }

    @Test("An end macro is assumed to turn the heaters off, with a notice")
    func endMacro() {
        let report = check(start + "G1 X20 Y10 E0.4 F1800\nPRINT_END\n")
        #expect(issues(report, .completeEnd).map(\.severity) == [.notice])
        #expect(report.isPassing)
    }

    @Test("A file that ends with an extrusion is cut off")
    func endsMidPrint() {
        let found = issues(check(start + "G1 X20 Y10 E0.4 F1800\nM104 S0\nM140 S0\nG1 X20 Y20 E0.4"), .notTruncated)
        #expect(found.map(\.line) == [15])
    }

    @Test("A missing footer the header promised is a truncation")
    func footer() {
        let orca = check("; HEADER_BLOCK_START\n; generated by OrcaSlicer 2.5.3\n; HEADER_BLOCK_END\n; EXECUTABLE_BLOCK_START\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end)
        #expect(issues(orca, .notTruncated).count == 1)
        let complete = check("; EXECUTABLE_BLOCK_START\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end + "; EXECUTABLE_BLOCK_END\n")
        #expect(issues(complete, .notTruncated).isEmpty)
        let prusa = check("; generated by PrusaSlicer 2.9.0\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end + "; prusaslicer_config = begin\n")
        #expect(issues(prusa, .notTruncated).count == 1)
        let prusaComplete = check("; generated by PrusaSlicer 2.9.0\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end
                                  + "; prusaslicer_config = begin\n; prusaslicer_config = end\n")
        #expect(issues(prusaComplete, .notTruncated).isEmpty)
        let cura = check(";Generated with Cura_SteamEngine 5.7.0\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end)
        #expect(issues(cura, .notTruncated).count == 1)
        let curaComplete = check(";Generated with Cura_SteamEngine 5.7.0\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end + ";End of Gcode\n")
        #expect(issues(curaComplete, .notTruncated).isEmpty)
    }

    @Test("Fewer layers than the header promised is a truncation")
    func layerCount() {
        let found = issues(check("; total layer number: 3\n" + start + "G1 X20 Y10 E0.4 F1800\n" + end), .notTruncated)
        #expect(found.first?.value == 1)
        #expect(found.first?.limit == 3)
    }
}

@Suite("G-code guard: files")
struct GuardFileTests {
    /// The OrcaSlicer 2.5.3 file the sample project bundles (a 28 mm mini for an Ender-3 Pro).
    static let mini = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // GCodeKitTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // package root
        .appendingPathComponent("Examples/SlicingModels/SlicingModels/Resources/Mini.gcode")

    @Test("Real OrcaSlicer output passes on an Ender-3-class machine")
    func orca() async throws {
        var configuration = ender3()
        configuration.hotendTemperatureRange = 190...230
        configuration.bedTemperatureRange = 50...70
        configuration.maximumSpeed = 500
        configuration.maximumZSpeed = 10
        configuration.maximumExtruderSpeed = 60
        configuration.maximumAcceleration = 500
        configuration.maximumZAcceleration = 100
        configuration.maximumExtruderAcceleration = 5000
        let report = try await GCodeGuard(configuration: configuration).check(contentsOf: Self.mini)
        #expect(report.isPassing)
        #expect(report.failures == [])
        #expect(report.warnings == [])
        // Orca lifts Z at travel speed and retracts while wiping a little faster than the
        // extruder's limit; the firmware slows both down.
        #expect(report.notices.map(\.rule) == [.speedsInRange, .speedsInRange])
        #expect(report.notices.first?.value == 150)
        #expect(report.notices.last?.message.contains("extruder") == true)
        #expect(report.lineCount == 94_118)
    }

    @Test("With the defaults, the file's own bed and height are used")
    func defaults() async throws {
        let report = try await GCodeGuard().check(contentsOf: Self.mini)
        #expect(report.issues == [])
        #expect(report.configuration.bedShape == [SIMD2(0, 0), SIMD2(220, 0), SIMD2(220, 220), SIMD2(0, 220)])
        #expect(report.configuration.maximumZ == 250)
        #expect(report.configuration.nozzleDiameter == 0.4)
        #expect(report.configuration.filamentDiameter == 1.75)
    }

    @Test("Bytes in memory give the same report as the file")
    func data() async throws {
        let guardian = GCodeGuard(configuration: ender3())
        let fromFile = try await guardian.check(contentsOf: Self.mini)
        #expect(guardian.check(data: try Data(contentsOf: Self.mini)) == fromFile)
    }

    @Test("An empty file has nothing to report")
    func empty() {
        let report = GCodeGuard().check(string: "")
        #expect(report.issues == [] && report.lineCount == 0 && report.isPassing)
    }

    @Test("Lines are joined across chunks, and an endless line is cut off")
    func chunks() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("guard-\(UUID().uuidString).gcode")
        defer { try? FileManager.default.removeItem(at: url) }
        // A comment line longer than a chunk, then a bad move split across the next boundary.
        let long = "; " + String(repeating: "x", count: (1 << 20) + 100) + "\n"
        let padding = String(repeating: ";\n", count: ((1 << 20) - 200) / 2)
        let text = start + long + padding + "G1 X300 Y10 E0.4 F1800\n" + end
        try Data(text.utf8).write(to: url)
        let report = try await GCodeGuard(configuration: ender3()).check(contentsOf: url)
        #expect(issues(report, .insideBed).map(\.line) == [13 + padding.count / 2])
        #expect(report.lineCount == 17 + padding.count / 2)
    }

    @Test("Cancelling the task stops the check")
    func cancel() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await GCodeGuard().check(contentsOf: Self.mini)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("A missing file throws")
    func missing() async {
        await #expect(throws: (any Error).self) {
            try await GCodeGuard().check(contentsOf: URL(fileURLWithPath: "/nonexistent/file.gcode"))
        }
    }

    @Test("A configuration takes what the file's metadata knows")
    func fromMetadata() {
        var metadata = GCodeDocument.Metadata()
        metadata.bedShape = [SIMD2(0, 0), SIMD2(250, 0), SIMD2(250, 210), SIMD2(0, 210)]
        metadata.printableHeight = 220
        metadata.nozzleDiameter = 0.6
        metadata.filamentDiameter = 2.85
        let configuration = GCodeGuard.Configuration(metadata: metadata)
        #expect(configuration.bedShape == metadata.bedShape)
        #expect(configuration.maximumZ == 220)
        #expect(configuration.nozzleDiameter == 0.6)
        #expect(configuration.filamentDiameter == 2.85)
        #expect(configuration.maximumHotendTemperature == GCodeGuard.Configuration().maximumHotendTemperature)
    }
}

@Suite("G-code guard: commands with text arguments")
struct GuardTextArgumentTests {
    @Test("Bare-axis homing, object labels, and messages aren't malformed numbers")
    func textArguments() {
        let report = check("G28 X Y\nG28 Z\nM190 S60\nM109 S200\nM83\nM486 T1\nM486 S0 A\"Part 1\"\nM486 AMyPart\n"
                           + "M117 Printing 50% of E3\nM118 E1 X-only text\n;LAYER_CHANGE\n;Z:0.2\n"
                           + "G1 X10 Y10 Z0.2 F1800\nG1 X20 Y10 E0.4\nM104 S0\nM140 S0\n") {
            $0.bedShape = [[0, 0], [220, 0], [220, 220], [0, 220]]
            $0.maximumZ = 250
        }
        #expect(report.issues.isEmpty, "\(report.issues.map(\.message))")
    }
}

@Suite("G-code guard: start code before the first layer")
struct StartCodeTests {
    /// Homes, heats, and waits, without a layer marker.
    private let warmUp = "G28\nG90\nM83\nM140 S60\nM190 S60\nM109 S200\n"
    /// Waits 9 mm in front of the bed, then purges 8 mm in front of it: 10 mm of filament over
    /// 10 mm, 2.41 mm² in cross-section.
    private let waitAndPurge = "G1 Z10 F720\nG1 X110 Y-9 F4800\nG1 X30 Y-8 Z0.2 F6000\nG1 X40 E10 F500\nG1 X70 E9 F800\n"
    private let firstLayer = ";LAYER_CHANGE\n;Z:0.2\nG1 X10 Y10 Z0.2 F9000\nG1 X20 Y10 E0.4 F1800\n"

    @Test("A thick purge line and a wait off the bed pass before the first layer")
    func startCode() {
        let report = check(warmUp + waitAndPurge + firstLayer + end)
        #expect(report.issues.isEmpty, "\(report.issues.map(\.message))")
    }

    @Test("Every slicer's first layer marker ends the start code", arguments: [";LAYER_CHANGE", "; CHANGE_LAYER", ";LAYER:0"])
    func markers(marker: String) {
        let layer = marker + "\nG1 X10 Y10 Z0.2 F9000\nG1 X20 Y10 E0.4 F1800\n"
        let startCode = check(warmUp + waitAndPurge + layer + end)
        #expect(startCode.issues.isEmpty, "\(startCode.issues.map(\.message))")
        let print = check(warmUp + layer + waitAndPurge + end)
        #expect(issues(print, .insideBed).map(\.line) == [11, 12, 13, 14])
    }

    @Test("The purge line's limit doesn't shrink with the nozzle", arguments: [0.25, 0.4, 0.6, 0.8])
    func anyNozzle(diameter: Double) {
        let report = check(warmUp + waitAndPurge + firstLayer + end) { $0.nozzleDiameter = diameter }
        #expect(report.isPassing, "\(report.failures.map(\.message))")
    }

    @Test("The same moves after the first layer marker fail, with the print's limits")
    func print() {
        let report = check(warmUp + firstLayer + waitAndPurge + "G1 X10 Y10 Z0.2\n" + end)
        let bounds = issues(report, .insideBed)
        #expect(bounds.map(\.line) == [12, 13, 14, 15])  // the wait, the way to the purge line, and the line itself
        #expect(bounds.map(\.limit) == [5.01, 5.01, 0.01, 0.01])
        let thick = issues(report, .extrusionInRange)
        #expect(thick.map(\.line) == [14, 15])
        #expect(thick.first?.limit.map { abs($0 - 0.64) < 1e-9 } == true)
    }

    @Test("The next layer marker keeps the findings of the layer before it")
    func laterMarkers() {
        let secondLayer = ";LAYER_CHANGE\n;Z:0.4\nG1 X10 Y10 Z0.4 F9000\nG1 X20 Y10 E0.4 F1800\n"
        let report = check(warmUp + firstLayer + waitAndPurge + "G1 X10 Y10 Z0.2\n" + secondLayer + end)
        #expect(issues(report, .insideBed).map(\.line) == [12, 13, 14, 15])
        #expect(issues(report, .extrusionInRange).map(\.line) == [14, 15])
    }

    @Test("Without a layer marker the whole file gets the print's limits")
    func noMarkers() {
        let report = check(warmUp + waitAndPurge + "G1 X10 Y10 Z0.2 F9000\nG1 X20 Y10 E0.4 F1800\n" + end)
        let bounds = issues(report, .insideBed)
        #expect(bounds.map(\.line) == [8, 9, 10, 11])
        #expect(bounds.map(\.limit) == [5.01, 5.01, 5.01, 5.01])
        let thick = issues(report, .extrusionInRange)
        #expect(thick.map(\.line) == [10, 11])
        #expect(thick.first?.limit.map { abs($0 - 0.64) < 1e-9 } == true)
    }

    @Test("Without a layer marker a finding never mentions start code, however far past its limits")
    func noMarkersBeyondStartCode() {
        let report = check(warmUp + "G1 X110 Y-10.2 Z10 F4800\nG1 X30 Y10 Z0.2\nG1 X40 E20 F500\n" + end)
        let bounds = issues(report, .insideBed)
        #expect(bounds.map(\.limit) == [5.01])
        #expect(bounds.map(\.message) == [
            "Travels to X 110 Y -10.2, 10.2 mm outside the bed (220 × 220 mm); the head may go 5 mm beyond it.",
        ])
        let thick = issues(report, .extrusionInRange)
        #expect(thick.map(\.line) == [9])
        #expect(thick.first?.limit.map { abs($0 - 0.64) < 1e-9 } == true)
        #expect(thick.first?.message.hasSuffix("more than 0.64 mm².") == true)
    }

    @Test("Without a layer marker the findings of one line keep their order")
    func noMarkersOrder() {
        let found = issues(check(warmUp + "G1 X110 Y-8 Z-1 F4800\n" + end), .insideBed)
        #expect(found.map(\.message) == [
            "Travels to X 110 Y -8, 8 mm outside the bed (220 × 220 mm); the head may go 5 mm beyond it.",
            "Moves to Z -1, below the bed.",
        ])
    }

    @Test("Without a layer marker the last line counts too, even when it doesn't end in a newline")
    func noMarkersLastLine() {
        let bounds = issues(check(warmUp + "G1 X110 Y-9 F4800"), .insideBed)
        #expect(bounds.map(\.line) == [7])
        #expect(bounds.map(\.limit) == [5.01])
    }

    @Test("Without a layer marker the report keeps the first issues and counts the rest")
    func noMarkersCap() {
        // Every other move is outside the start code's limit too.
        let moves = (1...10).map { "G1 X110 Y\($0.isMultiple(of: 2) ? -50 - $0 : -8)\n" }.joined()
        let report = check(warmUp + moves + end) { $0.maximumIssuesPerRule = 3 }
        #expect(issues(report, .insideBed).map(\.line) == [7, 8, 9])
        #expect(report.omittedIssueCounts[.insideBed] == 7)
    }

    @Test("Start code far outside the printer fails", arguments: ["G1 X110 Y-30 F4800", "G1 X260 Y10 F4800", "G1 X110 Y-30 E5 F500"])
    func farOutside(line: String) {
        let report = check(warmUp + line + "\n" + firstLayer + end)
        #expect(issues(report, .insideBed).map(\.severity) == [.failure])
        #expect(issues(report, .insideBed).first?.line == 7)
    }

    @Test("A pile of filament in one place fails in the start code", arguments: ["G1 X111 Y10 E20 F500", "G1 E150 F500"])
    func pile(line: String) {
        let report = check(warmUp + "G1 X110 Y10 Z0.2 F4800\n" + line + "\n" + firstLayer + end)
        #expect(issues(report, .extrusionInRange).map(\.severity) == [.failure])
        #expect(issues(report, .extrusionInRange).first?.line == 8)
    }

    @Test("Moves the start code may make don't crowd out one it may not")
    func notCrowdedOut() {
        let allowed = (1...30).map { "G1 X\(100 + $0) Y-8 F4800\n" }.joined()
        let report = check(warmUp + allowed + "G1 X110 Y-30\n" + firstLayer + end) { $0.maximumIssuesPerRule = 5 }
        #expect(issues(report, .insideBed).map(\.line) == [37])
        #expect(report.omittedIssueCounts.isEmpty)
    }

    @Test("The start code's limits can be tightened, but never below the print's")
    func limits() {
        let text = warmUp + waitAndPurge + firstLayer + end
        let tight = check(text) {
            $0.startMargin = 7
            $0.maximumStartCrossSection = 2
        }
        #expect(issues(tight, .insideBed).map(\.limit) == [7.01, 7.01, 7.01, 7.01])
        #expect(issues(tight, .extrusionInRange).map(\.limit) == [2])
        let printLimits = check(text) {
            $0.startMargin = 0
            $0.travelMargin = 9
            $0.maximumStartCrossSection = 0
            $0.maximumCrossSection = 2.5
        }
        #expect(printLimits.isPassing, "\(printLimits.failures.map(\.message))")
    }
}

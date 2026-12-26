// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import GCodeKit
import SlicerKit
import SlicerKitConformance
import SlicerKitOrca
import Testing
#if canImport(UIKit)
import UIKit
#endif

/// OrcaSlicer through SlicerKit's Swift API, the way an app uses it. Runs where the engine
/// binary exists (iOS, the iOS Simulator); skipped elsewhere.
@Suite("OrcaSlicer through SlicingSession", .enabled(if: OrcaSlicerEngine().availability == .available))
struct OrcaSlicerEngineTests {
    let engine = OrcaSlicerEngine()

    static let printerName = "Creality Ender-3 Pro 0.4 nozzle"
    static let processName = "0.20mm Standard @Creality Ender3 Pro 0.4"
    static let filamentName = "Generic PLA @System"

    func configuration() async throws -> SlicingSession.Configuration {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: Self.printerName)
        var configuration = SlicingSession.Configuration(
            printer: printer,
            process: try library.process(named: Self.processName, for: printer),
            filament: try library.filament(named: Self.filamentName, for: printer))
        configuration.overrides = ["curr_bed_type": "Textured PEI Plate", "sparse_infill_density": "15%"]
        return configuration
    }

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlicerKitOrcaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A 20 mm cube as an ASCII STL, corner at the origin.
    func writeCube(size: Double, in folder: URL) throws -> URL {
        let s = size
        let v: [(Double, Double, Double)] = [(0,0,0), (s,0,0), (s,s,0), (0,s,0), (0,0,s), (s,0,s), (s,s,s), (0,s,s)]
        let faces = [(0,2,1), (0,3,2), (4,5,6), (4,6,7), (0,1,5), (0,5,4), (1,2,6), (1,6,5), (2,3,7), (2,7,6), (3,0,4), (3,4,7)]
        var text = "solid cube\n"
        for (a, b, c) in faces {
            text += "facet normal 0 0 0\nouter loop\n"
            for i in [a, b, c] { text += "vertex \(v[i].0) \(v[i].1) \(v[i].2)\n" }
            text += "endloop\nendfacet\n"
        }
        text += "endsolid cube\n"
        let url = folder.appendingPathComponent("cube_\(Int(size))mm.stl")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("Common settings reach Orca's keys, supports included")
    func commonSettings() async throws {
        var configuration = try await configuration()
        configuration.overrides["sparse_infill_density"] = nil  // an override would win over the common setting
        configuration.common[.supports] = .choice("tree")
        configuration.common[.infillDensity] = .percent(25)
        configuration.common[.bedTemperature] = .celsius(65)
        let folder = try folder()
        let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [try writeCube(size: 20, in: folder)]),
                                         configuration: configuration)
        try session.process(requests: [.resolvedSettings])
        var values: [SettingKey: String] = [:]
        for try await output in session.outputs {
            if case .requestComplete(_, .resolvedSettings(let settings)) = output { values = settings.values }
            if case .requestError(_, let error) = output { throw error }
            if case .processingComplete = output { break }
        }
        #expect(values["enable_support"] == "1")
        #expect(values["support_type"] == "tree(auto)")
        #expect(values["sparse_infill_density"] == "25%")
        #expect(values["textured_plate_temp"] == "65")
    }

    #if canImport(UIKit)
    @Test("Thumbnails show the model: opaque in the middle, transparent at the corners")
    func thumbnailsShowTheModel() async throws {
        var configuration = try await configuration()
        configuration.thumbnails = [.init(width: 96, height: 96)]
        let folder = try folder()
        let file = try await SlicingSession.slice(Plate(modelsAt: [try writeCube(size: 20, in: folder)]), with: engine,
                                                  configuration: configuration, to: folder.appendingPathComponent("t.gcode"))
        let thumbnail = try #require(file.thumbnails.first)
        let image = try #require(UIImage(data: thumbnail.data)?.cgImage)
        #expect(image.width == 96 && image.height == 96)

        var pixels = [UInt8](repeating: 0, count: 96 * 96 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 96, height: 96, bitsPerComponent: 8,
                                          bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 96))
            return true
        }
        #expect(drawn)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * 96 + x) * 4 + 3] }
        #expect(alpha(48, 48) == 255, "the middle is the model")
        #expect(alpha(0, 0) == 0 && alpha(95, 95) == 0, "the corners are background")
        let opaque = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0 }.count
        #expect(opaque > 96 * 96 / 5 && opaque < 96 * 96 * 9 / 10, "the model covers \(opaque) of \(96 * 96) pixels")
    }
    #endif

    @Test("The engine describes itself")
    func descriptor() {
        #expect(engine.descriptor.id == "orcaslicer")
        #expect(engine.descriptor.name == "OrcaSlicer")
        #expect(engine.descriptor.license == "AGPL-3.0-only")
        #expect(engine.descriptor.capabilities.isSuperset(of: [.cancel, .progress, .stlInput, .objInput, .threeMFInput, .thumbnails]))
    }

    @Test("The bundled profiles include the Ender-3 Pro with matching processes and filaments")
    func bundledProfiles() async throws {
        let clock = ContinuousClock()
        var library: ProfileLibrary?
        let elapsed = try await clock.measure { library = try await engine.bundledProfiles }
        let profiles = try #require(library)
        print("bundled profiles: \(profiles.printers.count) printers, \(profiles.processes.count) processes, \(profiles.filaments.count) filaments in \(elapsed)")
        let printer = try profiles.printer(named: Self.printerName)
        #expect(printer.vendor == "Creality")
        #expect(printer.model == "Creality Ender-3 Pro")
        #expect(printer.nozzleDiameter == 0.4)
        #expect(profiles.processes(for: printer).contains { $0.name == Self.processName })
        #expect(profiles.filaments(for: printer).contains { $0.name == Self.filamentName })
    }

    /// Whether the engine binary's catalog names what printers start with; the published binary
    /// may be older than these sources until the next release.
    static func namesDefaults() async throws -> Bool {
        try await OrcaSlicerEngine().bundledProfiles.printers.contains { $0.defaultProcessID != nil }
    }

    @Test("The Ender-3 Pro starts with the process and filament Orca's own profiles name",
          .enabled("the engine binary is older than the catalog's defaults") { try await namesDefaults() })
    func printerDefaults() async throws {
        let library = try await engine.bundledProfiles
        let printer = try library.printer(named: Self.printerName)
        #expect(library.defaultProcess(for: printer)?.name == "0.20mm Standard @Creality Ender3 Pro 0.4")
        #expect(library.defaultFilament(for: printer)?.name == "Generic PLA @Creality")
        let petg = try #require(library.defaultFilament(for: printer, material: "PETG"))
        #expect(petg.name.contains("Generic PETG"))

        // Orca names some defaults that aren't there or aren't meant for the printer; the shim leaves those out.
        for printer in library.printers {
            if printer.defaultProcessID != nil { #expect(library.defaultProcess(for: printer) != nil, "\(printer.name)") }
            if printer.defaultFilamentID != nil { #expect(library.defaultFilament(for: printer) != nil, "\(printer.name)") }
        }
        let withProcess = library.printers.filter { $0.defaultProcessID != nil }.count
        let withFilament = library.printers.filter { $0.defaultFilamentID != nil }.count
        print("defaults: \(withProcess) processes and \(withFilament) filaments for \(library.printers.count) printers")
    }

    @Test("A saved printer finds its Orca profile, and one Orca doesn't carry finds none")
    func savedPrinter() async throws {
        let library = try await engine.bundledProfiles
        #expect(library.matchingPrinter(vendor: nil, model: "Ender-3 Pro", nozzleDiameter: 0.4)?.name == Self.printerName)
        #expect(library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro")?.name == Self.printerName)
        #expect(library.matchingPrinter(vendor: "Nobody", model: "Printer 9000", nozzleDiameter: 0.4) == nil)
    }

    @Test("The shared settings of a choice of profiles read back without a plate")
    func settingsWithoutAPlate() async throws {
        var configuration = try await configuration()
        let values = try await engine.commonSettings(for: configuration)
        #expect(values[.layerHeight] == .millimeters(0.2))
        #expect(values[.infillDensity] == .percent(15))
        #expect(values[.supports] == .choice("off"))
        print("shared settings: \(values.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", "))")
        for choice in ["normal", "tree"] {
            configuration.common[.supports] = .choice(choice)
            #expect(try await engine.commonSettings(for: configuration)[.supports] == .choice(choice))
        }
    }

    @Test("A 20 mm cube slices through SlicingSession.slice")
    func sliceCube() async throws {
        let folder = try folder()
        let output = folder.appendingPathComponent("cube_20mm.gcode")
        let plate = Plate(modelsAt: [try writeCube(size: 20, in: folder)])
        let configuration = try await configuration()

        let clock = ContinuousClock()
        var sliced: GCodeFile?
        let elapsed = try await clock.measure {
            sliced = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: output)
        }
        let file = try #require(sliced)
        print("cube_20mm: \(elapsed), \(file.layerCount) layers, \(file.estimate)")
        #expect(file.layerCount == 100)
        #expect(file.estimate.duration > .seconds(10 * 60) && file.estimate.duration < .seconds(60 * 60))
        #expect(file.estimate.filamentGrams > 2 && file.estimate.filamentGrams < 8)
        #expect(file.engine.id == "orcaslicer")

        // GCodeKit reads what the engine wrote.
        let metadata = try GCodeDocument.metadata(contentsOf: output)
        #expect(metadata.layerHeight == 0.2)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.contains("M190 S55"), "the PEI plate's bed temperature")
        #expect(text.contains(";TYPE:Outer wall"))
    }

    @Test("Progress, stages, and completion arrive on outputs")
    func outputs() async throws {
        let folder = try folder()
        let output = folder.appendingPathComponent("cube.gcode")
        let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [try writeCube(size: 20, in: folder)]),
                                         configuration: try await configuration())
        try session.process(requests: [.gcode(to: output)])
        var fractions: [Double] = []
        var stages: [SlicingSession.Stage] = []
        var completed = false
        for try await event in session.outputs {
            switch event {
            case .requestProgress(_, let fraction): fractions.append(fraction)
            case .requestProgressInfo(_, let info): if let stage = info.stage { stages.append(stage) }
            case .requestComplete(_, .gcode): completed = true
            case .requestError(_, let error): Issue.record("slice failed: \(error)")
            case .processingComplete, .processingCancelled: break
            default: continue
            }
            if case .processingComplete = event { break }
        }
        #expect(completed)
        #expect(fractions == fractions.sorted())
        #expect(fractions.last == 1)
        #expect(stages.first == .prepare && stages.last == .gcode)
    }

    @Test("Cancelling a big slice ends with processingCancelled")
    func cancel() async throws {
        let folder = try folder()
        let session = try SlicingSession(engine: engine, plate: Plate(modelsAt: [try writeCube(size: 150, in: folder)]),
                                         configuration: try await configuration())
        try session.process(requests: [.gcode(to: folder.appendingPathComponent("big.gcode"))])
        var cancelled = false
        for try await event in session.outputs {
            if case .requestProgress(_, let fraction) = event, fraction > 0.1 { session.cancel() }
            if case .processingCancelled = event { cancelled = true; break }
            if case .processingComplete = event { break }
        }
        #expect(cancelled)
    }

    /// Whether the engine binary has the shim of ABI 1.1 (error detail, joined vertices); the
    /// published binary may be older than these sources until the next release.
    static let hasABI11 = OrcaSlicerEngine().nativeEngine.library.abiMinor >= 1

    @Test("The twisted vase slices at 96 and 128 steps around, indexed or as a triangle soup (#66)",
          .enabled(if: hasABI11), arguments: [96, 128], [false, true])
    func twistedVase(segments: Int, soup: Bool) async throws {
        let fixture = ConformanceFixture.twistedVase(segments: segments)
        let file = try await SlicingSession.slice(soup ? fixture.soupPlate : fixture.meshPlate, with: engine,
                                                  configuration: try await configuration(),
                                                  to: try folder().appendingPathComponent("\(fixture.id).gcode"))
        #expect(file.layerCount == 450)
        #expect(!file.warnings.contains { $0.code == "empty_layers" })
    }

    @Test("A cone on its tip fails with Orca's reason, the object, and the height", .enabled(if: hasABI11))
    func emptyFirstLayer() async throws {
        // 20 mm tall, from a point on the bed to 20 mm across: nothing to print at 0.2 mm.
        let sides = 64
        var vertices: [SIMD3<Float>] = [[0, 0, 0], [0, 0, 20]]
        var indices: [UInt32] = []
        for i in 0..<sides {
            let angle = Float(i) / Float(sides) * 2 * .pi
            vertices.append([10 * cos(angle), 10 * sin(angle), 20])
            let a = UInt32(2 + i), b = UInt32(2 + (i + 1) % sides)
            indices += [0, b, a, 1, a, b]
        }
        let plate = Plate(models: [Plate.Model(mesh: Plate.Mesh(vertices: vertices, indices: indices), name: "Tip")])
        let error = await #expect(throws: SlicingSession.Error.self) {
            try await SlicingSession.slice(plate, with: engine, configuration: try await configuration(),
                                           to: try folder().appendingPathComponent("tip.gcode"))
        }
        guard case .unprintable(let problem)? = error else {
            Issue.record("expected unprintable, got \(String(describing: error))")
            return
        }
        #expect(problem.code == "empty_first_layer")
        #expect(problem.objects == ["Tip"])
        #expect(problem.height == 0.2)
        #expect(problem.message.hasPrefix("Tip: "))
        #expect(error?.recoverySuggestion != nil)
    }

    @Test("An unknown override fails with unknownSetting")
    func unknownOverride() async throws {
        let folder = try folder()
        var configuration = try await configuration()
        configuration.overrides["no_such_setting"] = "1"
        await #expect(throws: SlicingSession.Error.unknownSetting("no_such_setting")) {
            _ = try await SlicingSession.slice(Plate(modelsAt: [try writeCube(size: 20, in: folder)]), with: engine,
                                               configuration: configuration, to: folder.appendingPathComponent("x.gcode"))
        }
    }
}

/// SlicerKit's conformance kit against OrcaSlicer. The report goes where SLICERKIT_RESULTS
/// points (TEST_RUNNER_SLICERKIT_RESULTS under xcodebuild), for the scoreboard.
@Suite("OrcaSlicer conformance", .enabled(if: OrcaSlicerEngine().availability == .available))
struct OrcaConformanceTests {
    @Test("OrcaSlicer passes the conformance kit")
    func conformance() async throws {
        var options = ConformanceSuite.Options()
        options.printer = OrcaSlicerEngineTests.printerName
        options.process = OrcaSlicerEngineTests.processName
        options.filament = OrcaSlicerEngineTests.filamentName
        options.overrides = ["curr_bed_type": "Textured PEI Plate"]
        let report = await ConformanceSuite(engine: OrcaSlicerEngine(), options: options).run()
        for check in report.checks where check.outcome != .passed {
            print("conformance \(check.outcome.rawValue): \(check.id): \(check.detail ?? "")")
        }
        for check in report.failures {
            Issue.record("\(check.id): \(check.detail ?? "")")
        }
        try report.writeIfRequested()
    }
}

@Suite("OrcaSlicer engine availability")
struct OrcaSlicerAvailabilityTests {
    @Test("Without the engine binary the engine reports itself unavailable instead of crashing")
    func availability() {
        let engine = OrcaSlicerEngine()
        #if os(iOS)
        #expect(engine.availability == .available)
        #else
        #expect(engine.availability != .available)
        #endif
    }
}

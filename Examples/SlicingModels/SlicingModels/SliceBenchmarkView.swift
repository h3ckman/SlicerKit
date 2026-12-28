// SPDX-License-Identifier: MPL-2.0
import CryptoKit
import OSLog
import SlicerKit
import SwiftUI

/// Slices the chosen model five times with each linked slicer, in turns, and measures the time and
/// memory of each slice. It shows that the slicers don't disturb each other: a slicer's file has to
/// be the same every time. Run it on a real device for numbers that mean something.
struct SliceBenchmarkView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var results: [String] = []
    @State private var isRunning = false

    var body: some View {
        Form {
            Section {
                Button(isRunning ? "Slicing…" : "Run") { Task { await run() } }
                    .disabled(isRunning || appModel.isSlicing || appModel.modelFile == nil)
            } footer: {
                Text("Slices \(appModel.modelFile?.name ?? "") for an Ender-3 Pro, five times with each slicer, in turns.")
            }
            if !results.isEmpty {
                Section("Results") {
                    ForEach(results, id: \.self) { Text($0).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }
        }
        .navigationTitle("Slicing Benchmark")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
    }

    private func run() async {
        guard let model = appModel.modelFile else { return }
        isRunning = true
        defer { isRunning = false }
        results = []
        report("First screen \(Format.ms(LaunchTime.toFirstScreen)) after the start, now \(Format.bytes(Memory.footprint()))")
        do {
            var runs: [SliceBenchmark] = []
            for engine in appModel.engines {
                let clock = ContinuousClock()
                let start = clock.now
                let library = try await engine.bundledProfiles
                report("\(engine.descriptor.name): \(library.printers.count) printers in \(Format.ms(clock.now - start)), now \(Format.bytes(Memory.footprint()))")
                runs.append(try SliceBenchmark(engine: engine, library: library))
            }
            var files: [String: Set<String>] = [:]
            for round in 1...5 {
                for run in runs {
                    let result = try await run.slice(model.url)
                    let name = run.engine.descriptor.name
                    files[name, default: []].insert(result.fingerprint)
                    report("\(round). \(name): \(Format.ms(result.duration)), peak \(Format.bytes(result.peak)), after \(Format.bytes(result.after)), \(result.isPassing ? "passed the check" : "FAILED THE CHECK")")
                }
            }
            for (name, fingerprints) in files.sorted(by: { $0.key < $1.key }) {
                report("\(name): \(fingerprints.count == 1 ? "the same file every time" : "\(fingerprints.count) DIFFERENT FILES")")
            }
        } catch {
            report("Failed: \(error.localizedDescription)")
        }
    }

    private func report(_ line: String) {
        results.append(line)
        print("BENCHMARK", line)
    }
}

/// One slicer with the printer that both slicers know, and what it starts with.
struct SliceBenchmark {
    struct Result {
        var duration: Duration
        /// The app's memory at its highest while it sliced, and once it was done.
        var peak: Int
        var after: Int
        var isPassing: Bool
        /// A hash of the file without the line that has the time in it.
        var fingerprint: String
    }

    let engine: any SlicingEngine
    let configuration: SlicingSession.Configuration

    init(engine: any SlicingEngine, library: ProfileLibrary) throws {
        guard let printer = library.matchingPrinter(vendor: "Creality", model: "Ender-3 Pro", nozzleDiameter: 0.4),
              let process = library.defaultProcess(for: printer),
              let filament = library.defaultFilament(for: printer, material: "PLA")
        else { throw ProfileLibrary.LookupError.notFound(kind: .printer, name: "Ender-3 Pro") }
        self.engine = engine
        configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)
    }

    func slice(_ model: URL) async throws -> Result {
        let output = URL.temporaryDirectory.appending(path: "benchmark.gcode")
        let watch = Task.detached(priority: .high) {
            var peak = Memory.footprint()
            while !Task.isCancelled {
                peak = max(peak, Memory.footprint())
                try? await Task.sleep(for: .milliseconds(2))
            }
            return peak
        }
        defer { watch.cancel() }
        let clock = ContinuousClock()
        let start = clock.now
        let file = try await SlicingSession.slice(Plate(modelsAt: [model]), with: engine, configuration: configuration, to: output)
        let duration = clock.now - start
        watch.cancel()
        let check = try await file.check(for: configuration.printer)
        return Result(duration: duration, peak: await watch.value, after: Memory.footprint(), isPassing: check.isPassing,
                      fingerprint: try Self.fingerprint(of: output))
    }

    private static func fingerprint(of url: URL) throws -> String {
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.split(separator: "\n").filter { !$0.contains("generated by") }
        return SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).description
    }
}

/// How long the app took from the start of its process to its first screen.
@MainActor
enum LaunchTime {
    private(set) static var toFirstScreen: Duration = .zero

    static func firstScreenAppeared() {
        guard toFirstScreen == .zero else { return }
        var process = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, UInt32(name.count), &process, &size, nil, 0) == 0 else { return }
        let start = process.kp_proc.p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        toFirstScreen = .seconds(Date.now.timeIntervalSince1970 - started)
        // In the system log, where Console finds it after a launch from the Home Screen too.
        let text = Format.ms(toFirstScreen)
        Logger(subsystem: "org.slicerkit.samples", category: "benchmark").notice("First screen \(text, privacy: .public) after the start")
    }
}

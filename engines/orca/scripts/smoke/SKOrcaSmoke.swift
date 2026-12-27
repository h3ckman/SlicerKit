// SPDX-License-Identifier: AGPL-3.0-only
//
// SKOrcaSmoke: a tiny iOS app that drives the OrcaSlicer engine (OrcaEngineCore.framework)
// through SlicerKit's C ABI, without SlicerKit's Swift layer. It loads the bundled profiles,
// resolves an Ender-3 Pro selection, slices a 20 mm cube (from an STL file and from an
// in-memory mesh), checks cancel and two error paths, and writes what happened to
// Documents/smoke.txt (also shown on screen). Built and packaged by build-smoke.sh; run-smoke.sh
// runs it on a simulator and says whether it passed.
//
// Launch arguments: `-firstSliceThreads 2` limits the first slice of the process to two threads
// (without it, one per core), and `-exitWhenDone YES` ends the app after the last check.
//
// Part of SlicerKitOrca (AGPL-3.0-only).
import Darwin
import Foundation
import OrcaEngineCore
import SKOrcaABI
import SwiftUI

// MARK: - Output

final class Log: @unchecked Sendable {
    static let shared = Log()
    private let lock = NSLock()
    private(set) var lines: [String] = []
    let url = URL.documentsDirectory.appending(path: "smoke.txt")

    func say(_ line: String) {
        lock.lock()
        lines.append(line)
        let text = lines.joined(separator: "\n") + "\n"
        lock.unlock()
        try? text.write(to: url, atomically: true, encoding: .utf8)
        print(line)
    }
}

func say(_ line: String) { Log.shared.say(line) }

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

/// Ends the process when the checks don't: a slice that hangs can't be cancelled.
final class Watchdog: Sendable {
    private let done = DispatchSemaphore(value: 0)

    init(seconds: Int) {
        Thread { [done] in
            guard done.wait(timeout: .now() + .seconds(seconds)) == .timedOut else { return }
            say("  FAIL no result after \(seconds) s")
            endProcess(status: 1)
        }.start()
    }

    func stop() { done.signal() }
}

/// Ends the app at once: exit() would wait for the engine's threads, which may hang.
func endProcess(status: Int32) -> Never {
    fflush(stdout)
    _exit(status)
}

// MARK: - The engine

struct Engine {
    let table: sk_engine_vtable
    let handle: OpaquePointer

    func lastError() -> String { table.last_error().map { String(cString: $0) } ?? "(no message)" }
}

final class Progress: @unchecked Sendable {
    var stages: [String] = []
    var last: Double = 0
    var monotonic = true
    var onProgress: ((Double) -> Void)?
}

let progressCallback: sk_progress_fn = { context, fraction, stage in
    let progress = Unmanaged<Progress>.fromOpaque(context!).takeUnretainedValue()
    if fraction < progress.last { progress.monotonic = false }
    progress.last = fraction
    if let stage, progress.stages.last != String(cString: stage) { progress.stages.append(String(cString: stage)) }
    progress.onProgress?(fraction)
}

let logCallback: sk_log_fn = { _, level, message in
    if let message, level.rawValue >= SK_LOG_WARNING.rawValue { say("    engine log: \(String(cString: message))") }
}

func json(_ object: Any) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
}

func parse(_ text: UnsafePointer<CChar>?) -> [String: Any] {
    guard let text else { return [:] }
    return (try? JSONSerialization.jsonObject(with: Data(String(cString: text).utf8))) as? [String: Any] ?? [:]
}

/// A 20 mm cube's triangles, Z up, corner at the origin.
func cube(size: Float) -> (vertices: [Float], indices: [UInt32]) {
    let s = size
    let vertices: [Float] = [0,0,0, s,0,0, s,s,0, 0,s,0, 0,0,s, s,0,s, s,s,s, 0,s,s]
    let indices: [UInt32] = [0,2,1, 0,3,2, 4,5,6, 4,6,7, 0,1,5, 0,5,4, 1,2,6, 1,6,5, 2,3,7, 2,7,6, 3,0,4, 3,4,7]
    return (vertices, indices)
}

func writeSTL(size: Float, to url: URL) throws {
    let (v, i) = cube(size: size)
    var text = "solid cube\n"
    for t in stride(from: 0, to: i.count, by: 3) {
        text += "facet normal 0 0 0\nouter loop\n"
        for k in 0..<3 {
            let n = Int(i[t + k]) * 3
            text += "vertex \(v[n]) \(v[n + 1]) \(v[n + 2])\n"
        }
        text += "endloop\nendfacet\n"
    }
    text += "endsolid cube\n"
    try text.write(to: url, atomically: true, encoding: .utf8)
}

/// Creates, optionally fills, runs, and destroys one job. Returns the status and the result.
func runJob(_ engine: Engine, _ document: [String: Any], mesh: (name: String, size: Float)? = nil,
            cancelAt: Double? = nil) -> (sk_status, [String: Any], Progress, TimeInterval) {
    var job: OpaquePointer?
    let created = engine.table.job_create(engine.handle, json(document), &job)
    guard created == SK_OK, let job else { return (created, ["error": engine.lastError()], Progress(), 0) }
    defer { engine.table.job_destroy(job) }
    if let mesh {
        let (v, i) = cube(size: mesh.size)
        let added = engine.table.job_add_mesh(job, mesh.name, v, v.count / 3, i, i.count)
        guard added == SK_OK else { return (added, ["error": engine.lastError()], Progress(), 0) }
    }
    let progress = Progress()
    var cancelledAt: Date?
    if let cancelAt {
        let table = engine.table
        progress.onProgress = { fraction in
            if fraction >= cancelAt && cancelledAt == nil {
                cancelledAt = Date()
                DispatchQueue.global().async { table.job_cancel(job) }  // from another thread
            }
        }
    }
    let start = Date()
    let status = withExtendedLifetime(progress) {
        engine.table.job_run(job, progressCallback, logCallback, Unmanaged.passUnretained(progress).toOpaque())
    }
    let elapsed = Date().timeIntervalSince(cancelledAt ?? start)
    guard status == SK_OK else { return (status, ["error": status == SK_ERR_CANCELLED ? "cancelled" : engine.lastError()], progress, elapsed) }
    var result: UnsafePointer<CChar>?
    let fetched = engine.table.job_result_json(job, &result)
    return (fetched, fetched == SK_OK ? parse(result) : ["error": engine.lastError()], progress, elapsed)
}

// MARK: - The run

func smoke() {
    let started = Date()
    var failures = 0
    func check(_ condition: Bool, _ what: String) {
        say((condition ? "  PASS " : "  FAIL ") + what)
        if !condition { failures += 1 }
    }
    say("SKOrcaSmoke on \(UIDevice.current.model) \(UIDevice.current.systemVersion), footprint \(Int(footprintMB())) MB")

    // The framework's header only forward-declares the table; its layout is sk_engine.h's.
    guard let pointer = sk_orca_engine(SK_ABI_VERSION_MAJOR) else { return say("FAIL: no table for ABI 1") }
    let table = UnsafeRawPointer(pointer).assumingMemoryBound(to: sk_engine_vtable.self).pointee
    check(sk_orca_engine(2) == nil, "ABI 2 is refused")
    check(table.abi_major == 1 && table.struct_size == MemoryLayout<sk_engine_vtable>.size, "table is ABI 1 with the expected size")
    let info = parse(table.info_json())
    say("  info: \(info["name"] ?? "?") \(info["version"] ?? "?") \(info["capabilities"] ?? [])")

    // The engine's profiles and data files ship inside its framework.
    guard let resources = Bundle(identifier: "io.github.h3ckman.slicerkit.OrcaEngineCore")?
        .url(forResource: "OrcaResources", withExtension: nil) else { return say("FAIL: no OrcaResources in the framework") }
    let temp = FileManager.default.temporaryDirectory.appending(path: "sk-orca-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    var handle: OpaquePointer?
    let options = json(["resources_dir": resources.path, "temp_dir": temp.path, "max_threads": ProcessInfo.processInfo.activeProcessorCount, "log_level": "warning"])
    guard table.create(options, &handle) == SK_OK, let handle else {
        return say("FAIL create: \(table.last_error().map { String(cString: $0) } ?? "?")")
    }
    let engine = Engine(table: table, handle: handle)
    defer { table.destroy(handle) }

    // Profiles.
    var catalogText: UnsafePointer<CChar>?
    var t = Date()
    let loaded = table.load_profiles(handle, nil, &catalogText)
    let catalog = parse(catalogText)
    let printers = catalog["printers"] as? [[String: Any]] ?? []
    check(loaded == SK_OK && !printers.isEmpty,
          "load_profiles: \(printers.count) printers, \((catalog["processes"] as? [Any])?.count ?? 0) processes, \((catalog["filaments"] as? [Any])?.count ?? 0) filaments in \(Int(Date().timeIntervalSince(t) * 1000)) ms \(loaded == SK_OK ? "" : engine.lastError())")

    let selection: [String: Any] = [
        "printer": "Creality/Creality Ender-3 Pro 0.4 nozzle",
        "process": "Creality/0.20mm Standard @Creality Ender3 Pro 0.4",
        "filaments": ["OrcaFilamentLibrary/Generic PLA @System"],
        "overrides": ["sparse_infill_density": "15%"],
    ]
    var configText: UnsafePointer<CChar>?
    t = Date()
    let resolved = table.resolve_profiles(handle, json(selection), &configText)
    let config = parse(configText) as? [String: String] ?? [:]
    check(resolved == SK_OK && config.count > 100,
          "resolve_profiles: \(config.count) keys in \(Int(Date().timeIntervalSince(t) * 1000)) ms \(resolved == SK_OK ? "" : engine.lastError())")
    say("    layer_height=\(config["layer_height"] ?? "?") sparse_infill_density=\(config["sparse_infill_density"] ?? "?") nozzle_temperature=\(config["nozzle_temperature"] ?? "?") curr_bed_type=\(config["curr_bed_type"] ?? "?") printable_area=\(config["printable_area"] ?? "?")")
    var bad: UnsafePointer<CChar>?
    var badSelection = selection
    badSelection["overrides"] = ["no_such_setting": "1"]
    check(table.resolve_profiles(handle, json(badSelection), &bad) == SK_ERR_INVALID_CONFIG, "an unknown override is SK_ERR_INVALID_CONFIG: \(engine.lastError())")
    guard resolved == SK_OK else { return say("Stopping: no config.") }

    // Slice a cube from an STL file. It's the first slice of the process, when Orca sets up its
    // worker threads, so a limit on the threads matters here and not in the slices after it.
    let limit = UserDefaults.standard.integer(forKey: "firstSliceThreads")
    let threads = limit > 0 ? limit : ProcessInfo.processInfo.activeProcessorCount
    let stl = temp.appending(path: "cube_20mm.stl")
    try? writeSTL(size: 20, to: stl)
    let gcode = URL.documentsDirectory.appending(path: "cube_20mm.gcode")
    try? FileManager.default.removeItem(at: gcode)
    let job: [String: Any] = ["config": config,
                              "objects": [["name": "cube_20mm", "path": stl.path, "copies": 1]],
                              "outputs": ["gcode_path": gcode.path],
                              "options": ["label_objects": true, "max_threads": threads]]
    let before = footprintMB()
    say("    the first slice: \(threads) of \(ProcessInfo.processInfo.activeProcessorCount) threads")
    let (status, result, progress, seconds) = runJob(engine, job)
    let stats = result["statistics"] as? [String: Any] ?? [:]
    check(status == SK_OK, "slice cube_20mm.stl in \(String(format: "%.2f", seconds)) s: \(status == SK_OK ? json(stats) : "\(status.rawValue) \(result["error"] ?? "")")")
    say("    footprint \(Int(before)) → \(Int(footprintMB())) MB; stages \(progress.stages.joined(separator: " → ")); monotonic \(progress.monotonic)")
    check(progress.monotonic && progress.last == 1, "progress rises to 1")
    if status == SK_OK {
        let text = (try? String(contentsOf: gcode, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        check(text.contains("G1 ") && text.contains(";TYPE:Outer wall"), "G-code has moves and feature comments (\(lines.count) lines, \(text.utf8.count / 1024) KB)")
        check(text.contains("EXCLUDE_OBJECT_DEFINE") || text.contains("; printing object"), "objects are labeled")
        check((stats["layers"] as? Int ?? 0) >= 99, "about 100 layers at 0.2 mm")
        say("    header: " + lines.prefix(8).joined(separator: " | "))
        check(lines.contains { $0.hasPrefix("M190 S55") }, "the bed is heated to 55 °C, PLA's temperature for the desktop app's plate")
        say("    temps: " + lines.filter { $0.hasPrefix("M140") || $0.hasPrefix("M190") || $0.hasPrefix("M109") }.prefix(3).joined(separator: " | "))
        // A second run must give the same G-code apart from the timestamp line.
        let gcode2 = URL.documentsDirectory.appending(path: "cube_20mm_again.gcode")
        var again = job
        again["outputs"] = ["gcode_path": gcode2.path]
        let (status2, _, _, _) = runJob(engine, again)
        let strip: (String) -> String = { $0.split(separator: "\n").filter { !$0.contains("generated by") && !$0.hasPrefix("; HEADER_BLOCK") }.joined(separator: "\n") }
        let text2 = (try? String(contentsOf: gcode2, encoding: .utf8)) ?? ""
        check(status2 == SK_OK && strip(text) == strip(text2), "slicing twice gives the same G-code")
    }

    // The same cube from memory, two copies.
    let gcodeMesh = URL.documentsDirectory.appending(path: "cube_mesh_x2.gcode")
    let meshJob: [String: Any] = ["config": config,
                                  "objects": [["name": "mesh cube", "mesh": "cube", "copies": 2]],
                                  "outputs": ["gcode_path": gcodeMesh.path]]
    let (meshStatus, meshResult, _, meshSeconds) = runJob(engine, meshJob, mesh: ("cube", 20))
    check(meshStatus == SK_OK, "slice an in-memory cube ×2 in \(String(format: "%.2f", meshSeconds)) s: \(json(meshResult["statistics"] ?? meshResult))")

    // Cancel partway: a bigger object so there's time to cancel.
    let gcodeCancel = URL.documentsDirectory.appending(path: "cancelled.gcode")
    let cancelJob: [String: Any] = ["config": config,
                                    "objects": [["name": "big cube", "mesh": "big", "copies": 1]],
                                    "outputs": ["gcode_path": gcodeCancel.path]]
    let (cancelStatus, _, cancelProgress, cancelSeconds) = runJob(engine, cancelJob, mesh: ("big", 150), cancelAt: 0.2)
    check(cancelStatus == SK_ERR_CANCELLED, "cancel at 20% returns SK_ERR_CANCELLED \(Int(cancelSeconds * 1000)) ms after job_cancel (stages \(cancelProgress.stages.joined(separator: ",")))")
    check(!FileManager.default.fileExists(atPath: gcodeCancel.path), "a cancelled job leaves no G-code")

    // Errors.
    var missing = job
    missing["objects"] = [["name": "missing", "path": temp.appending(path: "nope.stl").path]]
    let (missingStatus, missingResult, _, _) = runJob(engine, missing)
    check(missingStatus == SK_ERR_UNREADABLE_MODEL, "a missing file is SK_ERR_UNREADABLE_MODEL: \(missingResult["error"] ?? "")")
    let (hugeStatus, hugeResult, _, _) = runJob(engine, ["config": config, "objects": [["name": "huge", "mesh": "huge"]],
                                                         "outputs": ["gcode_path": temp.appending(path: "huge.gcode").path]], mesh: ("huge", 300))
    check(hugeStatus == SK_ERR_OUTSIDE_BUILD_VOLUME, "a 300 mm cube is SK_ERR_OUTSIDE_BUILD_VOLUME: \(hugeResult["error"] ?? "")")
    var empty = job
    empty["objects"] = []
    check(runJob(engine, empty).0 == SK_ERR_EMPTY_PLATE, "an empty plate is SK_ERR_EMPTY_PLATE")

    say("\(failures == 0 ? "ALL PASSED" : "\(failures) FAILED") in \(String(format: "%.1f", Date().timeIntervalSince(started))) s, footprint \(Int(footprintMB())) MB")
}

// MARK: - App

@MainActor final class Model: ObservableObject {
    @Published var text = "Slicing…"
    init() {
        setvbuf(stdout, nil, _IOLBF, 0)  // a line at a time, so a crash doesn't take the last ones
        // job_run blocks, so it gets its own thread (libslic3r wants a deep stack).
        let thread = Thread {
            let watchdog = Watchdog(seconds: 60)
            smoke()
            watchdog.stop()
            if UserDefaults.standard.bool(forKey: "exitWhenDone") { endProcess(status: 0) }
            let text = Log.shared.lines.joined(separator: "\n")
            DispatchQueue.main.async { self.text = text }
        }
        thread.stackSize = 8 << 20
        thread.start()
    }
}

@main struct SKOrcaSmokeApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        WindowGroup {
            ScrollView { Text(model.text).font(.system(size: 10, design: .monospaced)).padding() }
        }
    }
}

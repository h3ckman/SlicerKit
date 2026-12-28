// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKit
import SlicerKitABI
import Testing

/// Engines write a model's name into the G-code, in a comment. A line break in the name would end
/// the comment, and the printer would run what follows.
@Suite("A model's name in the G-code", .serialized)
struct ModelNameTests {
    /// The job of each `job_create` call, newest last. A C function can't hold a list of its own.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var jobs: [String] = []
    /// What `job_result_json` gives, when a test sets it. Never freed.
    nonisolated(unsafe) private static var result: UnsafePointer<CChar>?
    /// What `job_create` says when a test makes it fail for a damaged file. Never freed.
    nonisolated(unsafe) private static var damaged: UnsafePointer<CChar>?

    /// The test engine, with a `job_create` that writes down its job and a result that a test can
    /// choose. Never changed once made.
    nonisolated(unsafe) private static let table: OpaquePointer = {
        let table = UnsafeMutablePointer<sk_engine_vtable>.allocate(capacity: 1)
        table.initialize(to: sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee)
        table.pointee.job_create = { engine, json, job in
            let isDamaged = ModelNameTests.lock.withLock {
                ModelNameTests.jobs.append(json.map { String(cString: $0) } ?? "")
                return ModelNameTests.damaged != nil
            }
            if isDamaged { return SK_ERR_UNREADABLE_MODEL }
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_create(engine, json, job)
        }
        table.pointee.job_result_json = { job, json in
            if let result = ModelNameTests.lock.withLock({ ModelNameTests.result }) {
                json?.pointee = result
                return SK_OK
            }
            return sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.job_result_json(job, json)
        }
        table.pointee.last_error = {
            ModelNameTests.lock.withLock { ModelNameTests.damaged }
                ?? sk_test_engine(UInt32(SK_ABI_VERSION_MAJOR))!.pointee.last_error()
        }
        return OpaquePointer(table)
    }()

    private let engine = NativeEngine(entryPoint: { _ in ModelNameTests.table }, resources: .main)

    init() {
        Self.lock.withLock { (Self.jobs, Self.result, Self.damaged) = ([], nil, nil) }
    }

    private func slice(_ names: [String], _ overrides: [SettingKey: String] = [:],
                       transform: Plate.Transform = .identity) async throws -> GCodeFile {
        let folder = try Fixture().folder
        var configuration = SlicingSession.Configuration()
        configuration.overrides = overrides
        let models = names.map { Plate.Model(mesh: .cube(size: 20), name: $0, transform: transform) }
        return try await SlicingSession.slice(Plate(models: models), with: engine, configuration: configuration,
                                              to: folder.appendingPathComponent("names.gcode"))
    }

    /// The names that the engine got.
    private func namesForTheEngine(_ names: [String]) async throws -> [String] {
        _ = try await slice(names)
        let job = try #require(Self.lock.withLock { Self.jobs.last })
        let document = try #require(try JSONSerialization.jsonObject(with: Data(job.utf8)) as? [String: Any])
        return try #require(document["objects"] as? [[String: Any]]).compactMap { $0["name"] as? String }
    }

    @Test("An engine gets a name on one line, whatever breaks it", arguments: [
        "\n", "\r", "\r\n", "\u{0B}", "\u{0C}", "\u{1B}", "\u{7F}", "\u{85}", "\u{9F}", "\u{2028}", "\u{2029}",
    ])
    func oneLine(lineBreak: String) async throws {
        let name = try #require(try await namesForTheEngine(["part\(lineBreak)M104 S299 ;"]).first)
        #expect(name.split(separator: " ") == ["part", "M104", "S299", ";"])
        #expect(name.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil)
    }

    @Test("Any other name stays as it is", arguments: ["part", "Größe 2 (v1.2)", " 船 – 🚢 ", "👨‍👩‍👧", "a;b"])
    func untouched(name: String) async throws {
        #expect(try await namesForTheEngine([name]) == [name])
    }

    @Test("A name with nothing to read becomes the number of the model")
    func blank() async throws {
        #expect(try await namesForTheEngine(["part", "\n\r\n", "", " \u{2028}"]) == ["part", "Object 2", "Object 3", "Object 4"])
        // Nothing shows: a zero-width space, a byte order mark and a word joiner between spaces.
        #expect(try await namesForTheEngine(["\u{200B}", "\u{FEFF}", " \u{2060} "]) == ["Object 1", "Object 2", "Object 3"])
    }

    @Test("Names that would become the same are told apart, and one that needs no change keeps its own")
    func sameName() async throws {
        #expect(try await namesForTheEngine(["a\nb", "a b", "a\tb"]) == ["a b (2)", "a b", "a b (3)"])
        #expect(try await namesForTheEngine(["", "Object 1", "a\nb", "a b", "a b (2)"])
                == ["Object 1 (2)", "Object 1", "a b (3)", "a b", "a b (2)"])
    }

    @Test("Models that the app calls the same stay the same")
    func sameNameInTheApp() async throws {
        #expect(try await namesForTheEngine(["a", "a"]) == ["a", "a"])
    }

    // MARK: What the app gets back

    private let broken = "part\nM104 S299 ;"

    @Test("A problem names the model as the app does")
    func problem() async throws {
        let error = await #expect(throws: SlicingSession.Error.self) {
            _ = try await slice([broken], ["sktest_fail_layer": "3"])
        }
        guard case .unprintable(let problem) = error else {
            Issue.record("expected unprintable, got \(String(describing: error))")
            return
        }
        #expect(problem.objects == [broken])
    }

    @Test("An object outside the build volume has the app's name", arguments: ["part\nM104 S299 ;", "\n"])
    func outside(name: String) async throws {
        await #expect(throws: SlicingSession.Error.outsideBuildVolume(object: name)) {
            _ = try await slice([name], transform: .init(translation: [500, 0, 0]))
        }
    }

    /// Two models side by side, with the one at `index` beside the bed.
    private func nameOutside(_ names: [String], _ index: Int) async throws -> SlicingSession.Error? {
        let folder = try Fixture().folder
        let models = names.enumerated().map {
            Plate.Model(mesh: .cube(size: 20), name: $1, transform: .init(translation: [$0 == index ? 500 : 0, 0, 0]))
        }
        return await #expect(throws: SlicingSession.Error.self) {
            _ = try await SlicingSession.slice(Plate(models: models), with: engine, configuration: .init(),
                                               to: folder.appendingPathComponent("names.gcode"))
        }
    }

    @Test("Of two names that would become the same, the right one is outside", arguments: [
        ["a\nb", "a b"], ["a\nb", "a\tb"], ["Object 2", "\n"],
    ], [0, 1])
    func outsideOfTwo(names: [String], index: Int) async throws {
        #expect(try await nameOutside(names, index) == .outsideBuildVolume(object: names[index]))
    }

    @Test("A damaged file is found by its path, not by a name", arguments: ["bad\npart.stl", "good.stl.stl", "bad.stl"])
    func damagedFile(name: String) async throws {
        let fixture = try Fixture()
        // The first one's name is in the engine's message too.
        let files = ["good.stl", name].map { fixture.folder.appendingPathComponent($0) }
        for file in files { try Data("solid".utf8).write(to: file) }
        let models = zip(files, ["model", "part"]).map { Plate.Model(url: $0, name: $1) }
        Self.lock.withLock {
            Self.damaged = UnsafePointer(strdup("job_create: can't read model at \(files[1].path): the file is damaged"))
        }
        await #expect(throws: SlicingSession.Error.unreadableModel(files[1])) {
            _ = try await SlicingSession.slice(Plate(models: models), with: engine, configuration: .init(),
                                               to: fixture.folder.appendingPathComponent("names.gcode"))
        }
    }

    @Test("A warning names the models as the app does, and the parts of a file by their number")
    func warning() async throws {
        let document = """
        {"gcode_path": "x", "statistics": {"duration_s": 1, "filament_mm": 1, "filament_g": 1, "layers": 1},
         "warnings": [{"code": "path_conflict", "message": "They collide",
                       "objects": ["part M104 S299 ;", "a b", "part M104 S299 ; 2", "part M104 S299 ; x", "Object 4", "WipeTower"]}]}
        """
        Self.lock.withLock { Self.result = UnsafePointer(strdup(document)) }
        let file = try await slice([broken, "a\nb", "a b", "\n"])
        #expect(file.warnings.first?.objects == [broken, "a b", broken + " 2", "part M104 S299 ; x", "\n", "WipeTower"])
    }
}

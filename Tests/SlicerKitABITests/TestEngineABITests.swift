// SPDX-License-Identifier: MPL-2.0
import Foundation
import SKTestEngine
import SlicerKitABI
@testable import SlicerKit
@testable import SlicerKitConformance
import Testing

/// Drives SKTestEngine through the raw C table, the way the conformance kit will drive
/// any engine, and checks every document on both sides against abi/schemas/.
@Suite("SKTestEngine through the C ABI")
struct TestEngineABITests {
    let table: sk_engine_vtable

    init() throws {
        let pointer = try #require(sk_test_engine(SK_ABI_VERSION_MAJOR))
        table = UnsafeRawPointer(pointer).assumingMemoryBound(to: sk_engine_vtable.self).pointee
    }

    @Test("Negotiates ABI version 1 only")
    func negotiation() {
        #expect(sk_test_engine(0) == nil)
        #expect(sk_test_engine(SK_ABI_VERSION_MAJOR + 1) == nil)
        #expect(table.abi_major == SK_ABI_VERSION_MAJOR)
        #expect(table.abi_minor == SK_ABI_VERSION_MINOR)
        #expect(table.struct_size == MemoryLayout<sk_engine_vtable>.size)
    }

    @Test("Fills every slot of the table")
    func everySlot() {
        #expect(table.info_json != nil && table.create != nil && table.destroy != nil)
        #expect(table.settings_schema_json != nil && table.load_profiles != nil)
        #expect(table.resolve_profiles != nil && table.validate_config != nil)
        #expect(table.job_create != nil && table.job_add_mesh != nil && table.job_estimate != nil)
        #expect(table.job_run != nil && table.job_cancel != nil && table.job_result_json != nil)
        #expect(table.job_destroy != nil && table.last_error != nil)
    }

    @Test("info_json is valid and decodes to a descriptor")
    func info() throws {
        let json = String(cString: try #require(table.info_json?()))
        #expect(try ABISchemas.validator("info").validate(JSONValue(json: json)) == [])
        let descriptor = try ABIJSON.decode(EngineDescriptor.self, from: json)
        #expect(descriptor.id == "sktest")
        #expect(descriptor.license == "MPL-2.0")
        #expect(descriptor.upstream?.repository == "h3ckman/SlicerKit")
        #expect(descriptor.capabilities == [.cancel, .progress, .estimate, .meshInput, .stlInput, .objInput, .threeMFInput, .thumbnails])
    }

    @Test("SlicerKit's create options and job documents match their schemas")
    func documentsSlicerKitSends() throws {
        let options = try ABIJSON.encode(CreateOptionsDocument(
            resourcesDirectory: "/resources", temporaryDirectory: "/tmp/x", maximumThreadCount: 4, logLevel: "info"))
        #expect(try ABISchemas.validator("create-options").validate(JSONValue(json: options)) == [])

        let job = try ABIJSON.encode(JobDocument(
            config: ["layer_height": "0.2"],
            objects: [.init(name: "cube", path: "/models/cube.stl", copies: 2)],
            outputs: .init(gcodePath: "/out/cube.gcode"),
            options: .init(labelObjects: true, thumbnails: [.init(width: 300, height: 300, format: "png")],
                           maximumThreadCount: 4)))
        #expect(try ABISchemas.validator("job").validate(JSONValue(json: job)) == [])
        #expect(try ABISchemas.validator("config").validate(JSONValue(json: #"{"layer_height":"0.2"}"#)) == [])
    }

    @Test("A job runs end to end and its result matches the schema")
    func jobEndToEnd() throws {
        try withEngine { engine, folder in
            let output = folder.appendingPathComponent("cube.gcode")
            let job = try ABIJSON.encode(JobDocument(
                config: ["layer_height": "0.2"],
                objects: [.init(name: "cube", path: try makeModel(in: folder).path, copies: 1)],
                outputs: .init(gcodePath: output.path),
                options: .init(labelObjects: true, thumbnails: [], maximumThreadCount: 1)))
            var handle: OpaquePointer?
            #expect(table.job_create!(engine, job, &handle) == SK_OK)
            let jobHandle = try #require(handle)
            defer { table.job_destroy!(jobHandle) }

            var result: UnsafePointer<CChar>?
            #expect(table.job_result_json!(jobHandle, &result) == SK_ERR_INVALID_ARGUMENT, "no result before job_run")
            #expect(table.job_run!(jobHandle, nil, nil, nil) == SK_OK, "progress and log callbacks may be NULL")
            #expect(table.job_result_json!(jobHandle, &result) == SK_OK)
            let json = String(cString: try #require(result))
            #expect(try ABISchemas.validator("job-result").validate(JSONValue(json: json)) == [])
            let decoded = try ABIJSON.decode(JobResultDocument.self, from: json)
            #expect(decoded.gcodePath == output.path)
            #expect(decoded.statistics.layers == 100)
            #expect(FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test("Failures return the right status and a last_error message")
    func failures() throws {
        var engine: OpaquePointer?
        #expect(table.create!("{not json", &engine) == SK_ERR_INVALID_ARGUMENT)
        #expect(engine == nil)
        #expect(table.last_error!().map { String(cString: $0) }?.contains("invalid JSON") == true)

        try withEngine { engine, folder in
            let model = try makeModel(in: folder).path
            let gcode = folder.appendingPathComponent("out.gcode").path
            let cases: [(String, sk_status)] = [
                (#"{"config":{},"objects":[],"outputs":{"gcode_path":"\#(gcode)"}}"#, SK_ERR_EMPTY_PLATE),
                (#"{"config":{},"objects":[{"name":"a","path":"/no/such.stl"}],"outputs":{"gcode_path":"\#(gcode)"}}"#,
                 SK_ERR_UNREADABLE_MODEL),
                (#"{"config":{},"objects":[{"name":"a","path":"\#(model)","overrides":{"wall_loops":"3"}}],"outputs":{"gcode_path":"\#(gcode)"}}"#,
                 SK_ERR_UNSUPPORTED),
                (#"{"config":{},"objects":[{"name":"a","path":"\#(model)","transform":[1,0,0,0,0,1,0,0,0,0,1,0,500,0,0,1]}],"outputs":{"gcode_path":"\#(gcode)"}}"#,
                 SK_ERR_OUTSIDE_BUILD_VOLUME),
                (#"{"config":{"layer_height":"thick"},"objects":[{"name":"a","path":"\#(model)"}],"outputs":{"gcode_path":"\#(gcode)"}}"#,
                 SK_ERR_INVALID_CONFIG),
                (#"{"config":{},"objects":[{"name":"a","path":"\#(model)"}],"outputs":{}}"#, SK_ERR_INVALID_ARGUMENT),
            ]
            for (json, expected) in cases {
                var job: OpaquePointer?
                let status = table.job_create!(engine, json, &job)
                #expect(status == expected, "\(json)")
                #expect(job == nil)
                #expect(table.last_error!() != nil)
            }

            var out: UnsafePointer<CChar>?
            #expect(table.resolve_profiles!(engine, "{}", &out) == SK_ERR_INVALID_ARGUMENT, "before load_profiles")
            #expect(table.load_profiles!(engine, folder.path, &out) == SK_ERR_IO, "no profiles file in the folder")
            #expect(table.validate_config!(engine, "[]", &out) == SK_ERR_INVALID_ARGUMENT)
        }
    }

    @Test("Every schema is well formed and uses only keywords the validator checks")
    func schemasAreUsable() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("abi/schemas", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".schema.json") }
            .map { String($0.dropLast(".schema.json".count)) }
        #expect(Set(files) == Set(ABISchemas.names))
        for name in files {
            let onDisk = try String(contentsOf: directory.appendingPathComponent("\(name).schema.json"), encoding: .utf8)
            #expect(ABISchemas.text[name] == onDisk.trimmingCharacters(in: .newlines),
                    "\(name): run scripts/embed-abi-schemas.py")
        }
        for name in ABISchemas.names {
            let validator = try ABISchemas.validator(name)
            #expect(validator.root["$schema"] == .string("https://json-schema.org/draft/2020-12/schema"), "\(name)")
            #expect(validator.root["$id"] == .string("urn:slicerkit:abi:1:\(name)"), "\(name)")
            _ = try validator.validate(.object([:]))  // throws on an unknown keyword
        }
    }

    @Test("The validator rejects documents that break the schema")
    func validatorCatchesProblems() throws {
        let info = try ABISchemas.validator("info")
        let problems = try info.validate(JSONValue(json: """
            {"name":"X","version":"1","revision":1.5,"license":"MIT","upstream":{"repo":null,"tag":null,"commit":null},
             "profile_format":"none","capabilities":["teleport"]}
            """))
        #expect(problems.contains { $0.contains("missing required key \"id\"") })
        #expect(problems.contains { $0.contains("$.revision") })
        #expect(problems.contains { $0.contains("$.capabilities[0]") })

        let result = try ABISchemas.validator("job-result")
        #expect(try !result.validate(JSONValue(json: """
            {"gcode_path":"/a","statistics":{"duration_s":1,"filament_mm":1,"filament_g":1,"layers":1},
             "warnings":[],"resolved_settings_sha256":"ABC","preview_data_path":null}
            """)).isEmpty, "the hash must be 64 lowercase hex digits")

        let job = try ABISchemas.validator("job")
        #expect(try !job.validate(JSONValue(json: """
            {"config":{},"objects":[{"name":"a","path":"/a","mesh":"m"}],"outputs":{"gcode_path":"/b"}}
            """)).isEmpty, "an object has a path or a mesh, not both")
    }

    // MARK: Helpers

    private func withEngine(_ body: (OpaquePointer, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlicerKitABITests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let options = try ABIJSON.encode(CreateOptionsDocument(
            resourcesDirectory: folder.path, temporaryDirectory: folder.path, maximumThreadCount: 1, logLevel: "info"))
        var engine: OpaquePointer?
        #expect(table.create!(options, &engine) == SK_OK)
        let handle = try #require(engine)
        defer { table.destroy!(handle) }
        try body(handle, folder)
    }

    private func makeModel(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("cube.stl")
        try Data("solid cube\nendsolid cube\n".utf8).write(to: url)
        return url
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
//! The C ABI end to end, through the table `sk_native_engine` returns, the way SlicerKit drives
//! any engine (abi/sk_engine.h, abi/schemas/).

use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::ptr;
use std::sync::Mutex;

use serde_json::Value;
use sk_native_engine::*;

fn table() -> &'static SkEngineVtable {
    unsafe { &*sk_native_engine(1) }
}

fn s(text: &str) -> CString {
    CString::new(text).unwrap()
}

fn read(ptr: *const c_char) -> Value {
    assert!(!ptr.is_null());
    serde_json::from_str(unsafe { CStr::from_ptr(ptr) }.to_str().unwrap()).unwrap()
}

fn last_error() -> String {
    let p = (table().last_error.unwrap())();
    if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() }
}

struct Engine(*mut sk_native_engine::Engine);

impl Engine {
    fn new() -> Engine {
        let dir = std::env::temp_dir();
        let options = s(&format!(r#"{{"resources_dir":"","temp_dir":"{}","max_threads":2,"log_level":"info"}}"#, dir.display()));
        let mut engine = ptr::null_mut();
        assert_eq!(unsafe { (table().create.unwrap())(options.as_ptr(), &mut engine) }, SK_OK);
        Engine(engine)
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { (table().destroy.unwrap())(self.0) };
    }
}

fn profiles_dir() -> String {
    format!("{}/../../profiles", env!("CARGO_MANIFEST_DIR"))
}

#[test]
fn negotiates_version_one_only() {
    assert!(sk_native_engine(0).is_null());
    assert!(sk_native_engine(2).is_null());
    let t = table();
    assert_eq!((t.abi_major, t.abi_minor), (1, 1));
    assert_eq!(t.struct_size, std::mem::size_of::<SkEngineVtable>());
    // Two u32, a size_t, then 16 function pointers (abi/sk_engine.h).
    assert_eq!(t.struct_size, 8 + std::mem::size_of::<usize>() + 16 * std::mem::size_of::<usize>());
}

#[test]
fn info_matches_the_schema_shape() {
    let info = read((table().info_json.unwrap())());
    assert_eq!(info["id"], "native");
    assert_eq!(info["version"], sk_native::VERSION);
    assert!(info["license"].as_str().unwrap().starts_with("AGPL-3.0-only"));
    for key in ["name", "revision", "upstream", "profile_format", "capabilities"] {
        assert!(!info[key].is_null() || key == "upstream", "{key}");
    }
    assert!(info["capabilities"].as_array().unwrap().iter().any(|c| c == "cancel"));
}

#[test]
fn profiles_settings_and_validation() {
    let e = Engine::new();
    let t = table();
    let mut out = ptr::null();
    assert_eq!(unsafe { (t.settings_schema_json.unwrap())(e.0, &mut out) }, SK_OK);
    assert!(read(out)["groups"].as_array().unwrap().len() == 3);

    let folder = s(&profiles_dir());
    assert_eq!(unsafe { (t.load_profiles.unwrap())(e.0, folder.as_ptr(), &mut out) }, SK_OK);
    let catalog = read(out);
    assert!(catalog["printers"].as_array().unwrap().len() >= 2);

    let selection = s(
        r#"{"printer":"creality-ender3pro-klipper","process":"0.20mm-vase","filaments":["generic-pla"],"overrides":{"nozzle_temperature":"215"}}"#,
    );
    assert_eq!(unsafe { (t.resolve_profiles.unwrap())(e.0, selection.as_ptr(), &mut out) }, SK_OK);
    let config = read(out);
    assert_eq!(config["spiral_vase"], "1");
    assert_eq!(config["nozzle_temperature"], "215");

    let bad = s(r#"{"printer":"nope","process":"0.20mm-vase","filaments":[]}"#);
    assert_eq!(unsafe { (t.resolve_profiles.unwrap())(e.0, bad.as_ptr(), &mut out) }, SK_ERR_INVALID_CONFIG);
    assert!(last_error().contains("nope"));

    let config = s(r#"{"layer_height":"thick","bogus":"1"}"#);
    assert_eq!(unsafe { (t.validate_config.unwrap())(e.0, config.as_ptr(), &mut out) }, SK_OK);
    assert_eq!(read(out)["issues"].as_array().unwrap().len(), 2);

    assert_eq!(unsafe { (t.validate_config.unwrap())(e.0, ptr::null(), &mut out) }, SK_ERR_INVALID_ARGUMENT);
    assert_eq!(unsafe { (t.settings_schema_json.unwrap())(ptr::null_mut(), &mut out) }, SK_ERR_INVALID_ARGUMENT);
}

static SEEN: Mutex<Vec<(f64, String)>> = Mutex::new(Vec::new());
static LOGS: Mutex<Vec<(c_int, String)>> = Mutex::new(Vec::new());

unsafe extern "C" fn on_progress(_: *mut c_void, fraction: f64, stage: *const c_char) {
    SEEN.lock().unwrap().push((fraction, unsafe { CStr::from_ptr(stage) }.to_string_lossy().into_owned()));
}

unsafe extern "C" fn on_log(_: *mut c_void, level: c_int, message: *const c_char) {
    LOGS.lock().unwrap().push((level, unsafe { CStr::from_ptr(message) }.to_string_lossy().into_owned()));
}

fn config_json() -> String {
    let mut config = sk_native::settings::defaults();
    config.insert("bottom_layers".into(), "0".into());
    serde_json::to_string(&config).unwrap()
}

#[test]
fn a_job_from_a_file_runs_end_to_end() {
    let e = Engine::new();
    let t = table();
    let dir = tempfile::tempdir().unwrap();
    let model = dir.path().join("cube.stl");
    std::fs::write(&model, sk_native::stl::write_binary(&sk_native::fixtures::cube(20.0))).unwrap();
    let output = dir.path().join("cube.gcode");
    let job_json = s(&format!(
        r#"{{"config":{},"objects":[{{"name":"cube","path":"{}"}}],"outputs":{{"gcode_path":"{}"}},"options":{{"label_objects":true,"max_threads":2}}}}"#,
        config_json(),
        model.display(),
        output.display()
    ));
    let mut job = ptr::null_mut();
    assert_eq!(unsafe { (t.job_create.unwrap())(e.0, job_json.as_ptr(), &mut job) }, SK_OK, "{}", last_error());
    let mut out = ptr::null();
    assert_eq!(unsafe { (t.job_result_json.unwrap())(job, &mut out) }, SK_ERR_INVALID_ARGUMENT, "no result before job_run");
    assert_eq!(unsafe { (t.job_estimate.unwrap())(job, &mut out) }, SK_OK);
    let estimate = read(out);
    assert_eq!(estimate["triangles"], 12);
    assert!(estimate["peak_bytes_estimate"].as_u64().unwrap() > 0);

    assert_eq!(unsafe { (t.job_run.unwrap())(job, Some(on_progress), Some(on_log), ptr::null_mut()) }, SK_OK, "{}", last_error());
    assert_eq!(unsafe { (t.job_result_json.unwrap())(job, &mut out) }, SK_OK);
    let result = read(out);
    assert_eq!(result["statistics"]["layers"], 100);
    assert!(result["statistics"]["duration_s"].as_f64().unwrap() > 0.0);
    assert_eq!(result["resolved_settings_sha256"].as_str().unwrap().len(), 64);
    assert!(result["preview_data_path"].is_null());
    let gcode = std::fs::read_to_string(&output).unwrap();
    assert!(gcode.contains("EXCLUDE_OBJECT_START NAME=cube"));
    assert!(!dir.path().join("cube.gcode.part").exists());
    let seen = SEEN.lock().unwrap();
    assert!(seen.windows(2).all(|p| p[1].0 >= p[0].0));
    assert_eq!(seen.last().unwrap().0, 1.0);
    assert!(LOGS.lock().unwrap().iter().any(|(level, m)| *level == SK_LOG_INFO && m.contains("100 layers")));
    unsafe { (t.job_destroy.unwrap())(job) };
}

#[test]
fn an_in_memory_mesh_with_a_transform() {
    let e = Engine::new();
    let t = table();
    let dir = tempfile::tempdir().unwrap();
    let output = dir.path().join("mesh.gcode");
    // A 10 mm cube moved to (50, 60) by a column-major transform.
    let job_json = s(&format!(
        r#"{{"config":{},"objects":[{{"name":"m","mesh":"box","transform":[1,0,0,0, 0,1,0,0, 0,0,1,0, 50,60,0,1]}}],"outputs":{{"gcode_path":"{}"}}}}"#,
        config_json(),
        output.display()
    ));
    let mut job = ptr::null_mut();
    assert_eq!(unsafe { (t.job_create.unwrap())(e.0, job_json.as_ptr(), &mut job) }, SK_OK, "{}", last_error());
    let cube = sk_native::fixtures::cube(10.0);
    let vertices: Vec<f32> = cube.vertices.iter().flatten().copied().collect();
    let indices: Vec<u32> = cube.triangles.iter().flatten().copied().collect();
    let name = s("box");
    let add = t.job_add_mesh.unwrap();
    assert_eq!(unsafe { add(job, name.as_ptr(), vertices.as_ptr(), cube.vertices.len(), indices.as_ptr(), 5) }, SK_ERR_INVALID_ARGUMENT);
    let bad = [0u32, 1, 99];
    assert_eq!(unsafe { add(job, name.as_ptr(), vertices.as_ptr(), cube.vertices.len(), bad.as_ptr(), 3) }, SK_ERR_INVALID_ARGUMENT);
    assert_eq!(unsafe { add(job, name.as_ptr(), vertices.as_ptr(), cube.vertices.len(), indices.as_ptr(), indices.len()) }, SK_OK);
    assert_eq!(unsafe { (t.job_run.unwrap())(job, None, None, ptr::null_mut()) }, SK_OK, "{}", last_error());
    let gcode = std::fs::read_to_string(&output).unwrap();
    // The transform is kept (no centring): the object's label is centred on (55, 65).
    assert!(gcode.contains("EXCLUDE_OBJECT_DEFINE NAME=m CENTER=55,65 "), "{}", &gcode[..600]);
    unsafe { (t.job_destroy.unwrap())(job) };
}

#[test]
fn errors_map_to_statuses() {
    let e = Engine::new();
    let t = table();
    let dir = tempfile::tempdir().unwrap();
    let run = |config: &str, object: &str| -> SkStatus {
        let job_json =
            s(&format!(r#"{{"config":{config},"objects":[{object}],"outputs":{{"gcode_path":"{}/x.gcode"}}}}"#, dir.path().display()));
        let mut job = ptr::null_mut();
        let created = unsafe { (t.job_create.unwrap())(e.0, job_json.as_ptr(), &mut job) };
        if created != SK_OK {
            return created;
        }
        let status = unsafe { (t.job_run.unwrap())(job, None, None, ptr::null_mut()) };
        unsafe { (t.job_destroy.unwrap())(job) };
        status
    };
    let missing = format!(r#"{{"name":"x","path":"{}/missing.stl"}}"#, dir.path().display());
    assert_eq!(run(&config_json(), &missing), SK_ERR_UNREADABLE_MODEL);
    let junk = dir.path().join("junk.stl");
    std::fs::write(&junk, b"not a model").unwrap();
    assert_eq!(run(&config_json(), &format!(r#"{{"name":"x","path":"{}"}}"#, junk.display())), SK_ERR_UNREADABLE_MODEL);
    let big = dir.path().join("big.stl");
    std::fs::write(&big, sk_native::stl::write_binary(&sk_native::fixtures::cube(300.0))).unwrap();
    let big_object = format!(r#"{{"name":"x","path":"{}"}}"#, big.display());
    assert_eq!(run(&config_json(), &big_object), SK_ERR_OUTSIDE_BUILD_VOLUME);
    assert_eq!(run(r#"{"layer_height":"thick"}"#, &big_object), SK_ERR_INVALID_CONFIG);
    assert_eq!(run(r#"{"infill_density":"20%"}"#, &missing.replace("missing", "big")), SK_ERR_UNSUPPORTED);
    assert_eq!(run(&config_json(), r#"{"name":"x","path":"/a.stl","copies":2}"#), SK_ERR_UNSUPPORTED);
    assert_eq!(run(&config_json(), r#"{"name":"x","path":"/a.stl","overrides":{"wall_count":"3"}}"#), SK_ERR_UNSUPPORTED);
    assert_eq!(run(&config_json(), r#"{"name":"x","mesh":"nothing"}"#), SK_ERR_INVALID_ARGUMENT);
    let job_json = s("{ not json");
    let mut job = ptr::null_mut();
    assert_eq!(unsafe { (t.job_create.unwrap())(e.0, job_json.as_ptr(), &mut job) }, SK_ERR_INVALID_ARGUMENT);
    assert!(!last_error().is_empty());
}

#[test]
fn cancel_before_run() {
    let e = Engine::new();
    let t = table();
    let dir = tempfile::tempdir().unwrap();
    let model = dir.path().join("vase.stl");
    std::fs::write(&model, sk_native::stl::write_binary(&sk_native::fixtures::vase())).unwrap();
    let output = dir.path().join("vase.gcode");
    let job_json = s(&format!(
        r#"{{"config":{},"objects":[{{"name":"v","path":"{}"}}],"outputs":{{"gcode_path":"{}"}}}}"#,
        config_json(),
        model.display(),
        output.display()
    ));
    let mut job = ptr::null_mut();
    assert_eq!(unsafe { (t.job_create.unwrap())(e.0, job_json.as_ptr(), &mut job) }, SK_OK);
    unsafe { (t.job_cancel.unwrap())(job) };
    assert_eq!(unsafe { (t.job_run.unwrap())(job, None, None, ptr::null_mut()) }, SK_ERR_CANCELLED);
    assert!(!output.exists());
    unsafe { (t.job_destroy.unwrap())(job) };
    unsafe { (t.job_cancel.unwrap())(ptr::null_mut()) };
}

#[test]
fn cancel_from_another_thread_stops_a_run() {
    let e = Engine::new();
    let t = table();
    let dir = tempfile::tempdir().unwrap();
    let model = dir.path().join("tall.stl");
    std::fs::write(&model, sk_native::stl::write_binary(&sk_native::fixtures::cylinder(40.0, 240.0, 512))).unwrap();
    let output = dir.path().join("tall.gcode");
    let job_json = s(&format!(
        r#"{{"config":{},"objects":[{{"name":"t","path":"{}"}}],"outputs":{{"gcode_path":"{}"}},"options":{{"max_threads":1}}}}"#,
        config_json().replace(r#""layer_height":"0.2""#, r#""layer_height":"0.05""#),
        model.display(),
        output.display()
    ));
    let mut job = ptr::null_mut();
    assert_eq!(unsafe { (t.job_create.unwrap())(e.0, job_json.as_ptr(), &mut job) }, SK_OK, "{}", last_error());
    let address = job as usize;
    let canceller = std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(30));
        unsafe { (table().job_cancel.unwrap())(address as *mut sk_native_engine::Job) };
    });
    let started = std::time::Instant::now();
    let status = unsafe { (t.job_run.unwrap())(job, None, None, ptr::null_mut()) };
    canceller.join().unwrap();
    assert_eq!(status, SK_ERR_CANCELLED);
    assert!(started.elapsed().as_millis() < 2000);
    assert!(!output.exists());
    unsafe { (t.job_destroy.unwrap())(job) };
}

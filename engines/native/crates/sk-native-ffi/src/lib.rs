// SPDX-License-Identifier: AGPL-3.0-only
//! SlicerKit's engine ABI (`abi/sk_engine.h`, version 1) for our own engine. The library exports
//! one symbol, `sk_native_engine`; everything else is reached through its table.
//!
//! Every entry point catches panics and turns them into `SK_ERR_INTERNAL`, so nothing unwinds
//! into C. Strings returned through `out_*` parameters live in the engine or job until the next
//! call on that object, as the header says.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap};
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::PathBuf;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

use serde::Deserialize;
use serde_json::json;
use sk_native::engine::{self, Hooks, Job as EngineJob, Object, Summary};
use sk_native::mesh::Mesh;
use sk_native::profiles::{self, Catalog, Selection};
use sk_native::settings::{self, Settings, Severity};

pub type SkStatus = c_int;
pub const SK_OK: SkStatus = 0;
pub const SK_ERR_INVALID_ARGUMENT: SkStatus = 1;
pub const SK_ERR_UNSUPPORTED: SkStatus = 2;
pub const SK_ERR_UNREADABLE_MODEL: SkStatus = 3;
pub const SK_ERR_INVALID_CONFIG: SkStatus = 4;
pub const SK_ERR_EMPTY_PLATE: SkStatus = 5;
pub const SK_ERR_OUTSIDE_BUILD_VOLUME: SkStatus = 6;
pub const SK_ERR_OUT_OF_MEMORY: SkStatus = 7;
pub const SK_ERR_CANCELLED: SkStatus = 8;
pub const SK_ERR_IO: SkStatus = 9;
pub const SK_ERR_INTERNAL: SkStatus = 10;

pub const SK_LOG_DEBUG: c_int = 0;
pub const SK_LOG_INFO: c_int = 1;
pub const SK_LOG_WARNING: c_int = 2;
pub const SK_LOG_ERROR: c_int = 3;

pub const ABI_MAJOR: u32 = 1;
pub const ABI_MINOR: u32 = 1;

pub type ProgressFn = Option<unsafe extern "C" fn(*mut c_void, f64, *const c_char)>;
pub type LogFn = Option<unsafe extern "C" fn(*mut c_void, c_int, *const c_char)>;

/// `struct sk_engine_vtable`, field for field.
#[repr(C)]
pub struct SkEngineVtable {
    pub abi_major: u32,
    pub abi_minor: u32,
    pub struct_size: usize,
    pub info_json: Option<extern "C" fn() -> *const c_char>,
    pub create: Option<unsafe extern "C" fn(*const c_char, *mut *mut Engine) -> SkStatus>,
    pub destroy: Option<unsafe extern "C" fn(*mut Engine)>,
    pub settings_schema_json: Option<unsafe extern "C" fn(*mut Engine, *mut *const c_char) -> SkStatus>,
    pub load_profiles: Option<unsafe extern "C" fn(*mut Engine, *const c_char, *mut *const c_char) -> SkStatus>,
    pub resolve_profiles: Option<unsafe extern "C" fn(*mut Engine, *const c_char, *mut *const c_char) -> SkStatus>,
    pub validate_config: Option<unsafe extern "C" fn(*mut Engine, *const c_char, *mut *const c_char) -> SkStatus>,
    pub job_create: Option<unsafe extern "C" fn(*mut Engine, *const c_char, *mut *mut Job) -> SkStatus>,
    pub job_add_mesh: Option<unsafe extern "C" fn(*mut Job, *const c_char, *const f32, usize, *const u32, usize) -> SkStatus>,
    pub job_estimate: Option<unsafe extern "C" fn(*mut Job, *mut *const c_char) -> SkStatus>,
    pub job_run: Option<unsafe extern "C" fn(*mut Job, ProgressFn, LogFn, *mut c_void) -> SkStatus>,
    pub job_cancel: Option<unsafe extern "C" fn(*mut Job)>,
    pub job_result_json: Option<unsafe extern "C" fn(*mut Job, *mut *const c_char) -> SkStatus>,
    pub job_destroy: Option<unsafe extern "C" fn(*mut Job)>,
    pub last_error: Option<extern "C" fn() -> *const c_char>,
    // 1.1
    pub last_error_json: Option<extern "C" fn() -> *const c_char>,
}

static VTABLE: SkEngineVtable = SkEngineVtable {
    abi_major: ABI_MAJOR,
    abi_minor: ABI_MINOR,
    struct_size: std::mem::size_of::<SkEngineVtable>(),
    info_json: Some(info_json),
    create: Some(create),
    destroy: Some(destroy),
    settings_schema_json: Some(settings_schema_json),
    load_profiles: Some(load_profiles),
    resolve_profiles: Some(resolve_profiles),
    validate_config: Some(validate_config),
    job_create: Some(job_create),
    job_add_mesh: Some(job_add_mesh),
    job_estimate: Some(job_estimate),
    job_run: Some(job_run),
    job_cancel: Some(job_cancel),
    job_result_json: Some(job_result_json),
    job_destroy: Some(job_destroy),
    last_error: Some(last_error),
    last_error_json: Some(last_error_json),
};

/// The engine's one exported symbol: its table for ABI major version 1, or NULL.
#[unsafe(no_mangle)]
pub extern "C" fn sk_native_engine(abi_major: u32) -> *const SkEngineVtable {
    if abi_major == ABI_MAJOR { &VTABLE } else { std::ptr::null() }
}

thread_local! {
    static LAST_ERROR: RefCell<Option<CString>> = const { RefCell::new(None) };
}

fn c_string(text: &str) -> CString {
    CString::new(text.replace('\0', " ")).expect("NULs were replaced")
}

/// A failure: the status to return and the message for `last_error`.
type Failure = (SkStatus, String);

fn fail<T>(status: SkStatus, message: impl Into<String>) -> Result<T, Failure> {
    Err((status, message.into()))
}

/// Runs `body`, records a failure's message, and turns panics into `SK_ERR_INTERNAL`.
fn guard(body: impl FnOnce() -> Result<(), Failure>) -> SkStatus {
    let outcome = catch_unwind(AssertUnwindSafe(body)).unwrap_or_else(|panic| {
        let message = panic
            .downcast_ref::<&str>()
            .map(|s| s.to_string())
            .or_else(|| panic.downcast_ref::<String>().cloned())
            .unwrap_or_else(|| "unknown panic".into());
        Err((SK_ERR_INTERNAL, format!("engine bug: {message}")))
    });
    match outcome {
        Ok(()) => SK_OK,
        Err((status, message)) => {
            LAST_ERROR.with(|e| *e.borrow_mut() = Some(c_string(&message)));
            status
        }
    }
}

/// # Safety
/// `ptr` is NULL or a NUL-terminated string valid for the call.
unsafe fn read_str<'a>(ptr: *const c_char, what: &str) -> Result<&'a str, Failure> {
    if ptr.is_null() {
        return fail(SK_ERR_INVALID_ARGUMENT, format!("{what} is NULL"));
    }
    // SAFETY: the caller passes a valid C string (the ABI's contract).
    unsafe { CStr::from_ptr(ptr) }.to_str().map_err(|_| (SK_ERR_INVALID_ARGUMENT, format!("{what} isn't UTF-8")))
}

fn parse_json<'a, T: Deserialize<'a>>(text: &'a str, what: &str) -> Result<T, Failure> {
    serde_json::from_str(text).map_err(|e| (SK_ERR_INVALID_ARGUMENT, format!("{what}: {e}")))
}

extern "C" fn info_json() -> *const c_char {
    static INFO: std::sync::OnceLock<CString> = std::sync::OnceLock::new();
    INFO.get_or_init(|| {
        c_string(
            &json!({
                "id": sk_native::ENGINE_ID,
                "name": sk_native::ENGINE_NAME,
                "version": sk_native::VERSION,
                "revision": 0,
                "license": "AGPL-3.0-only OR LicenseRef-Forge-Commercial",
                "upstream": {"repo": "h3ckman/SlicerKit", "tag": null, "commit": option_env!("SK_NATIVE_REVISION")},
                "profile_format": "sk-native-json",
                "capabilities": ["cancel", "estimate", "progress", "mesh_input", "input:stl", "object_labels"],
            })
            .to_string(),
        )
    })
    .as_ptr()
}

extern "C" fn last_error() -> *const c_char {
    LAST_ERROR.with(|e| e.borrow().as_ref().map_or(std::ptr::null(), |s| s.as_ptr()))
}

/// ABI 1.1: this engine's messages say all it knows, so there is no detail document.
extern "C" fn last_error_json() -> *const c_char {
    std::ptr::null()
}

/// One loaded engine (`sk_engine`).
pub struct Engine {
    max_threads: usize,
    log_level: c_int,
    catalog: Option<Catalog>,
    returned: CString,
}

impl Engine {
    fn give(&mut self, text: String, out: *mut *const c_char) -> Result<(), Failure> {
        if out.is_null() {
            return fail(SK_ERR_INVALID_ARGUMENT, "out pointer is NULL");
        }
        self.returned = c_string(&text);
        // SAFETY: checked non-null; the caller owns the slot.
        unsafe { *out = self.returned.as_ptr() };
        Ok(())
    }
}

/// `create`'s options. The engine writes only to job outputs, so it needs neither directory yet,
/// but `temp_dir` must be given, as the ABI says.
#[derive(Deserialize)]
struct CreateOptions {
    temp_dir: String,
    #[serde(default)]
    max_threads: Option<usize>,
    #[serde(default)]
    log_level: Option<String>,
}

unsafe extern "C" fn create(options_json: *const c_char, out_engine: *mut *mut Engine) -> SkStatus {
    guard(|| {
        if out_engine.is_null() {
            return fail(SK_ERR_INVALID_ARGUMENT, "out_engine is NULL");
        }
        // SAFETY: ABI contract.
        let text = unsafe { read_str(options_json, "options_json") }?;
        let options: CreateOptions = parse_json(text, "options_json")?;
        if options.temp_dir.is_empty() {
            return fail(SK_ERR_INVALID_ARGUMENT, "temp_dir is empty");
        }
        let log_level = match options.log_level.as_deref() {
            Some("debug") => SK_LOG_DEBUG,
            Some("warning") => SK_LOG_WARNING,
            Some("error") => SK_LOG_ERROR,
            _ => SK_LOG_INFO,
        };
        let engine =
            Box::new(Engine { max_threads: options.max_threads.unwrap_or(0), log_level, catalog: None, returned: CString::default() });
        // SAFETY: checked non-null.
        unsafe { *out_engine = Box::into_raw(engine) };
        Ok(())
    })
}

unsafe extern "C" fn destroy(engine: *mut Engine) {
    if !engine.is_null() {
        // SAFETY: made by `create` with Box::into_raw, destroyed once (ABI contract).
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// # Safety
/// `engine` is NULL or a live engine from `create`.
unsafe fn engine_mut<'a>(engine: *mut Engine) -> Result<&'a mut Engine, Failure> {
    // SAFETY: ABI contract: one thread at a time per engine.
    unsafe { engine.as_mut() }.ok_or((SK_ERR_INVALID_ARGUMENT, "engine is NULL".into()))
}

unsafe extern "C" fn settings_schema_json(engine: *mut Engine, out_json: *mut *const c_char) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let engine = unsafe { engine_mut(engine) }?;
        engine.give(settings::schema_json(), out_json)
    })
}

unsafe extern "C" fn load_profiles(engine: *mut Engine, folder_path: *const c_char, out_catalog_json: *mut *const c_char) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let engine = unsafe { engine_mut(engine) }?;
        let folder = unsafe { read_str(folder_path, "folder_path") }?;
        let catalog = profiles::load_folder(std::path::Path::new(folder)).map_err(|e| (SK_ERR_IO, e))?;
        let text = catalog.to_json();
        engine.catalog = Some(catalog);
        engine.give(text, out_catalog_json)
    })
}

unsafe extern "C" fn resolve_profiles(engine: *mut Engine, selection_json: *const c_char, out_config_json: *mut *const c_char) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let engine = unsafe { engine_mut(engine) }?;
        let text = unsafe { read_str(selection_json, "selection_json") }?;
        let selection: Selection = parse_json(text, "selection_json")?;
        let catalog = engine.catalog.as_ref().ok_or((SK_ERR_INVALID_ARGUMENT, "load_profiles first".to_string()))?;
        let config = profiles::resolve(catalog, &selection).map_err(|e| (SK_ERR_INVALID_CONFIG, e))?;
        engine.give(serde_json::to_string(&config).expect("string map"), out_config_json)
    })
}

unsafe extern "C" fn validate_config(engine: *mut Engine, config_json: *const c_char, out_issues_json: *mut *const c_char) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let engine = unsafe { engine_mut(engine) }?;
        let text = unsafe { read_str(config_json, "config_json") }?;
        let config: BTreeMap<String, String> = parse_json(text, "config_json")?;
        let issues = settings::validate(&config);
        engine.give(json!({ "issues": issues }).to_string(), out_issues_json)
    })
}

#[derive(Deserialize)]
struct JobDocument {
    config: BTreeMap<String, String>,
    objects: Vec<JobObject>,
    outputs: JobOutputs,
    #[serde(default)]
    options: JobOptions,
}

#[derive(Deserialize)]
struct JobObject {
    name: String,
    #[serde(default)]
    path: Option<String>,
    #[serde(default)]
    mesh: Option<String>,
    #[serde(default)]
    transform: Option<Vec<f64>>,
    #[serde(default)]
    overrides: BTreeMap<String, String>,
    #[serde(default)]
    copies: Option<u32>,
}

#[derive(Deserialize)]
struct JobOutputs {
    gcode_path: String,
}

#[derive(Deserialize, Default)]
struct JobOptions {
    #[serde(default)]
    label_objects: Option<bool>,
    #[serde(default)]
    max_threads: Option<usize>,
}

/// One slicing job (`sk_job`). `job_cancel` may run on another thread during `job_run`, so
/// everything a job changes after `job_create` sits behind a lock or an atomic.
pub struct Job {
    settings: Settings,
    config_sha256: String,
    objects: Vec<JobObject>,
    gcode_path: PathBuf,
    max_threads: usize,
    log_level: c_int,
    meshes: Mutex<HashMap<String, Mesh>>,
    loaded: Mutex<Option<Vec<Object>>>,
    cancel: AtomicBool,
    summary: Mutex<Option<Summary>>,
    returned: Mutex<CString>,
}

impl Job {
    fn give(&self, text: String, out: *mut *const c_char) -> Result<(), Failure> {
        if out.is_null() {
            return fail(SK_ERR_INVALID_ARGUMENT, "out pointer is NULL");
        }
        let mut slot = self.returned.lock().unwrap();
        *slot = c_string(&text);
        // SAFETY: checked non-null.
        unsafe { *out = slot.as_ptr() };
        Ok(())
    }

    /// The plate's objects with their meshes, read once.
    fn objects(&self) -> Result<Vec<Object>, Failure> {
        let mut loaded = self.loaded.lock().unwrap();
        if let Some(objects) = loaded.as_ref() {
            return Ok(objects.clone());
        }
        let meshes = self.meshes.lock().unwrap();
        let mut objects = Vec::with_capacity(self.objects.len());
        for object in &self.objects {
            let mut mesh = match (&object.path, &object.mesh) {
                (Some(path), _) => {
                    let bytes = std::fs::read(path).map_err(|e| (SK_ERR_UNREADABLE_MODEL, format!("{path}: {e}")))?;
                    sk_native::stl::read(&bytes).map_err(|e| (SK_ERR_UNREADABLE_MODEL, format!("{path}: {e}")))?
                }
                (None, Some(name)) => {
                    meshes.get(name).cloned().ok_or((SK_ERR_INVALID_ARGUMENT, format!("no mesh named '{name}' (job_add_mesh)")))?
                }
                (None, None) => return fail(SK_ERR_INVALID_ARGUMENT, format!("object '{}' has neither path nor mesh", object.name)),
            };
            if let Some(t) = &object.transform {
                let m: [f64; 16] =
                    t.as_slice().try_into().map_err(|_| (SK_ERR_INVALID_ARGUMENT, "transform needs 16 numbers".to_string()))?;
                mesh = mesh.transformed(&m);
            }
            objects.push(Object { name: object.name.clone(), mesh });
        }
        *loaded = Some(objects.clone());
        Ok(objects)
    }
}

unsafe extern "C" fn job_create(engine: *mut Engine, job_json: *const c_char, out_job: *mut *mut Job) -> SkStatus {
    guard(|| {
        if out_job.is_null() {
            return fail(SK_ERR_INVALID_ARGUMENT, "out_job is NULL");
        }
        // SAFETY: ABI contract.
        let engine = unsafe { engine_mut(engine) }?;
        let text = unsafe { read_str(job_json, "job_json") }?;
        let document: JobDocument = parse_json(text, "job_json")?;
        let mut config = document.config;
        if let Some(label) = document.options.label_objects {
            config.insert("label_objects".into(), if label { "1" } else { "0" }.into());
        }
        let settings = Settings::from_map(&config).map_err(|issues| {
            let messages: Vec<String> = issues.iter().filter(|i| i.severity == Severity::Error).map(|i| i.message.clone()).collect();
            (SK_ERR_INVALID_CONFIG, messages.join("; "))
        })?;
        if document.objects.is_empty() {
            return fail(SK_ERR_EMPTY_PLATE, "the job has no objects");
        }
        for object in &document.objects {
            if !object.overrides.is_empty() {
                return fail(SK_ERR_UNSUPPORTED, format!("per-object settings ('{}') aren't supported yet", object.name));
            }
            if object.copies.unwrap_or(1) > 1 {
                return fail(SK_ERR_UNSUPPORTED, format!("copies ('{}') aren't supported yet", object.name));
            }
        }
        if document.outputs.gcode_path.is_empty() {
            return fail(SK_ERR_INVALID_ARGUMENT, "outputs.gcode_path is empty");
        }
        let max_threads = document.options.max_threads.unwrap_or(engine.max_threads);
        let job = Box::new(Job {
            config_sha256: profiles::config_sha256(&settings.values),
            settings,
            objects: document.objects,
            gcode_path: PathBuf::from(document.outputs.gcode_path),
            max_threads,
            log_level: engine.log_level,
            meshes: Mutex::new(HashMap::new()),
            loaded: Mutex::new(None),
            cancel: AtomicBool::new(false),
            summary: Mutex::new(None),
            returned: Mutex::new(CString::default()),
        });
        // SAFETY: checked non-null.
        unsafe { *out_job = Box::into_raw(job) };
        Ok(())
    })
}

/// # Safety
/// `job` is NULL or a live job from `job_create`.
unsafe fn job_ref<'a>(job: *mut Job) -> Result<&'a Job, Failure> {
    // SAFETY: ABI contract; shared access only, since job_cancel may run concurrently.
    unsafe { job.as_ref() }.ok_or((SK_ERR_INVALID_ARGUMENT, "job is NULL".into()))
}

/// `vertex_count` counts vertices (each three floats); `index_count` counts indices (three per
/// triangle).
unsafe extern "C" fn job_add_mesh(
    job: *mut Job,
    mesh_name: *const c_char,
    vertices: *const f32,
    vertex_count: usize,
    indices: *const u32,
    index_count: usize,
) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let job = unsafe { job_ref(job) }?;
        let name = unsafe { read_str(mesh_name, "mesh_name") }?;
        if vertices.is_null() || indices.is_null() || !index_count.is_multiple_of(3) || vertex_count == 0 {
            return fail(SK_ERR_INVALID_ARGUMENT, "vertices and indices must be non-empty, with three indices per triangle");
        }
        // SAFETY: the caller passes buffers of the given sizes, read only during the call.
        let v = unsafe { std::slice::from_raw_parts(vertices, vertex_count * 3) };
        let i = unsafe { std::slice::from_raw_parts(indices, index_count) };
        if i.iter().any(|&k| k as usize >= vertex_count) {
            return fail(SK_ERR_INVALID_ARGUMENT, "an index is out of range");
        }
        if v.iter().any(|c| !c.is_finite()) {
            return fail(SK_ERR_UNREADABLE_MODEL, "a vertex isn't a finite number");
        }
        let mut mesh = Mesh {
            vertices: v.as_chunks::<3>().0.iter().map(|c| [c[0], c[1], c[2]]).collect(),
            triangles: i.as_chunks::<3>().0.iter().map(|t| [t[0], t[1], t[2]]).collect(),
        };
        mesh.weld();
        job.meshes.lock().unwrap().insert(name.to_string(), mesh);
        *job.loaded.lock().unwrap() = None;
        Ok(())
    })
}

unsafe extern "C" fn job_estimate(job: *mut Job, out_estimate_json: *mut *const c_char) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let job = unsafe { job_ref(job) }?;
        let objects = job.objects()?;
        let triangles: usize = objects.iter().map(|o| o.mesh.triangles.len()).sum();
        let threads =
            if job.max_threads == 0 { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1) } else { job.max_threads };
        let mut notes = Vec::new();
        if let Some(reason) = job.settings.unsupported() {
            notes.push(format!("unsupported: {reason}"));
        }
        let estimate = json!({
            "triangles": triangles,
            "objects": objects.len(),
            "peak_bytes_estimate": engine::peak_bytes_estimate(triangles, threads),
            "notes": notes,
        });
        job.give(estimate.to_string(), out_estimate_json)
    })
}

/// The C callbacks, callable from the slicing thread.
struct Callbacks {
    progress: ProgressFn,
    log: LogFn,
    context: *mut c_void,
    level: c_int,
}

// SAFETY: the engine calls progress only from the thread running job_run (the caller's), and the
// ABI says callbacks must be thread-safe anyway.
unsafe impl Sync for Callbacks {}

impl Callbacks {
    fn progress(&self, fraction: f64, stage: &str) {
        if let Some(f) = self.progress {
            let stage = c_string(stage);
            // SAFETY: the caller's callback with the caller's context.
            unsafe { f(self.context, fraction, stage.as_ptr()) };
        }
    }

    fn log(&self, level: c_int, message: &str) {
        if level < self.level {
            return;
        }
        if let Some(f) = self.log {
            let message = c_string(message);
            // SAFETY: the caller's callback with the caller's context.
            unsafe { f(self.context, level, message.as_ptr()) };
        }
    }
}

fn status_for(error: &engine::Error) -> SkStatus {
    match error {
        engine::Error::Unsupported(_) => SK_ERR_UNSUPPORTED,
        engine::Error::InvalidConfig(_) => SK_ERR_INVALID_CONFIG,
        engine::Error::EmptyPlate => SK_ERR_EMPTY_PLATE,
        engine::Error::OutsideBuildVolume(_) => SK_ERR_OUTSIDE_BUILD_VOLUME,
        engine::Error::Cancelled => SK_ERR_CANCELLED,
        engine::Error::Io(e) if e.kind() == std::io::ErrorKind::OutOfMemory => SK_ERR_OUT_OF_MEMORY,
        engine::Error::Io(_) => SK_ERR_IO,
        engine::Error::Internal(_) => SK_ERR_INTERNAL,
    }
}

unsafe extern "C" fn job_run(job: *mut Job, progress: ProgressFn, log: LogFn, context: *mut c_void) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let job = unsafe { job_ref(job) }?;
        let callbacks = Callbacks { progress, log, context, level: job.log_level };
        if job.cancel.load(Ordering::Relaxed) {
            return fail(SK_ERR_CANCELLED, "cancelled");
        }
        let objects = job.objects()?;
        let center = job.objects.iter().all(|o| o.transform.is_none());
        let engine_job = EngineJob { objects, settings: job.settings.clone(), center };
        // Written beside the output and renamed when complete, so a failed or cancelled run
        // never leaves a partial file at gcode_path.
        let partial = job.gcode_path.with_extension("gcode.part");
        let file = std::fs::File::create(&partial).map_err(|e| (SK_ERR_IO, format!("{}: {e}", partial.display())))?;
        let mut out = std::io::BufWriter::new(file);
        let report = |fraction: f64, stage: &str| callbacks.progress(fraction, stage);
        let hooks = Hooks { progress: Some(&report), cancel: Some(&job.cancel), max_threads: job.max_threads };
        let result = engine::slice(&engine_job, &mut out, &hooks);
        let flushed = std::io::Write::flush(&mut out);
        drop(out);
        let summary = match (result, flushed) {
            (Ok(summary), Ok(())) => summary,
            (Err(e), _) => {
                let _ = std::fs::remove_file(&partial);
                callbacks.log(SK_LOG_ERROR, &e.to_string());
                return fail(status_for(&e), e.to_string());
            }
            (Ok(_), Err(e)) => {
                let _ = std::fs::remove_file(&partial);
                return fail(SK_ERR_IO, e.to_string());
            }
        };
        std::fs::rename(&partial, &job.gcode_path).map_err(|e| (SK_ERR_IO, format!("{}: {e}", job.gcode_path.display())))?;
        for warning in &summary.warnings {
            callbacks.log(SK_LOG_WARNING, &warning.message);
        }
        callbacks.log(SK_LOG_INFO, &format!("{} layers, {:.0} s, {:.1} g", summary.layers, summary.duration_s, summary.filament_g));
        *job.summary.lock().unwrap() = Some(summary);
        Ok(())
    })
}

unsafe extern "C" fn job_cancel(job: *mut Job) {
    // SAFETY: ABI contract; an atomic store through a shared reference.
    if let Some(job) = unsafe { job.as_ref() } {
        job.cancel.store(true, Ordering::Relaxed);
    }
}

unsafe extern "C" fn job_result_json(job: *mut Job, out_json: *mut *const c_char) -> SkStatus {
    guard(|| {
        // SAFETY: ABI contract.
        let job = unsafe { job_ref(job) }?;
        let summary =
            job.summary.lock().unwrap().clone().ok_or((SK_ERR_INVALID_ARGUMENT, "no result: job_run hasn't succeeded".to_string()))?;
        let result = json!({
            "gcode_path": job.gcode_path.display().to_string(),
            "statistics": {
                "duration_s": summary.duration_s,
                "filament_mm": summary.filament_mm,
                "filament_g": summary.filament_g,
                "layers": summary.layers,
            },
            "warnings": summary.warnings.iter().map(|w| json!({"code": w.code, "message": w.message, "objects": w.objects})).collect::<Vec<_>>(),
            "resolved_settings_sha256": job.config_sha256,
            "preview_data_path": null,
        });
        job.give(result.to_string(), out_json)
    })
}

unsafe extern "C" fn job_destroy(job: *mut Job) {
    if !job.is_null() {
        // SAFETY: made by job_create with Box::into_raw, destroyed once (ABI contract).
        drop(unsafe { Box::from_raw(job) });
    }
}

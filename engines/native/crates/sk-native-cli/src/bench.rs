// SPDX-License-Identifier: AGPL-3.0-only
//! `sk-native bench`: one JSON result per run, ours and optionally OrcaSlicer's
//! (docs/bench.md, schema `sk-bench/1`).

use std::path::{Path, PathBuf};
use std::time::Instant;

use serde_json::{Value, json};
use sk_gcode::check::check;
use sk_gcode::measure::measure;
use sk_native::engine::{self, Hooks, Job, Object, StageTimes};
use sk_native::profiles::{config_sha256, sha256_hex};
use sk_native::settings::Settings;

use crate::{Options, load_model, model_name, orca, resolve, settings_from, system};

fn ms(d: std::time::Duration) -> f64 {
    (d.as_secs_f64() * 1e6).round() / 1e3
}

/// The parts of a result that are the same for every engine.
struct Common {
    model: Value,
    profile: Value,
    platform: Value,
    device: Value,
    settings: Settings,
}

fn gcode_section(text: &str, s: &Settings) -> (Value, Value, Value) {
    let m = measure(text, &engine::measure_options(s));
    let report = check(text, &engine::check_limits(s));
    let estimate = json!({"duration_s": m.reported.duration_s, "filament_mm": m.reported.filament_mm, "filament_g": m.reported.filament_g});
    let checks = json!({"passed": report.passed(), "violations": report.violations.iter().take(50).collect::<Vec<_>>()});
    (serde_json::to_value(&m).unwrap(), estimate, checks)
}

fn write_result(dir: &Path, stamp: &str, engine_id: &str, model: &str, hash: &str, value: &Value) -> Result<PathBuf, String> {
    std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let safe: String = model.chars().map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' }).collect();
    let path = dir.join(format!("{stamp}-{engine_id}-{safe}-{}.json", &hash[..8]));
    std::fs::write(&path, serde_json::to_string_pretty(value).unwrap() + "\n").map_err(|e| format!("{}: {e}", path.display()))?;
    Ok(path)
}

pub fn run(o: &Options) -> Result<(), String> {
    let spec = o.positional.first().ok_or("bench needs a model")?;
    let results = o.results.clone().unwrap_or_else(|| PathBuf::from("bench/results"));
    let (iso, stamp) = system::timestamp();
    let load_started = Instant::now();
    let (mesh, bytes) = load_model(spec)?;
    let load = load_started.elapsed();
    let config = resolve(o)?;
    let s = settings_from(&config)?;
    let config_hash = config_sha256(&config);
    let (min, max) = mesh.bounds();
    let mut shown = config.clone();
    shown.remove("start_gcode");
    shown.remove("end_gcode");
    let common = Common {
        model: json!({
            "file": spec, "sha256": sha256_hex(&bytes), "triangles": mesh.triangles.len(),
            "size_mm": [max[0] - min[0], max[1] - min[1], max[2] - min[2]], "volume_mm3": mesh.volume(),
        }),
        profile: json!({
            "files": o.profiles.iter().map(|p| p.display().to_string()).collect::<Vec<_>>(),
            "sets": o.sets.iter().map(|(k, v)| format!("{k}={v}")).collect::<Vec<_>>(),
            "sha256": config_hash, "settings": shown,
        }),
        platform: serde_json::to_value(system::platform()).unwrap(),
        device: serde_json::to_value(system::device()).unwrap(),
        settings: s.clone(),
    };
    let name = model_name(spec);

    // Ours.
    let work = match &o.keep_gcode {
        Some(dir) => dir.clone(),
        None => std::env::temp_dir().join(format!("sk-native-bench-{}", std::process::id())),
    };
    std::fs::create_dir_all(&work).map_err(|e| format!("{}: {e}", work.display()))?;
    let gcode_path = work.join(format!("{name}-native.gcode"));
    let job = Job { objects: vec![Object { name: name.clone(), mesh }], settings: s.clone(), center: true };
    let mut runs_ms = Vec::new();
    let mut best: Option<(f64, StageTimes)> = None;
    let mut failure = None;
    for _ in 0..o.repeat {
        let started = Instant::now();
        let file = std::fs::File::create(&gcode_path).map_err(|e| e.to_string())?;
        let mut out = std::io::BufWriter::new(file);
        match engine::slice(&job, &mut out, &Hooks { max_threads: o.threads, ..Hooks::default() }) {
            Ok(summary) => {
                drop(out);
                let wall = started.elapsed().as_secs_f64() * 1000.0;
                runs_ms.push((wall * 1000.0).round() / 1000.0);
                if best.as_ref().is_none_or(|(b, _)| wall < *b) {
                    best = Some((wall, summary.stages));
                }
            }
            Err(e) => {
                failure = Some(e.to_string());
                break;
            }
        }
    }
    let peak = system::peak_memory_self();
    let binary = std::env::current_exe().ok().and_then(|p| std::fs::metadata(p).ok()).map(|m| m.len());
    let mut ours = json!({
        "schema": "sk-bench/1",
        "timestamp": iso,
        "engine": {"id": sk_native::ENGINE_ID, "name": sk_native::ENGINE_NAME, "version": sk_native::VERSION, "revision": system::revision()},
        "model": common.model, "profile": common.profile, "platform": common.platform, "device": common.device,
        "peak_memory_bytes": peak, "binary_size_bytes": binary,
    });
    match (&best, &failure) {
        (Some((wall, stages)), None) => {
            let text = std::fs::read_to_string(&gcode_path).map_err(|e| e.to_string())?;
            let (gcode, estimate, checks) = gcode_section(&text, &common.settings);
            ours["status"] = json!("ok");
            ours["timing"] = json!({
                "wall_ms": (wall * 1000.0).round() / 1000.0, "runs_ms": runs_ms,
                "stages_ms": {"load": ms(load), "slice": ms(stages.slice), "walls": ms(stages.walls), "fill": ms(stages.fill), "gcode": ms(stages.gcode)},
                "threads": if o.threads == 0 { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1) } else { o.threads },
            });
            ours["gcode"] = gcode;
            ours["estimate"] = estimate;
            ours["checks"] = checks;
        }
        _ => {
            ours["status"] = json!("failed");
            ours["error"] = json!(failure);
        }
    }
    let path = write_result(&results, &stamp, sk_native::ENGINE_ID, &name, &config_hash, &ours)?;
    print_line(&ours, &path);

    // OrcaSlicer, same model and settings.
    if o.compare_orca {
        let mut theirs = json!({
            "schema": "sk-bench/1",
            "timestamp": iso,
            "model": ours["model"], "profile": ours["profile"], "platform": ours["platform"], "device": ours["device"],
        });
        match orca::find(o.orca.as_deref()) {
            None => {
                theirs["engine"] = json!({"id": "orcaslicer", "name": "OrcaSlicer", "version": null, "revision": null});
                theirs["status"] = json!("skipped");
                theirs["error"] = json!("OrcaSlicer isn't installed (or --orca doesn't point at it)");
            }
            Some(exe) => {
                theirs["engine"] = json!({"id": "orcaslicer", "name": "OrcaSlicer", "version": orca::version(&exe), "revision": null});
                theirs["binary_size_bytes"] = json!(std::fs::metadata(&exe).ok().map(|m| m.len()));
                let orca_work = work.join("orca");
                let _ = std::fs::remove_dir_all(&orca_work);
                std::fs::create_dir_all(&orca_work).map_err(|e| e.to_string())?;
                let model_path = orca_work.join(format!("{name}.stl"));
                std::fs::write(&model_path, &bytes).map_err(|e| e.to_string())?;
                match orca::run(&exe, &model_path, &common.settings, &orca_work) {
                    Ok(run) => {
                        let text = std::fs::read_to_string(&run.gcode).map_err(|e| e.to_string())?;
                        let (gcode, estimate, checks) = gcode_section(&text, &common.settings);
                        theirs["status"] = json!("ok");
                        theirs["timing"] =
                            json!({"wall_ms": (run.wall_ms * 1000.0).round() / 1000.0, "runs_ms": [run.wall_ms], "stages_ms": null});
                        theirs["peak_memory_bytes"] = json!(run.peak_memory_bytes);
                        theirs["gcode"] = gcode;
                        theirs["estimate"] = estimate;
                        theirs["checks"] = checks;
                        theirs["orca"] = json!({
                            "executable": exe.display().to_string(),
                            "settings_files": run.settings_files.iter().map(|p| p.file_name().unwrap().to_string_lossy().into_owned()).collect::<Vec<_>>(),
                            "unmapped": run.unmapped,
                        });
                        let _ = run.log;
                    }
                    Err(e) => {
                        theirs["status"] = json!("failed");
                        theirs["error"] = json!(e);
                    }
                }
            }
        }
        let path = write_result(&results, &stamp, "orcaslicer", &name, &config_hash, &theirs)?;
        print_line(&theirs, &path);
    }
    if o.keep_gcode.is_none() {
        let _ = std::fs::remove_dir_all(&work);
    }
    match failure {
        Some(e) => Err(e),
        None => Ok(()),
    }
}

fn print_line(result: &Value, path: &Path) {
    let engine = result["engine"]["name"].as_str().unwrap_or("?");
    let version = result["engine"]["version"].as_str().unwrap_or("?");
    match result["status"].as_str() {
        Some("ok") => println!(
            "{engine} {version}: {:.1} ms, peak {:.1} MB, {} layers, est. {:.0} s, {:.0} mm filament, checks {} → {}",
            result["timing"]["wall_ms"].as_f64().unwrap_or(0.0),
            result["peak_memory_bytes"].as_f64().unwrap_or(0.0) / 1e6,
            result["gcode"]["layers"],
            result["gcode"]["estimated_time_s"].as_f64().unwrap_or(0.0),
            result["gcode"]["filament_mm"].as_f64().unwrap_or(0.0),
            if result["checks"]["passed"].as_bool() == Some(true) { "passed" } else { "FAILED" },
            path.display()
        ),
        status => println!("{engine}: {} ({}) → {}", status.unwrap_or("?"), result["error"].as_str().unwrap_or(""), path.display()),
    }
}

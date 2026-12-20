// SPDX-License-Identifier: AGPL-3.0-only
//! Runs OrcaSlicer's command-line tool on the same model and settings, for comparison
//! (docs/bench.md). Our settings map onto Orca's setting names, which are facts about its
//! profile format; nothing of Orca's code is involved, only its executable.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Instant;

use serde_json::{Value, json};
use sk_native::gcode::builtin_end;
use sk_native::gcode::builtin_start;
use sk_native::plan::SeamPosition;
use sk_native::settings::{Flavor, Settings};

/// Where OrcaSlicer is: an explicit path, the macOS app, or `orca-slicer` on the PATH.
pub fn find(explicit: Option<&Path>) -> Option<PathBuf> {
    if let Some(path) = explicit {
        return path.exists().then(|| path.to_path_buf());
    }
    let app = PathBuf::from("/Applications/OrcaSlicer.app/Contents/MacOS/OrcaSlicer");
    if app.exists() {
        return Some(app);
    }
    std::env::var_os("PATH").and_then(|paths| std::env::split_paths(&paths).map(|dir| dir.join("orca-slicer")).find(|p| p.exists()))
}

/// The app's version from its Info.plist, when it's a macOS app bundle.
pub fn version(executable: &Path) -> Option<String> {
    let plist = executable.parent()?.parent()?.join("Info.plist");
    let text = std::fs::read_to_string(plist).ok()?;
    let after = &text[text.find("<key>CFBundleShortVersionString</key>")?..];
    let start = after.find("<string>")? + "<string>".len();
    let end = after[start..].find("</string>")?;
    Some(after[start..start + end].trim().to_string())
}

fn one(value: impl ToString) -> Value {
    json!([value.to_string()])
}

/// Orca machine, process and filament settings for ours, and the keys that have no equivalent.
pub fn settings_json(s: &Settings) -> (Value, Value, Value, Vec<&'static str>) {
    let (w, d) = (s.bed_width, s.bed_depth);
    let start = if s.start_gcode.trim().is_empty() { builtin_start(s) } else { s.start_gcode.clone() };
    let end = if s.end_gcode.trim().is_empty() { builtin_end(s, s.max_print_height - 10.0) } else { s.end_gcode.clone() };
    let machine = json!({
        "type": "machine", "name": "SlicerKit Native comparison printer", "from": "User", "inherits": "",
        "printer_settings_id": "SlicerKit Native comparison printer",
        "gcode_flavor": match s.gcode_flavor { Flavor::Klipper => "klipper", Flavor::Marlin => "marlin2" },
        "printable_area": ["0x0".to_string(), format!("{w}x0"), format!("{w}x{d}"), format!("0x{d}")],
        "printable_height": s.max_print_height.to_string(),
        "nozzle_diameter": one(s.nozzle_diameter),
        "machine_max_speed_x": [s.max_speed_xy.to_string(), s.max_speed_xy.to_string()],
        "machine_max_speed_y": [s.max_speed_xy.to_string(), s.max_speed_xy.to_string()],
        "machine_max_speed_z": [s.max_speed_z.to_string(), s.max_speed_z.to_string()],
        "machine_max_acceleration_x": [s.max_acceleration.to_string(), s.max_acceleration.to_string()],
        "machine_max_acceleration_y": [s.max_acceleration.to_string(), s.max_acceleration.to_string()],
        "machine_max_acceleration_extruding": [s.max_acceleration.to_string(), s.max_acceleration.to_string()],
        "machine_max_acceleration_travel": [s.max_acceleration.to_string(), s.max_acceleration.to_string()],
        "retraction_length": one(s.retraction_length),
        "retraction_speed": one(s.retraction_speed),
        "deretraction_speed": one(s.retraction_speed),
        "retraction_minimum_travel": one(s.retract_min_travel),
        "z_hop": one(s.z_hop),
        "machine_start_gcode": start,
        "machine_end_gcode": end,
        // Orca requires resetting E each layer with relative extrusion; it changes no motion.
        "use_relative_e_distances": "1",
        "layer_change_gcode": "G92 E0",
    });
    let process = json!({
        "type": "process", "name": "SlicerKit Native comparison process", "from": "User", "inherits": "",
        "print_settings_id": "SlicerKit Native comparison process",
        "layer_height": s.layer_height.to_string(),
        "initial_layer_print_height": s.first_layer_height.to_string(),
        "line_width": s.line_width.to_string(),
        "outer_wall_line_width": s.line_width.to_string(),
        "inner_wall_line_width": s.line_width.to_string(),
        "initial_layer_line_width": s.line_width.to_string(),
        "internal_solid_infill_line_width": s.line_width.to_string(),
        "top_surface_line_width": s.line_width.to_string(),
        "wall_loops": s.wall_count.to_string(),
        "bottom_shell_layers": s.bottom_layers.to_string(),
        "top_shell_layers": s.top_layers.to_string(),
        "sparse_infill_density": format!("{}%", s.infill_density),
        "spiral_mode": if s.spiral_vase { "1" } else { "0" },
        "seam_position": match s.seam_position { SeamPosition::Aligned => "aligned", SeamPosition::Rear => "back" },
        "initial_layer_speed": s.first_layer_speed.to_string(),
        "outer_wall_speed": s.outer_wall_speed.to_string(),
        "inner_wall_speed": s.inner_wall_speed.to_string(),
        "internal_solid_infill_speed": s.solid_infill_speed.to_string(),
        "travel_speed": s.travel_speed.to_string(),
        "exclude_object": if s.label_objects { "1" } else { "0" },
        "skirt_loops": "0",
        "brim_type": "no_brim",
        "enable_support": "0",
        // Ours has one acceleration and no minimum layer time yet: make Orca's the same.
        "default_acceleration": s.max_acceleration.to_string(),
        "outer_wall_acceleration": s.max_acceleration.to_string(),
        "inner_wall_acceleration": s.max_acceleration.to_string(),
        "initial_layer_acceleration": s.max_acceleration.to_string(),
        "travel_acceleration": s.max_acceleration.to_string(),
        "top_surface_acceleration": s.max_acceleration.to_string(),
        "bridge_acceleration": s.max_acceleration.to_string(),
        "sparse_infill_acceleration": s.max_acceleration.to_string(),
        "internal_solid_infill_acceleration": s.max_acceleration.to_string(),
    });
    let temps = |v: f64| one(v);
    let filament = json!({
        "type": "filament", "name": "SlicerKit Native comparison filament", "from": "User", "inherits": "",
        "filament_settings_id": ["SlicerKit Native comparison filament"],
        "filament_diameter": one(s.filament_diameter),
        "filament_density": one(s.filament_density),
        "filament_flow_ratio": one(s.filament_flow),
        "nozzle_temperature": temps(s.nozzle_temperature),
        "nozzle_temperature_initial_layer": temps(s.nozzle_temperature),
        "hot_plate_temp": temps(s.bed_temperature),
        "hot_plate_temp_initial_layer": temps(s.bed_temperature),
        "textured_plate_temp": temps(s.bed_temperature),
        "textured_plate_temp_initial_layer": temps(s.bed_temperature),
        "cool_plate_temp": temps(s.bed_temperature),
        "cool_plate_temp_initial_layer": temps(s.bed_temperature),
        "eng_plate_temp": temps(s.bed_temperature),
        "eng_plate_temp_initial_layer": temps(s.bed_temperature),
        "fan_max_speed": one(s.fan_speed),
        "fan_min_speed": one(s.fan_speed),
        "close_fan_the_first_x_layers": one(s.fan_off_first_layers),
        "slow_down_for_layer_cooling": one(0),
    });
    let unmapped = vec!["square_corner_velocity", "max_nozzle_temperature", "max_bed_temperature"];
    (machine, process, filament, unmapped)
}

/// One Orca run.
pub struct Run {
    pub gcode: PathBuf,
    pub wall_ms: f64,
    pub peak_memory_bytes: Option<u64>,
    pub settings_files: Vec<PathBuf>,
    pub unmapped: Vec<&'static str>,
    pub log: String,
}

/// Slices `model` with Orca into `work`, with a private data folder inside it.
pub fn run(executable: &Path, model: &Path, s: &Settings, work: &Path) -> Result<Run, String> {
    let out = work.join("out");
    let data = work.join("data");
    std::fs::create_dir_all(&out).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&data).map_err(|e| e.to_string())?;
    let (machine, process, filament, unmapped) = settings_json(s);
    let paths = [work.join("machine.json"), work.join("process.json"), work.join("filament.json")];
    for (path, value) in paths.iter().zip([machine, process, filament]) {
        std::fs::write(path, serde_json::to_string_pretty(&value).unwrap()).map_err(|e| e.to_string())?;
    }
    let started = Instant::now();
    // Orca writes logs into its working directory: keep them in `work`.
    let output = Command::new(executable)
        .current_dir(work)
        .arg("--datadir")
        .arg(&data)
        .args(["--slice", "0", "--arrange", "1", "--ensure-on-bed"])
        .arg("--load-settings")
        .arg(format!("{};{}", paths[0].display(), paths[1].display()))
        .arg("--load-filaments")
        .arg(&paths[2])
        .arg("--outputdir")
        .arg(&out)
        .arg(model)
        .output()
        .map_err(|e| format!("couldn't start {}: {e}", executable.display()))?;
    let wall_ms = started.elapsed().as_secs_f64() * 1000.0;
    let log = format!("{}{}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr));
    let gcode = std::fs::read_dir(&out)
        .map_err(|e| e.to_string())?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .find(|p| p.extension().is_some_and(|x| x == "gcode"));
    match gcode {
        Some(gcode) if output.status.success() => Ok(Run {
            gcode,
            wall_ms,
            peak_memory_bytes: crate::system::peak_memory_children(),
            settings_files: paths.to_vec(),
            unmapped,
            log,
        }),
        _ => {
            let tail: Vec<&str> = log.lines().rev().take(15).collect();
            Err(format!("OrcaSlicer exited with {}: {}", output.status, tail.into_iter().rev().collect::<Vec<_>>().join("\n")))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_every_setting_it_names() {
        let s = Settings::from_map(&sk_native::settings::defaults()).unwrap();
        let (machine, process, filament, unmapped) = settings_json(&s);
        assert_eq!(machine["gcode_flavor"], "klipper");
        assert_eq!(machine["printable_area"][2], "235x235");
        assert_eq!(process["wall_loops"], "2");
        assert_eq!(process["spiral_mode"], "0");
        assert_eq!(filament["nozzle_temperature"][0], "210");
        assert!(machine["machine_start_gcode"].as_str().unwrap().contains("M109 S210"));
        assert!(!unmapped.is_empty());
    }

    #[test]
    fn reads_an_app_version() {
        let dir = tempfile::tempdir().unwrap();
        let macos = dir.path().join("Contents/MacOS");
        std::fs::create_dir_all(&macos).unwrap();
        std::fs::write(
            dir.path().join("Contents/Info.plist"),
            "<dict><key>CFBundleShortVersionString</key>\n<string>2.5.3</string></dict>",
        )
        .unwrap();
        assert_eq!(version(&macos.join("OrcaSlicer")).as_deref(), Some("2.5.3"));
        assert!(find(Some(&dir.path().join("missing"))).is_none());
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
//! The command-line tool end to end, including `bench` and its OrcaSlicer comparison (with a
//! stand-in script, so the test needs no Orca install).

use std::path::{Path, PathBuf};
use std::process::{Command, Output};

fn bin() -> Command {
    Command::new(env!("CARGO_BIN_EXE_sk-native"))
}

fn profiles() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../profiles")
}

fn profile_args(process: &str) -> Vec<String> {
    let p = profiles();
    ["creality-ender3pro-klipper.json", process, "filament-generic-pla.json"]
        .iter()
        .flat_map(|f| ["--profile".to_string(), p.join(f).display().to_string()])
        .collect()
}

fn run(cmd: &mut Command) -> Output {
    cmd.output().expect("the binary runs")
}

fn text(o: &Output) -> String {
    format!("{}{}", String::from_utf8_lossy(&o.stdout), String::from_utf8_lossy(&o.stderr))
}

#[test]
fn slices_checks_and_measures() {
    let dir = tempfile::tempdir().unwrap();
    let out = dir.path().join("cube.gcode");
    let o = run(bin()
        .args(["slice", "fixture:cube"])
        .args(profile_args("process-0.20mm-shell.json"))
        .arg("-o")
        .arg(&out)
        .args(["--check", "-j", "2"]));
    assert!(o.status.success(), "{}", text(&o));
    assert!(text(&o).contains("100 layers") && text(&o).contains("checks: passed"));

    let o = run(bin().arg("check").arg(&out).args(profile_args("process-0.20mm-shell.json")));
    assert!(o.status.success(), "{}", text(&o));
    let o = run(bin().arg("measure").arg(&out).args(profile_args("process-0.20mm-shell.json")));
    let m: serde_json::Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(m["layers"], 100);

    // A file from disk, two objects, kept where they are.
    let stl = dir.path().join("cyl.stl");
    assert!(run(bin().args(["fixture", "cylinder", "-o"]).arg(&stl)).status.success());
    let two = dir.path().join("two.gcode");
    let o = run(bin().arg("slice").arg(&stl).arg("fixture:tube").args(profile_args("process-0.20mm-shell.json")).arg("-o").arg(&two));
    assert!(o.status.success(), "{}", text(&o));
    let o = run(bin().arg("slice").arg(&stl).args(profile_args("process-0.20mm-shell.json")).args(["--no-center", "-o"]).arg(&two));
    assert!(o.status.success(), "{}", text(&o));

    // A broken file fails the checks.
    std::fs::write(&out, "G1 X1 E5\n").unwrap();
    let o = run(bin().arg("check").arg(&out).args(profile_args("process-0.20mm-shell.json")));
    assert!(!o.status.success());
    assert!(text(&o).contains("violations"));
}

#[test]
fn failures_explain_themselves() {
    let dir = tempfile::tempdir().unwrap();
    let out = dir.path().join("x.gcode");
    let cases: Vec<(Vec<String>, &str)> = vec![
        (vec!["slice".into()], "at least one model"),
        (vec!["slice".into(), "fixture:cube".into()], "-o"),
        (vec!["slice".into(), "fixture:nope".into(), "-o".into(), out.display().to_string()], "no fixture"),
        (vec!["slice".into(), "/no/such.stl".into(), "-o".into(), out.display().to_string()], "/no/such.stl"),
        (
            vec![
                "slice".into(),
                "fixture:cube".into(),
                "--set".into(),
                "infill_density=20%".into(),
                "-o".into(),
                out.display().to_string(),
            ],
            "not supported",
        ),
        (
            vec![
                "slice".into(),
                "fixture:cube".into(),
                "--set".into(),
                "layer_height=thick".into(),
                "-o".into(),
                out.display().to_string(),
            ],
            "layer_height",
        ),
        (
            vec!["slice".into(), "fixture:cube".into(), "--set".into(), "bogus=1".into(), "-o".into(), out.display().to_string()],
            "unknown setting",
        ),
        (
            vec![
                "slice".into(),
                "fixture:cube".into(),
                "--profile".into(),
                "/no/profile.json".into(),
                "-o".into(),
                out.display().to_string(),
            ],
            "profile.json",
        ),
        (vec!["check".into()], "which G-code"),
        (vec!["check".into(), "/no/file.gcode".into()], "file.gcode"),
        (vec!["fixture".into()], "which fixture"),
        (vec!["fixture".into(), "cube".into()], "-o"),
        (vec!["bench".into()], "needs a model"),
        (vec!["frobnicate".into()], "unknown command"),
        (vec!["slice".into(), "--threads".into(), "many".into()], "--threads"),
        (vec!["bench".into(), "--repeat".into(), "x".into()], "--repeat"),
    ];
    for (args, expected) in cases {
        let o = run(bin().args(&args));
        assert!(!o.status.success(), "{args:?} should fail");
        assert!(text(&o).contains(expected), "{args:?}: {}", text(&o));
    }
    assert!(!out.exists(), "a failed slice leaves no file");
}

#[test]
fn informational_commands() {
    let o = run(bin().arg("--version"));
    assert!(String::from_utf8_lossy(&o.stdout).starts_with("sk-native "));
    for args in [vec![], vec!["--help"]] {
        let o = run(bin().args(&args));
        assert!(String::from_utf8_lossy(&o.stdout).contains("USAGE"));
    }
    let o = run(bin().arg("settings"));
    let schema: serde_json::Value = serde_json::from_slice(&o.stdout).unwrap();
    assert!(schema["groups"].is_array());
}

/// A stand-in for OrcaSlicer's CLI: writes a small valid G-code file into --outputdir.
fn fake_orca(dir: &Path, gcode: &str, exit: i32) -> PathBuf {
    let path = dir.join("fake-orca.sh");
    let body = format!(
        "#!/bin/sh\nwhile [ $# -gt 0 ]; do if [ \"$1\" = \"--outputdir\" ]; then out=\"$2\"; fi; shift; done\ncat > \"$out/plate_1.gcode\" <<'EOF'\n{gcode}EOF\necho sliced\nexit {exit}\n"
    );
    std::fs::write(&path, body).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
    }
    path
}

const ORCA_GCODE: &str = "; generated by OrcaSlicer 2.5.3 on 2026-12-10 at 10:00:00 UTC\nM140 S60\nM104 S210\nG28\nM83\nM190 S60\nM109 S210\n;LAYER_CHANGE\n;Z:0.2\nG1 Z0.2 F600\nG1 X100 Y100 F6000\n;TYPE:Outer wall\nG1 X120 Y100 E0.8 F1800\nM104 S0\nM140 S0\n; estimated printing time (normal mode) = 10s\n";

fn results(dir: &Path) -> Vec<serde_json::Value> {
    let mut files: Vec<PathBuf> = std::fs::read_dir(dir).unwrap().map(|e| e.unwrap().path()).collect();
    files.sort();
    files.iter().map(|f| serde_json::from_str(&std::fs::read_to_string(f).unwrap()).unwrap()).collect()
}

#[test]
fn bench_writes_one_result_per_engine() {
    let dir = tempfile::tempdir().unwrap();
    let results_dir = dir.path().join("results");
    let orca = fake_orca(dir.path(), ORCA_GCODE, 0);
    let keep = dir.path().join("gcode");
    let o = run(bin()
        .args(["bench", "fixture:vase"])
        .args(profile_args("process-0.20mm-vase.json"))
        .args(["--repeat", "2", "--results"])
        .arg(&results_dir)
        .arg("--orca")
        .arg(&orca)
        .arg("--keep-gcode")
        .arg(&keep));
    assert!(o.status.success(), "{}", text(&o));
    let all = results(&results_dir);
    assert_eq!(all.len(), 2);
    let ours = all.iter().find(|r| r["engine"]["id"] == "native").unwrap();
    let theirs = all.iter().find(|r| r["engine"]["id"] == "orcaslicer").unwrap();
    assert_eq!(ours["schema"], "sk-bench/1");
    assert_eq!(ours["status"], "ok");
    assert_eq!(ours["timing"]["runs_ms"].as_array().unwrap().len(), 2);
    for stage in ["load", "slice", "walls", "fill", "gcode"] {
        assert!(ours["timing"]["stages_ms"][stage].is_number(), "{stage}");
    }
    assert!(ours["peak_memory_bytes"].as_u64().unwrap() > 0);
    assert!(ours["binary_size_bytes"].as_u64().unwrap() > 0);
    assert_eq!(ours["gcode"]["layers"], 400);
    assert_eq!(ours["checks"]["passed"], true);
    assert_eq!(ours["model"]["sha256"].as_str().unwrap().len(), 64);
    assert!(ours["platform"]["os"].is_string() && ours["device"]["cores"].as_u64().unwrap() >= 1);
    assert_eq!(theirs["status"], "ok", "{theirs}");
    assert_eq!(theirs["gcode"]["generator"], "OrcaSlicer 2.5.3");
    assert_eq!(theirs["estimate"]["duration_s"], 10.0);
    assert_eq!(theirs["profile"]["sha256"], ours["profile"]["sha256"]);
    assert!(theirs["orca"]["unmapped"].is_array());
    assert!(keep.join("vase-native.gcode").exists(), "--keep-gcode keeps our G-code");
}

#[test]
fn bench_records_a_failing_or_missing_orca() {
    let dir = tempfile::tempdir().unwrap();
    let results_dir = dir.path().join("results");
    let orca = fake_orca(dir.path(), "", 3);
    let o = run(bin()
        .args(["bench", "fixture:cube"])
        .args(profile_args("process-0.20mm-shell.json"))
        .args(["--repeat", "1", "--results"])
        .arg(&results_dir)
        .arg("--orca")
        .arg(&orca));
    assert!(o.status.success(), "{}", text(&o));
    let theirs = results(&results_dir).into_iter().find(|r| r["engine"]["id"] == "orcaslicer").unwrap();
    assert_eq!(theirs["status"], "failed");
    assert!(theirs["error"].as_str().unwrap().contains("exited"));

    let missing = dir.path().join("results-missing");
    let o = run(bin()
        .args(["bench", "fixture:cube"])
        .args(profile_args("process-0.20mm-shell.json"))
        .args(["--repeat", "1", "--results"])
        .arg(&missing)
        .args(["--orca", "/no/orca"]));
    assert!(o.status.success(), "{}", text(&o));
    let theirs = results(&missing).into_iter().find(|r| r["engine"]["id"] == "orcaslicer").unwrap();
    assert_eq!(theirs["status"], "skipped");

    // Our own failure is recorded too, and the command fails.
    let failed = dir.path().join("results-failed");
    let o = run(bin().args(["bench", "fixture:cube", "--set", "infill_density=20%", "--results"]).arg(&failed));
    assert!(!o.status.success());
    let ours = results(&failed).into_iter().next().unwrap();
    assert_eq!(ours["status"], "failed");
}

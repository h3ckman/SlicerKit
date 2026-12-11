// SPDX-License-Identifier: AGPL-3.0-only
//! `sk-native`: slice models, benchmark, and check G-code from the command line.

mod bench;
mod orca;
mod system;

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use sk_native::engine::{self, Hooks, Job, Object};
use sk_native::mesh::Mesh;
use sk_native::profiles::{self, Profile};
use sk_native::settings::{self, Settings};
use sk_native::{fixtures, stl};

const USAGE: &str = "\
sk-native: our own slicing engine

USAGE:
  sk-native slice <model.stl>... --profile <file.json>... [--set key=value]... -o <out.gcode>
                  [--threads N] [--no-center] [--check]
  sk-native bench <model.stl> --profile <file.json>... [--set key=value]... [--results <dir>]
                  [--repeat N] [--threads N] [--compare-orca] [--orca <path>] [--keep-gcode <dir>]
  sk-native check <file.gcode> --profile <file.json>... [--set key=value]...
  sk-native measure <file.gcode> --profile <file.json>... [--set key=value]...
  sk-native fixture <cube|vase|cylinder|tube> -o <file.stl>
  sk-native settings
  sk-native --version

A model may be a file or a built-in fixture (fixture:cube_20mm, fixture:cylinder_20x30mm,
fixture:vase, fixture:cylinder, fixture:tube). Profiles apply in order over the defaults; --set applies last.
";

/// Parsed command-line options shared by the commands.
#[derive(Debug, Default)]
pub struct Options {
    pub positional: Vec<String>,
    pub profiles: Vec<PathBuf>,
    pub sets: Vec<(String, String)>,
    pub output: Option<PathBuf>,
    pub threads: usize,
    pub center: bool,
    pub check: bool,
    pub results: Option<PathBuf>,
    pub repeat: usize,
    pub compare_orca: bool,
    pub orca: Option<PathBuf>,
    pub keep_gcode: Option<PathBuf>,
}

fn parse_args(args: &[String]) -> Result<Options, String> {
    let mut o = Options { center: true, repeat: 3, ..Options::default() };
    let mut i = 0;
    let value = |i: &mut usize, flag: &str| -> Result<String, String> {
        *i += 1;
        args.get(*i).cloned().ok_or_else(|| format!("{flag} needs a value"))
    };
    while i < args.len() {
        let arg = &args[i];
        match arg.as_str() {
            "--profile" | "-p" => o.profiles.push(value(&mut i, arg)?.into()),
            "--set" | "-s" => {
                let pair = value(&mut i, arg)?;
                let (k, v) = pair.split_once('=').ok_or_else(|| format!("--set takes key=value, not '{pair}'"))?;
                o.sets.push((k.trim().to_string(), v.to_string()));
            }
            "-o" | "--output" => o.output = Some(value(&mut i, arg)?.into()),
            "--threads" | "-j" => o.threads = value(&mut i, arg)?.parse().map_err(|_| "--threads takes a number".to_string())?,
            "--no-center" => o.center = false,
            "--check" => o.check = true,
            "--results" => o.results = Some(value(&mut i, arg)?.into()),
            "--repeat" => o.repeat = value(&mut i, arg)?.parse::<usize>().map_err(|_| "--repeat takes a number".to_string())?.max(1),
            "--compare-orca" => o.compare_orca = true,
            "--orca" => {
                o.orca = Some(value(&mut i, arg)?.into());
                o.compare_orca = true;
            }
            "--keep-gcode" => o.keep_gcode = Some(value(&mut i, arg)?.into()),
            flag if flag.starts_with('-') && flag.len() > 1 => return Err(format!("unknown option {flag}")),
            _ => o.positional.push(arg.clone()),
        }
        i += 1;
    }
    Ok(o)
}

/// The flat configuration from profiles and `--set`, with the files that made it.
pub fn resolve(options: &Options) -> Result<BTreeMap<String, String>, String> {
    let mut config = settings::defaults();
    for path in &options.profiles {
        let profile = Profile::read(path)?;
        profiles::apply(&mut config, &profile.settings, &path.display().to_string())?;
    }
    let sets: BTreeMap<String, String> = options.sets.iter().cloned().collect();
    profiles::apply(&mut config, &sets, "--set")?;
    Ok(config)
}

pub fn settings_from(config: &BTreeMap<String, String>) -> Result<Settings, String> {
    Settings::from_map(config).map_err(|issues| {
        issues.iter().map(|i| format!("{}: {}", i.key.as_deref().unwrap_or("config"), i.message)).collect::<Vec<_>>().join("\n")
    })
}

/// Reads a model file or builds a fixture; returns the mesh and its STL bytes.
pub fn load_model(spec: &str) -> Result<(Mesh, Vec<u8>), String> {
    if let Some(name) = spec.strip_prefix("fixture:") {
        let mesh = fixture(name)?;
        let bytes = stl::write_binary(&mesh);
        return Ok((stl::read(&bytes).map_err(|e| e.to_string())?, bytes));
    }
    let bytes = std::fs::read(spec).map_err(|e| format!("{spec}: {e}"))?;
    let mesh = stl::read(&bytes).map_err(|e| format!("{spec}: {e}"))?;
    Ok((mesh, bytes))
}

fn fixture(name: &str) -> Result<Mesh, String> {
    Ok(match name {
        // The conformance kit's fixture ids (SlicerKitConformance), so results line up with it.
        "cube" | "cube_20mm" => fixtures::cube(20.0),
        "cylinder_20x30mm" => fixtures::cylinder(10.0, 30.0, 96),
        "vase" => fixtures::vase(),
        "cylinder" => fixtures::cylinder(15.0, 40.0, 128),
        "tube" => fixtures::tube(15.0, 10.0, 30.0, 128),
        other => return Err(format!("no fixture '{other}' (cube_20mm, cylinder_20x30mm, vase, cylinder, tube)")),
    })
}

pub fn model_name(spec: &str) -> String {
    spec.strip_prefix("fixture:")
        .map(|n| n.to_string())
        .unwrap_or_else(|| Path::new(spec).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_else(|| spec.to_string()))
}

fn slice_command(o: &Options) -> Result<(), String> {
    if o.positional.is_empty() {
        return Err("slice needs at least one model".into());
    }
    let output = o.output.clone().ok_or("slice needs -o <out.gcode>")?;
    let config = resolve(o)?;
    let s = settings_from(&config)?;
    let mut objects = Vec::new();
    for spec in &o.positional {
        let (mesh, _) = load_model(spec)?;
        objects.push(Object { name: model_name(spec), mesh });
    }
    let job = Job { objects, settings: s.clone(), center: o.center };
    let file = std::fs::File::create(&output).map_err(|e| format!("{}: {e}", output.display()))?;
    let mut out = std::io::BufWriter::new(file);
    let result = engine::slice(&job, &mut out, &Hooks { max_threads: o.threads, ..Hooks::default() });
    drop(out);
    let summary = match result {
        Ok(summary) => summary,
        Err(e) => {
            let _ = std::fs::remove_file(&output);
            return Err(e.to_string());
        }
    };
    for w in &summary.warnings {
        eprintln!("warning [{}]: {}", w.code, w.message);
    }
    println!(
        "{}: {} layers, {}, {:.2} m of filament ({:.1} g)",
        output.display(),
        summary.layers,
        sk_native::gcode::duration(summary.duration_s),
        summary.filament_mm / 1000.0,
        summary.filament_g
    );
    if o.check {
        let text = std::fs::read_to_string(&output).map_err(|e| e.to_string())?;
        report_checks(&text, &s)?;
    }
    Ok(())
}

fn report_checks(text: &str, s: &Settings) -> Result<(), String> {
    let report = sk_gcode::check::check(text, &engine::check_limits(s));
    if report.passed() {
        println!("checks: passed");
        Ok(())
    } else {
        for v in report.violations.iter().take(20) {
            eprintln!("line {}: {:?}: {}", v.line, v.rule, v.message);
        }
        Err(format!("checks: {} violations", report.violations.len()))
    }
}

fn read_gcode(o: &Options) -> Result<(String, Settings), String> {
    let path = o.positional.first().ok_or("which G-code file?")?;
    let text = std::fs::read_to_string(path).map_err(|e| format!("{path}: {e}"))?;
    Ok((text, settings_from(&resolve(o)?)?))
}

fn run(args: &[String]) -> Result<(), String> {
    let Some(command) = args.first() else {
        print!("{USAGE}");
        return Ok(());
    };
    let o = parse_args(&args[1..])?;
    match command.as_str() {
        "slice" => slice_command(&o),
        "bench" => bench::run(&o),
        "check" => {
            let (text, s) = read_gcode(&o)?;
            report_checks(&text, &s)
        }
        "measure" => {
            let (text, s) = read_gcode(&o)?;
            let m = sk_gcode::measure::measure(&text, &engine::measure_options(&s));
            println!("{}", serde_json::to_string_pretty(&m).map_err(|e| e.to_string())?);
            Ok(())
        }
        "fixture" => {
            let name = o.positional.first().ok_or("which fixture?")?;
            let output = o.output.clone().ok_or("fixture needs -o <file.stl>")?;
            std::fs::write(&output, stl::write_binary(&fixture(name)?)).map_err(|e| e.to_string())
        }
        "settings" => {
            println!("{}", settings::schema_json());
            Ok(())
        }
        "--version" | "-V" => {
            println!("sk-native {}", sk_native::VERSION);
            Ok(())
        }
        "--help" | "-h" | "help" => {
            print!("{USAGE}");
            Ok(())
        }
        other => Err(format!("unknown command '{other}'\n\n{USAGE}")),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("error: {message}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn parses_options() {
        let o = parse_args(&args(&[
            "a.stl",
            "--profile",
            "p.json",
            "--set",
            "layer_height=0.3",
            "-o",
            "x.gcode",
            "--threads",
            "2",
            "--no-center",
        ]))
        .unwrap();
        assert_eq!(o.positional, vec!["a.stl"]);
        assert_eq!(o.sets, vec![("layer_height".to_string(), "0.3".to_string())]);
        assert_eq!(o.threads, 2);
        assert!(!o.center);
        assert!(parse_args(&args(&["--set", "nope"])).is_err());
        assert!(parse_args(&args(&["--bogus"])).is_err());
        assert!(parse_args(&args(&["--profile"])).is_err());
    }

    #[test]
    fn names_models() {
        assert_eq!(model_name("fixture:vase"), "vase");
        assert_eq!(model_name("/x/y/benchy.stl"), "benchy");
        assert!(load_model("fixture:nope").is_err());
        assert!(load_model("fixture:cube").is_ok());
    }
}

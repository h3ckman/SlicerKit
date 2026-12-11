// SPDX-License-Identifier: AGPL-3.0-only
//! The whole pipeline: STL to G-code that passes the sanity checks (docs/checks.md), with the
//! spiral vase and dialect invariants (docs/vase.md, docs/gcode.md).

use std::collections::BTreeMap;
use std::sync::Mutex;
use std::sync::atomic::AtomicBool;

use proptest::prelude::*;
use sk_gcode::check::check;
use sk_gcode::measure::measure;
use sk_gcode::parse::{Event, Parser};
use sk_native::engine::{self, Error, Hooks, Job, Object};
use sk_native::fixtures;
use sk_native::mesh::Mesh;
use sk_native::settings::{self, Settings};

fn settings_with(pairs: &[(&str, &str)]) -> Settings {
    let mut m = settings::defaults();
    for (k, v) in pairs {
        m.insert(k.to_string(), v.to_string());
    }
    Settings::from_map(&m).unwrap_or_else(|issues| panic!("{issues:?}"))
}

fn slice(mesh: Mesh, s: &Settings) -> (String, engine::Summary) {
    let job = Job { objects: vec![Object { name: "part".into(), mesh }], settings: s.clone(), center: true };
    let mut out = Vec::new();
    let summary = engine::slice(&job, &mut out, &Hooks::default()).unwrap();
    (String::from_utf8(out).unwrap(), summary)
}

fn cube_shell(flavor: &str) -> Settings {
    settings_with(&[("gcode_flavor", flavor), ("wall_count", "2"), ("bottom_layers", "0")])
}

fn vase(flavor: &str) -> Settings {
    settings_with(&[("gcode_flavor", flavor), ("spiral_vase", "1"), ("bottom_layers", "3")])
}

fn assert_sane(gcode: &str, s: &Settings) {
    let report = check(gcode, &engine::check_limits(s));
    assert!(report.clean(), "{:#?}", &report.violations[..report.violations.len().min(10)]);
}

#[test]
fn a_cube_shell_passes_the_checks_on_klipper_and_marlin() {
    for flavor in ["klipper", "marlin"] {
        let s = cube_shell(flavor);
        let (gcode, summary) = slice(fixtures::cube(20.0), &s);
        assert_sane(&gcode, &s);
        assert_eq!(summary.layers, 100);
        assert_eq!(gcode.matches(";LAYER_CHANGE").count(), 100);
    }
}

#[test]
fn a_vase_passes_the_checks_on_klipper_and_marlin() {
    for flavor in ["klipper", "marlin"] {
        let s = vase(flavor);
        let (gcode, _) = slice(fixtures::vase(), &s);
        assert_sane(&gcode, &s);
    }
}

#[test]
fn layer_markers_rise() {
    let (gcode, _) = slice(fixtures::cube(20.0), &cube_shell("klipper"));
    let zs: Vec<f64> = gcode.lines().filter_map(|l| l.strip_prefix(";Z:")).map(|v| v.parse().unwrap()).collect();
    assert_eq!(zs.len(), 100);
    assert!(zs.windows(2).all(|p| p[1] > p[0]));
    assert!((zs[99] - 20.0).abs() < 1e-9);
}

/// Every move between the spiral's start marker and the end sequence: (from, to, de).
fn spiral_moves(gcode: &str) -> Vec<([f64; 3], [f64; 3], f64)> {
    let mut parser = Parser::new();
    let mut moves = Vec::new();
    let mut in_spiral = false;
    for line in gcode.lines() {
        if line.starts_with("; spiral") {
            in_spiral = true;
        }
        parser.line(line, |e| {
            if let Event::Move { from, to, de, .. } = e {
                if in_spiral {
                    moves.push((from, to, de));
                }
            }
        });
        if line.starts_with("; end of print") {
            break;
        }
    }
    moves
}

#[test]
fn a_vase_spirals_without_travel() {
    let s = vase("klipper");
    let (gcode, summary) = slice(fixtures::vase(), &s);
    let moves = spiral_moves(&gcode);
    assert!(moves.len() > 1000, "{}", moves.len());
    let mut z = 0.0;
    for (from, to, de) in &moves {
        assert!(to[2] + 1e-9 >= z, "z went down");
        let xy = (to[0] - from[0]).hypot(to[1] - from[1]);
        if xy > 1e-9 {
            assert!(*de > 0.0, "travel or dry move inside the spiral");
            assert!(to[2] > from[2] - 1e-9);
        } else {
            assert!(*de >= 0.0, "retraction inside the spiral");
        }
        z = to[2];
    }
    // The spiral ends at the top of the last layer.
    let top = summary.top_z;
    assert!((moves.last().unwrap().1[2] - top).abs() < 1e-3);
}

#[test]
fn dialects_label_objects() {
    let (klipper, _) = slice(fixtures::cube(20.0), &cube_shell("klipper"));
    assert!(klipper.contains("EXCLUDE_OBJECT_DEFINE NAME=part"));
    assert_eq!(klipper.matches("EXCLUDE_OBJECT_START NAME=part").count(), 100);
    assert_eq!(klipper.matches("EXCLUDE_OBJECT_END NAME=part").count(), 100);
    assert!(klipper.contains("SET_PRINT_STATS_INFO TOTAL_LAYER=100"));
    let (marlin, _) = slice(fixtures::cube(20.0), &cube_shell("marlin"));
    assert!(marlin.contains("M486 T1"));
    assert!(!marlin.contains("EXCLUDE_OBJECT"));
    assert!(!marlin.contains("SET_PRINT_STATS_INFO"));
    let s = settings_with(&[("label_objects", "0")]);
    let (plain, _) = slice(fixtures::cube(20.0), &s);
    assert!(!plain.contains("EXCLUDE_OBJECT"));
}

#[test]
fn output_is_deterministic_across_thread_counts() {
    let s = cube_shell("klipper");
    let job = Job { objects: vec![Object { name: "part".into(), mesh: fixtures::vase() }], settings: s, center: true };
    let mut one = Vec::new();
    engine::slice(&job, &mut one, &Hooks { max_threads: 1, ..Hooks::default() }).unwrap();
    let mut many = Vec::new();
    engine::slice(&job, &mut many, &Hooks { max_threads: 8, ..Hooks::default() }).unwrap();
    assert!(one == many);
}

#[test]
fn estimates_match_the_written_file() {
    let s = vase("klipper");
    let (gcode, summary) = slice(fixtures::vase(), &s);
    let m = measure(&gcode, &engine::measure_options(&s));
    assert!((m.filament_mm - summary.filament_mm).abs() < 0.01, "{} vs {}", m.filament_mm, summary.filament_mm);
    assert!((m.estimated_time_s - summary.duration_s).abs() / summary.duration_s < 0.01);
    assert_eq!(m.reported.filament_mm.map(|v| (v * 100.0).round()), Some((summary.filament_mm * 100.0).round()));
    assert!(m.reported.duration_s.is_some());
    assert!(summary.filament_g > 0.0);
    // The model's volume, give or take the prime line and the vase's single wall, is not the
    // point here; the cube's walls are: 2 walls × 4 sides × ~19 mm × 100 layers.
    let (cube, cube_summary) = slice(fixtures::cube(20.0), &cube_shell("klipper"));
    let cm = measure(&cube, &engine::measure_options(&cube_shell("klipper")));
    assert!(cm.features["outerWall"].extrude_mm > 7000.0 && cm.features["outerWall"].extrude_mm < 8000.0);
    assert!(cube_summary.duration_s > 60.0);
}

#[test]
fn the_header_is_readable_by_gcodekit() {
    let (gcode, _) = slice(fixtures::cube(20.0), &cube_shell("klipper"));
    let head: Vec<&str> = gcode.lines().take(12).collect();
    assert!(head[0].starts_with("; generated by SlicerKit Native "));
    assert!(head.contains(&"; total layer number = 100"));
    assert!(head.contains(&"; printable_area = 0x0,235x0,235x235,0x235"));
    assert!(gcode.contains(";TYPE:Outer wall"));
    assert!(gcode.contains(";TYPE:Inner wall"));
}

#[test]
fn bottom_layers_are_filled() {
    let s = settings_with(&[("wall_count", "2"), ("bottom_layers", "3")]);
    let (gcode, _) = slice(fixtures::cube(20.0), &s);
    let m = measure(&gcode, &engine::measure_options(&s));
    let bottom = m.features["bottomSurface"].extrude_mm;
    // Three layers of a ~18 mm square at 0.45 mm spacing ≈ 3 × 18² / 0.45.
    assert!(bottom > 1800.0 && bottom < 2400.0, "{bottom}");
    assert_sane(&gcode, &s);
}

#[test]
fn errors_map_to_their_kinds() {
    let run = |mesh: Mesh, s: Settings| {
        let job = Job { objects: vec![Object { name: "x".into(), mesh }], settings: s, center: true };
        engine::slice(&job, &mut Vec::new(), &Hooks::default())
    };
    assert!(matches!(run(fixtures::cube(20.0), settings_with(&[("infill_density", "20%")])), Err(Error::Unsupported(_))));
    assert!(matches!(run(fixtures::cube(300.0), settings_with(&[])), Err(Error::OutsideBuildVolume(_))));
    assert!(matches!(run(Mesh::default(), settings_with(&[])), Err(Error::EmptyPlate)));
    let empty = Job { objects: vec![], settings: settings_with(&[]), center: true };
    assert!(matches!(engine::slice(&empty, &mut Vec::new(), &Hooks::default()), Err(Error::EmptyPlate)));
    let two = Job {
        objects: vec![Object { name: "a".into(), mesh: fixtures::cube(10.0) }, Object { name: "b".into(), mesh: fixtures::cube(10.0) }],
        settings: settings_with(&[("spiral_vase", "1")]),
        center: true,
    };
    assert!(matches!(engine::slice(&two, &mut Vec::new(), &Hooks::default()), Err(Error::Unsupported(_))));
}

#[test]
fn two_objects_print_side_by_side() {
    let job = Job {
        objects: vec![
            Object { name: "a".into(), mesh: fixtures::cube(10.0) },
            Object { name: "b".into(), mesh: fixtures::cylinder(6.0, 15.0, 48) },
        ],
        settings: cube_shell("klipper"),
        center: true,
    };
    let mut out = Vec::new();
    let summary = engine::slice(&job, &mut out, &Hooks::default()).unwrap();
    let gcode = String::from_utf8(out).unwrap();
    assert_eq!(summary.layers, 75);
    assert_eq!(gcode.matches("EXCLUDE_OBJECT_START NAME=a").count(), 50);
    assert_eq!(gcode.matches("EXCLUDE_OBJECT_START NAME=b").count(), 75);
    assert_sane(&gcode, &cube_shell("klipper"));
}

#[test]
fn cancel_and_progress() {
    let job = Job { objects: vec![Object { name: "v".into(), mesh: fixtures::vase() }], settings: vase("klipper"), center: true };
    let cancelled = AtomicBool::new(true);
    let result = engine::slice(&job, &mut Vec::new(), &Hooks { cancel: Some(&cancelled), ..Hooks::default() });
    assert!(matches!(result, Err(Error::Cancelled)));

    let seen = Mutex::new(Vec::new());
    let progress = |f: f64, stage: &str| seen.lock().unwrap().push((f, stage.to_string()));
    engine::slice(&job, &mut Vec::new(), &Hooks { progress: Some(&progress), ..Hooks::default() }).unwrap();
    let seen = seen.into_inner().unwrap();
    assert!(seen.windows(2).all(|p| p[1].0 >= p[0].0));
    assert_eq!(seen.last().unwrap().0, 1.0);
    assert!(seen.iter().all(|(_, s)| ["prepare", "slice", "perimeters", "gcode"].contains(&s.as_str())));
}

#[test]
fn start_and_end_templates() {
    let s = settings_with(&[
        ("start_gcode", "M190 S{bed_temperature}\nM109 S{nozzle_temperature}\nG28\nG90\nM83"),
        ("end_gcode", "M104 S0\nM140 S0\nM84"),
    ]);
    let (gcode, _) = slice(fixtures::cube(20.0), &s);
    assert!(gcode.contains("M190 S60\nM109 S210\nG28"));
    assert_sane(&gcode, &s);
    let bad = settings_with(&[("start_gcode", "M109 S{no_such_setting}")]);
    let job = Job { objects: vec![Object { name: "x".into(), mesh: fixtures::cube(20.0) }], settings: bad, center: true };
    assert!(matches!(engine::slice(&job, &mut Vec::new(), &Hooks::default()), Err(Error::InvalidConfig(_))));
}

#[test]
fn retraction_and_z_hop_on_long_travel() {
    let s = settings_with(&[("z_hop", "0.4"), ("retraction_length", "0.8")]);
    let job = Job {
        objects: vec![Object { name: "a".into(), mesh: fixtures::cube(10.0) }, Object { name: "b".into(), mesh: fixtures::cube(10.0) }],
        settings: s.clone(),
        center: true,
    };
    let mut out = Vec::new();
    engine::slice(&job, &mut out, &Hooks::default()).unwrap();
    let gcode = String::from_utf8(out).unwrap();
    assert!(gcode.contains("G1 E-0.8 F2400"));
    assert!(gcode.contains("G1 E0.8 F2400"));
    assert_sane(&gcode, &s);
}

proptest! {
    #![proptest_config(ProptestConfig { cases: 24, ..ProptestConfig::default() })]
    #[test]
    fn random_valid_settings_give_sane_gcode(
        size in prop::array::uniform3(5.0f64..60.0),
        layer in 0.08f64..0.3,
        first in 0.12f64..0.3,
        width in 0.38f64..0.7,
        walls in 1usize..4,
        bottom in 0usize..4,
        vase in any::<bool>(),
        marlin in any::<bool>(),
        speed in 20.0f64..200.0,
        seam_rear in any::<bool>(),
    ) {
        let pairs: BTreeMap<&str, String> = BTreeMap::from([
            ("layer_height", format!("{layer:.3}")),
            ("first_layer_height", format!("{first:.3}")),
            ("line_width", format!("{width:.3}")),
            ("wall_count", walls.to_string()),
            ("bottom_layers", bottom.to_string()),
            ("spiral_vase", (vase as u8).to_string()),
            ("gcode_flavor", if marlin { "marlin" } else { "klipper" }.to_string()),
            ("outer_wall_speed", format!("{speed:.0}")),
            ("inner_wall_speed", format!("{speed:.0}")),
            ("seam_position", if seam_rear { "rear" } else { "aligned" }.to_string()),
        ]);
        let pairs: Vec<(&str, &str)> = pairs.iter().map(|(k, v)| (*k, v.as_str())).collect();
        let s = settings_with(&pairs);
        let (gcode, summary) = slice(fixtures::cuboid(size), &s);
        let report = check(&gcode, &engine::check_limits(&s));
        prop_assert!(report.clean(), "{:?}", &report.violations[..report.violations.len().min(5)]);
        prop_assert!(summary.layers > 0);
    }
}

#[test]
fn warnings_for_open_meshes_and_extra_vase_islands() {
    let mut open = fixtures::cube(20.0);
    open.triangles.truncate(10); // the left side is missing
    let s = cube_shell("klipper");
    let job = Job { objects: vec![Object { name: "open".into(), mesh: open }], settings: s.clone(), center: true };
    let mut out = Vec::new();
    let summary = engine::slice(&job, &mut out, &Hooks::default()).unwrap();
    assert!(summary.warnings.iter().any(|w| w.code == "open_mesh" && w.objects == ["open"]));

    // Two bodies in one object: a spiral can only follow one of them.
    let two = Mesh::merged(&[fixtures::cylinder(10.0, 20.0, 48), fixtures::cylinder(5.0, 20.0, 32).translated([40.0, 0.0, 0.0])]);
    let job = Job { objects: vec![Object { name: "pair".into(), mesh: two }], settings: vase("klipper"), center: true };
    let mut out = Vec::new();
    let summary = engine::slice(&job, &mut out, &Hooks::default()).unwrap();
    assert!(summary.warnings.iter().any(|w| w.code == "vase_islands"));
    assert_sane(&String::from_utf8(out).unwrap(), &vase("klipper"));
}

#[test]
fn empty_layers_between_bodies_are_skipped() {
    let stacked = Mesh::merged(&[fixtures::cube(10.0), fixtures::cube(10.0).translated([0.0, 0.0, 15.0])]);
    let (gcode, summary) = slice(stacked, &cube_shell("klipper"));
    assert_eq!(summary.layers, 125);
    // Layers in the 5 mm gap have markers but nothing printed.
    assert!(gcode.matches("EXCLUDE_OBJECT_START").count() < 125);
}

struct Broken;
impl std::io::Write for Broken {
    fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
        Err(std::io::Error::other("disk full"))
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

#[test]
fn errors_say_what_happened() {
    let job = Job { objects: vec![Object { name: "c".into(), mesh: fixtures::cube(20.0) }], settings: cube_shell("klipper"), center: true };
    let error = engine::slice(&job, &mut Broken, &Hooks::default()).unwrap_err();
    assert!(matches!(error, Error::Io(_) | Error::InvalidConfig(_)), "{error}");
    let messages = [
        Error::Unsupported("x".into()),
        Error::InvalidConfig("x".into()),
        Error::EmptyPlate,
        Error::OutsideBuildVolume("x".into()),
        Error::Cancelled,
        Error::Io(std::io::Error::other("x")),
        Error::Internal("x".into()),
    ]
    .map(|e| e.to_string());
    assert_eq!(messages.iter().collect::<std::collections::HashSet<_>>().len(), 7);
    let from: Error = std::io::Error::other("y").into();
    assert!(matches!(from, Error::Io(_)));
    assert!(engine::peak_bytes_estimate(1_000_000, 8) > 40_000_000);
}

#[test]
fn a_model_thinner_than_its_first_layer_is_empty() {
    let flat = fixtures::cuboid([10.0, 10.0, 0.05]);
    let job = Job {
        objects: vec![Object { name: "flat".into(), mesh: flat }],
        settings: settings_with(&[("first_layer_height", "0.2")]),
        center: true,
    };
    assert!(matches!(engine::slice(&job, &mut Vec::new(), &Hooks::default()), Err(Error::EmptyPlate)));
}

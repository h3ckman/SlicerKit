// SPDX-License-Identifier: AGPL-3.0-only
//! The G-code writer on its own (docs/gcode.md): numbers, templates, travel and paths.

use sk_native::gcode::{Writer, cross_section, duration, fill_template, number};
use sk_native::plan::{Feature, Path};
use sk_native::settings::{self, Settings};

fn settings_with(pairs: &[(&str, &str)]) -> Settings {
    let mut m = settings::defaults();
    for (k, v) in pairs {
        m.insert(k.to_string(), v.to_string());
    }
    Settings::from_map(&m).unwrap()
}

fn written(s: &Settings, body: impl FnOnce(&mut Writer<'_, &mut Vec<u8>>)) -> String {
    let mut out = Vec::new();
    {
        let mut w = Writer::new(&mut out, s);
        w.start(1, &[]).unwrap();
        body(&mut w);
        w.finish().unwrap();
    }
    String::from_utf8(out).unwrap()
}

#[test]
fn numbers_are_trimmed() {
    assert_eq!(number(1.5, 3), "1.5");
    assert_eq!(number(2.0, 3), "2");
    assert_eq!(number(-0.0001, 3), "0");
    assert_eq!(number(0.123456, 5), "0.12346");
    assert_eq!(number(1800.0, 0), "1800");
    assert_eq!(duration(3723.4), "1h 2m 3s");
    assert_eq!(duration(61.0), "1m 1s");
    assert_eq!(duration(5.0), "5s");
    assert!((cross_section(0.45, 0.2) - (0.25 * 0.2 + std::f64::consts::PI * 0.01)).abs() < 1e-12);
}

#[test]
fn templates_fill_settings() {
    let s = settings_with(&[]);
    assert_eq!(fill_template("M104 S{nozzle_temperature}", &s).unwrap(), "M104 S210");
    assert_eq!(fill_template("no braces", &s).unwrap(), "no braces");
    assert_eq!(fill_template("open {brace", &s).unwrap(), "open {brace");
    assert!(fill_template("{nope}", &s).is_err());
}

#[test]
fn template_dwells_count_towards_the_estimate() {
    let quick = settings_with(&[("end_gcode", "M104 S0\nM140 S0")]);
    let slow = settings_with(&[("end_gcode", "G4 S30\nM104 S0\nM140 S0")]);
    let time = |s: &Settings| {
        let mut out = Vec::new();
        let mut w = Writer::new(&mut out, s);
        w.start(1, &[]).unwrap();
        w.finish().unwrap().1.duration_s
    };
    assert!((time(&slow) - time(&quick) - 30.0).abs() < 1e-6);
}

fn line(points: &[[f64; 3]]) -> Path {
    Path { feature: Feature::OuterWall, points: points.to_vec(), width: 0.45, height: 0.2, flow_ramp: false }
}

#[test]
fn travel_without_retraction_and_downwards() {
    let s = settings_with(&[("retraction_length", "0")]);
    let text = written(&s, |w| {
        w.path(&line(&[[50.0, 50.0, 0.2], [60.0, 50.0, 0.2]]), 30.0).unwrap();
        w.path(&line(&[[100.0, 100.0, 0.2], [110.0, 100.0, 0.2]]), 30.0).unwrap();
        // A single point is nothing to print.
        w.path(&line(&[[5.0, 5.0, 0.2]]), 30.0).unwrap();
    });
    let body = &text[text.find("G90\nM83\nSET_PRINT_STATS_INFO").unwrap()..text.find("; end of print").unwrap()];
    assert!(!body.contains("G1 E-"), "no retraction when its length is 0");
    // From z = 2 after the prime line, the head moves across first, then down.
    let across = body.find("G0 X50 Y50").unwrap();
    let down = body.find("G1 Z0.2").unwrap();
    assert!(across < down);
}

#[test]
fn feature_and_width_markers_change_only_when_needed() {
    let s = settings_with(&[]);
    let text = written(&s, |w| {
        w.path(&line(&[[50.0, 50.0, 0.2], [60.0, 50.0, 0.2]]), 30.0).unwrap();
        w.path(&line(&[[60.0, 50.0, 0.2], [60.0, 60.0, 0.2]]), 30.0).unwrap();
        let mut inner = line(&[[60.0, 60.0, 0.2], [50.0, 60.0, 0.2]]);
        inner.feature = Feature::InnerWall;
        inner.width = 0.5;
        w.path(&inner, 30.0).unwrap();
        w.comment("done").unwrap();
    });
    assert_eq!(text.matches(";TYPE:Outer wall").count(), 1);
    assert_eq!(text.matches(";TYPE:Inner wall").count(), 1);
    assert_eq!(text.matches(";WIDTH:").count(), 2);
    assert!(text.contains("; done\n"));
}

#[test]
fn repeated_and_tiny_steps_write_nothing() {
    let s = settings_with(&[]);
    let text = written(&s, |w| {
        // A repeated point, then a step below the 0.001 mm resolution, then a real move.
        w.path(&line(&[[50.0, 50.0, 0.2], [50.0, 50.0, 0.2], [50.0002, 50.0, 0.2], [60.0, 50.0, 0.2]]), 30.0).unwrap();
    });
    let wall = &text[text.find(";TYPE:Outer wall").unwrap()..text.find("; end of print").unwrap()];
    let extruding: Vec<&str> = wall.lines().filter(|l| l.starts_with("G1 X") && l.contains(" E")).collect();
    assert_eq!(extruding.len(), 1, "{extruding:?}");
    assert!(extruding[0].starts_with("G1 X60 "), "{}", extruding[0]);
}

#[test]
fn a_failed_write_says_why() {
    struct Full;
    impl std::io::Write for Full {
        fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
            Err(std::io::Error::other("disk full"))
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let s = settings_with(&[]);
    assert_eq!(Writer::new(Full, &s).start(1, &[]).unwrap_err(), "disk full");
}

#[test]
fn ramped_paths_rise_in_small_pieces() {
    let s = settings_with(&[]);
    let text = written(&s, |w| {
        let mut ramp = line(&[[50.0, 50.0, 0.2], [55.0, 50.0, 0.4]]);
        ramp.flow_ramp = true;
        w.path(&ramp, 30.0).unwrap();
    });
    let wall = &text[text.find(";TYPE:Outer wall").unwrap()..];
    let pieces: Vec<&str> = wall.lines().filter(|l| l.starts_with("G1 X") && l.contains('E')).collect();
    assert_eq!(pieces.len(), 10);
    let e = |l: &str| l.split(" E").nth(1).unwrap().split(' ').next().unwrap().parse::<f64>().unwrap();
    assert!(e(pieces[9]) > e(pieces[0]) * 10.0, "flow ramps up");
}

// SPDX-License-Identifier: AGPL-3.0-only
//! The interpreter's corner cases: line numbers, offsets, dwells, limits, dialect markers.

use sk_gcode::measure::{MeasureOptions, measure};
use sk_gcode::motion::{Estimator, MotionLimits};
use sk_gcode::parse::{Event, Heater, Parser};

fn events(text: &str) -> Vec<String> {
    let mut parser = Parser::new();
    let mut out = Vec::new();
    for line in text.lines() {
        parser.line(line, |e| out.push(format!("{e:?}")));
    }
    out
}

#[test]
fn line_numbers_and_checksums_are_ignored() {
    let mut parser = Parser::new();
    let mut moves = Vec::new();
    parser.line("N10 G1 X5 Y6*45", |e| moves.push(e));
    assert_eq!(moves, vec![Event::Move { from: [0.0; 3], to: [5.0, 6.0, 0.0], de: 0.0, feed: 0.0 }]);
}

#[test]
fn text_arguments_are_not_numbers() {
    assert!(events("M486 Acube.stl_id_0\nM117 Printing layer 3\nM118 E1 hello").is_empty());
}

#[test]
fn g92_offsets_shift_logical_positions() {
    let mut parser = Parser::new();
    parser.line("G1 X10 Y10", |_| {});
    parser.line("G92 X0 Y0", |_| {});
    let mut to = None;
    parser.line("G1 X5 Y5", |e| {
        if let Event::Move { to: t, .. } = e {
            to = Some(t);
        }
    });
    assert_eq!(to, Some([15.0, 15.0, 0.0]), "machine position = logical + offset");
    parser.line("G28 X", |_| {});
    assert_eq!(parser.position[0], 0.0);
    assert_eq!(parser.position[1], 15.0);
}

#[test]
fn dwells_limits_and_temperatures() {
    let e = events(
        "G4 S1 P500\nM204 S1200\nSET_VELOCITY_LIMIT ACCEL=800 SQUARE_CORNER_VELOCITY=4\nM109\nM104 R190\nTEMPERATURE_WAIT SENSOR=heater_bed MINIMUM=55\nT0\nM900 K0.04",
    );
    assert_eq!(e[0], "Dwell(1.5)");
    assert!(e[1].contains("acceleration: Some(1200.0)"));
    assert!(e[2].contains("acceleration: Some(800.0)") && e[2].contains("Some(4.0)"));
    assert!(e[3].starts_with("Malformed"));
    assert!(e[4].contains("Nozzle") && e[4].contains("190"));
    assert!(e[5].contains("Bed") && e[5].contains("wait: true"));
    assert_eq!(e.len(), 6);
    let _ = Heater::Bed;
}

#[test]
fn dialect_markers() {
    let e = events(";LAYER:3\n;CHANGE_LAYER\n; FEATURE: Outer wall\n;TYPE:WALL-OUTER\n;HEIGHT:0.2\n;Z:0.6\n; anything else\n;Z:bad");
    assert_eq!(e[0], "LayerChange");
    assert_eq!(e[1], "LayerChange");
    assert_eq!(e[2], "Feature(\"Outer wall\")");
    assert_eq!(e[3], "Feature(\"WALL-OUTER\")");
    assert_eq!(e[4], "LayerHeight(0.2)");
    assert_eq!(e[5], "LayerZ(0.6)");
    assert_eq!(e[6], "Comment(\"anything else\")");
    assert_eq!(e.len(), 7, "an unreadable ;Z: is ignored");
}

#[test]
fn measurements_follow_limits_dwells_and_estimates() {
    let options = MeasureOptions {
        filament_diameter: 1.75,
        filament_density: 1.24,
        motion: MotionLimits { max_speed_xy: 500.0, max_speed_z: 10.0, acceleration: 5000.0, square_corner_velocity: 5.0 },
    };
    let base = "G28\nM83\nG1 X100 F6000\n";
    let slow = format!("{base}SET_VELOCITY_LIMIT ACCEL=100 SQUARE_CORNER_VELOCITY=1\nG1 X0\nG4 S2\n");
    let fast = format!("{base}G1 X0\n");
    let (a, b) = (measure(&slow, &options), measure(&fast, &options));
    assert!(a.estimated_time_s > b.estimated_time_s + 2.0);
    let reported = measure(
        "; model printing time: 1m; total estimated time: 1d 1h 1m 1s\n; filament used [mm] = 1.5, ,2.5\n; filament used [g] = 1\n; total filament used [g] = 3\n; estimated printing time (normal mode) = 3x\n",
        &options,
    );
    assert_eq!(reported.reported.duration_s, None, "the last estimate wins, and 3x isn't a duration");
    assert_eq!(reported.reported.filament_mm, Some(4.0));
    assert_eq!(reported.reported.filament_g, Some(3.0));
    let cura = measure(";TIME:10\n; total estimated time: 1d 1h 1m 1s\n", &options);
    assert_eq!(cura.reported.duration_s, Some(90061.0));
}

#[test]
fn estimator_settings_and_running_total() {
    let mut est =
        Estimator::new(MotionLimits { max_speed_xy: 100.0, max_speed_z: 10.0, acceleration: 1000.0, square_corner_velocity: 5.0 });
    est.set_acceleration(f64::NAN);
    est.set_acceleration(5000.0); // capped at the machine's 1000
    est.set_square_corner_velocity(-1.0);
    est.set_square_corner_velocity(2.0);
    est.push([10.0, 0.0, 0.0], 0.0, 6000.0);
    let so_far = est.seconds();
    assert!((so_far - 2.0 * (10.0f64 / 1000.0).sqrt()).abs() < 1e-9);
    est.dwell(f64::NAN);
    assert!((est.finish() - so_far).abs() < 1e-12);
}

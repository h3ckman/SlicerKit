// SPDX-License-Identifier: AGPL-3.0-only
//! The checks and measurements read any text without panicking (docs/checks.md).
#![no_main]
use libfuzzer_sys::fuzz_target;
use sk_gcode::check::{Limits, check};
use sk_gcode::measure::{MeasureOptions, measure};
use sk_gcode::motion::MotionLimits;

fuzz_target!(|data: &[u8]| {
    let Ok(text) = std::str::from_utf8(data) else { return };
    let limits = Limits {
        bed_width: 235.0,
        bed_depth: 235.0,
        max_print_height: 250.0,
        nozzle_diameter: 0.4,
        filament_diameter: 1.75,
        max_speed_xy: 300.0,
        max_speed_z: 10.0,
        max_nozzle_temperature: 260.0,
        max_bed_temperature: 110.0,
        min_extrude_temperature: 170.0,
    };
    let _ = check(text, &limits);
    let motion = MotionLimits { max_speed_xy: 300.0, max_speed_z: 10.0, acceleration: 3000.0, square_corner_velocity: 5.0 };
    let _ = measure(text, &MeasureOptions { filament_diameter: 1.75, filament_density: 1.24, motion });
});

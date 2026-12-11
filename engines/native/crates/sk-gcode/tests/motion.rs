// SPDX-License-Identifier: AGPL-3.0-only
//! The time model (docs/estimate.md › Invariants).

use proptest::prelude::*;
use sk_gcode::motion::{Estimator, MotionLimits};

fn limits(accel: f64) -> MotionLimits {
    MotionLimits { max_speed_xy: 1000.0, max_speed_z: 1000.0, acceleration: accel, square_corner_velocity: 5.0 }
}

fn close(a: f64, b: f64, rel: f64) -> bool {
    (a - b).abs() <= rel * b.abs().max(1e-9)
}

#[test]
fn a_long_move_at_cruise_speed() {
    let mut est = Estimator::new(limits(1e9));
    est.push([100.0, 0.0, 0.0], 0.0, 50.0 * 60.0);
    let t = est.finish();
    assert!(close(t, 2.0, 0.01), "t = {t}");
}

#[test]
fn a_short_move_is_a_triangle() {
    let mut est = Estimator::new(limits(1000.0));
    est.push([10.0, 0.0, 0.0], 0.0, 1000.0 * 60.0);
    let t = est.finish();
    assert!(close(t, 2.0 * (10.0f64 / 1000.0).sqrt(), 1e-6), "t = {t}");
}

#[test]
fn collinear_moves_take_as_long_as_one() {
    let mut one = Estimator::new(limits(500.0));
    one.push([60.0, 0.0, 0.0], 0.0, 6000.0);
    let mut three = Estimator::new(limits(500.0));
    for _ in 0..3 {
        three.push([20.0, 0.0, 0.0], 0.0, 6000.0);
    }
    assert!(close(one.finish(), three.finish(), 1e-9));
}

#[test]
fn a_square_corner_slows_to_the_square_corner_velocity() {
    let est = Estimator::new(limits(1000.0));
    let v = est.junction_speed([1.0, 0.0, 0.0], [0.0, 1.0, 0.0], 100.0, 100.0);
    assert!(close(v, 5.0, 1e-9), "v = {v}");
    let straight = est.junction_speed([1.0, 0.0, 0.0], [1.0, 0.0, 0.0], 80.0, 100.0);
    assert!(close(straight, 80.0, 1e-12));
    let reverse = est.junction_speed([1.0, 0.0, 0.0], [-1.0, 0.0, 0.0], 80.0, 100.0);
    assert!(reverse < 1e-6);
}

#[test]
fn speed_is_limited_per_axis() {
    let mut est = Estimator::new(MotionLimits { max_speed_xy: 100.0, max_speed_z: 5.0, acceleration: 1e9, square_corner_velocity: 5.0 });
    est.push([0.0, 0.0, 10.0], 0.0, 600.0 * 60.0);
    assert!(close(est.finish(), 2.0, 0.01));
}

#[test]
fn extrude_only_moves_use_their_feed_rate() {
    let mut est = Estimator::new(limits(1000.0));
    est.push([0.0, 0.0, 0.0], -2.0, 40.0 * 60.0);
    assert!(close(est.finish(), 0.05, 1e-9));
}

#[test]
fn dwell_adds_time() {
    let mut est = Estimator::new(limits(1000.0));
    est.dwell(1.5);
    assert!(close(est.finish(), 1.5, 1e-12));
}

#[test]
fn chunked_planning_matches_a_whole_plan() {
    // A long zigzag: many more moves than the planner's buffer.
    let mut est = Estimator::new(limits(3000.0));
    let mut total_len = 0.0;
    for i in 0..20_000 {
        let d = if i % 2 == 0 { [5.0, 0.3, 0.0] } else { [-5.0, 0.3, 0.0] };
        total_len += d[0] * d[0] + d[1] * d[1];
        est.push(d, 0.0, 200.0 * 60.0);
    }
    let chunked = est.finish();
    let mut whole = Estimator::with_buffer(limits(3000.0), usize::MAX, 0);
    for i in 0..20_000 {
        let d = if i % 2 == 0 { [5.0, 0.3, 0.0] } else { [-5.0, 0.3, 0.0] };
        whole.push(d, 0.0, 200.0 * 60.0);
    }
    let whole = whole.finish();
    assert!(total_len > 0.0);
    assert!(close(chunked, whole, 0.005), "chunked {chunked} whole {whole}");
}

proptest! {
    #[test]
    fn time_is_finite_positive_and_grows_with_length(
        moves in prop::collection::vec((-50.0f64..50.0, -50.0f64..50.0, 0.0f64..1.0, 1.0f64..300.0), 1..200),
        scale in 1.0f64..3.0,
    ) {
        let mut a = Estimator::new(limits(2000.0));
        let mut b = Estimator::new(limits(2000.0));
        for &(x, y, z, v) in &moves {
            a.push([x, y, z], 0.0, v * 60.0);
            b.push([x * scale, y * scale, z * scale], 0.0, v * 60.0);
        }
        let ta = a.finish();
        let tb = b.finish();
        prop_assert!(ta.is_finite() && ta >= 0.0);
        prop_assert!(tb + 1e-9 >= ta, "scaled {} < original {}", tb, ta);
    }
}

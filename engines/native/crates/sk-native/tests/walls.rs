// SPDX-License-Identifier: AGPL-3.0-only
//! Walls, seams and bottom fill (docs/walls.md › Invariants).

use proptest::prelude::*;
use sk_native::fill;
use sk_native::geom::{Contour, Shapes, bounds, contains, shapes_area, signed_area};
use sk_native::plan::{SeamPosition, seam_index};
use sk_native::walls::{inset, walls};

fn square(x0: f64, y0: f64, side: f64) -> Contour {
    vec![[x0, y0], [x0 + side, y0], [x0 + side, y0 + side], [x0, y0 + side]]
}

fn square_shapes(side: f64) -> Shapes {
    vec![vec![square(0.0, 0.0, side)]]
}

#[test]
fn the_outer_wall_of_a_square_is_a_smaller_square() {
    let islands = walls(&square_shapes(20.0), 2, 0.45);
    assert_eq!(islands.len(), 1);
    let outer = &islands[0].loops[0];
    assert_eq!(outer.len(), 1);
    let (min, max) = bounds(&outer[0]);
    assert!((max[0] - min[0] - 19.55).abs() < 1e-6, "{min:?} {max:?}");
    assert!((min[0] - 0.225).abs() < 1e-6);
    let inner = &islands[0].loops[1];
    let (imin, _) = bounds(&inner[0]);
    assert!((imin[0] - min[0] - 0.45).abs() < 1e-6, "walls are a width apart");
    assert!(signed_area(&outer[0]) > 0.0);
}

#[test]
fn walls_stay_inside_and_vanish_when_too_thin() {
    let shapes = vec![vec![vec![[0.0, 0.0], [0.5, 0.0], [0.5, 30.0], [0.0, 30.0]]]];
    let islands = walls(&shapes, 3, 0.45);
    // 0.5 mm wide fits one 0.45 mm wall, not a second.
    assert_eq!(islands[0].loops.len(), 1);
    let thin = vec![vec![vec![[0.0, 0.0], [0.4, 0.0], [0.4, 30.0], [0.0, 30.0]]]];
    assert!(walls(&thin, 2, 0.45).iter().all(|i| i.loops.is_empty()));
}

#[test]
fn holes_get_walls_too() {
    let shapes = vec![vec![square(0.0, 0.0, 30.0), {
        let mut hole = square(10.0, 10.0, 10.0);
        hole.reverse();
        hole
    }]];
    let islands = walls(&shapes, 1, 0.4);
    assert_eq!(islands[0].loops[0].len(), 2);
    let hole = islands[0].loops[0].iter().find(|c| signed_area(c) < 0.0).unwrap();
    let (min, max) = bounds(hole);
    assert!((max[0] - min[0] - 10.4).abs() < 1e-6);
}

#[test]
fn islands_are_kept_apart() {
    let shapes = vec![vec![square(0.0, 0.0, 10.0)], vec![square(20.0, 0.0, 10.0)]];
    let islands = walls(&shapes, 2, 0.4);
    assert_eq!(islands.len(), 2);
}

#[test]
fn fill_lines_are_inside_and_spaced() {
    let area = inset(&square_shapes(20.0), 1.0);
    let lines = fill::rectilinear(&area, 0.5, 0.0);
    assert!(!lines.is_empty());
    for line in &lines {
        for p in line {
            assert!(contains(&area, *p, 1e-6), "{p:?}");
        }
    }
    // Horizontal lines at y = (k + 0.5)·0.5 between 1 and 19: 36 lines.
    assert_eq!(lines.len(), 36);
    let ys: Vec<f64> = lines.iter().map(|l| l[0][1]).collect();
    for pair in ys.windows(2) {
        assert!((pair[1] - pair[0] - 0.5).abs() < 1e-9);
    }
    // Zigzag: consecutive lines alternate direction.
    assert!(lines[0][0][0] < lines[0][1][0]);
    assert!(lines[1][0][0] > lines[1][1][0]);
}

#[test]
fn fill_at_45_degrees_covers_the_area() {
    let area = square_shapes(20.0);
    let spacing = 0.4;
    let lines = fill::rectilinear(&area, spacing, std::f64::consts::FRAC_PI_4);
    let covered: f64 = lines.iter().map(|l| ((l[1][0] - l[0][0]).hypot(l[1][1] - l[0][1])) * spacing).sum();
    assert!((covered - 400.0).abs() / 400.0 < 0.02, "covered {covered}");
}

#[test]
fn fill_skips_holes() {
    let mut hole = square(5.0, 5.0, 10.0);
    hole.reverse();
    let area = vec![vec![square(0.0, 0.0, 20.0), hole]];
    for line in fill::rectilinear(&area, 0.5, 0.3) {
        let mid = [(line[0][0] + line[1][0]) / 2.0, (line[0][1] + line[1][1]) / 2.0];
        assert!(contains(&area, mid, 1e-6));
    }
}

#[test]
fn seams() {
    let c = square(0.0, 0.0, 10.0);
    // Rear: largest y, then smallest x → (0, 10).
    assert_eq!(seam_index(&c, SeamPosition::Rear, None), 3);
    // Aligned: nearest to the previous seam.
    assert_eq!(seam_index(&c, SeamPosition::Aligned, Some([11.0, -1.0])), 1);
    assert_eq!(seam_index(&c, SeamPosition::Aligned, None), 3);
}

proptest! {
    #[test]
    fn walls_stay_inside_random_rectangles(w in 2.0f64..60.0, d in 2.0f64..60.0, n in 1usize..5, lw in 0.3f64..0.8) {
        let shapes = vec![vec![vec![[0.0, 0.0], [w, 0.0], [w, d], [0.0, d]]]];
        for island in walls(&shapes, n, lw) {
            prop_assert!(island.loops.len() <= n);
            for wall in &island.loops {
                for contour in wall {
                    for p in contour {
                        prop_assert!(contains(&shapes, *p, 1e-6));
                    }
                }
            }
        }
        let area = inset(&shapes, lw * n as f64);
        prop_assert!(shapes_area(&area) <= w * d);
        for line in fill::rectilinear(&area, lw, 0.7) {
            for p in line {
                prop_assert!(contains(&shapes, p, 1e-6));
            }
        }
    }
}

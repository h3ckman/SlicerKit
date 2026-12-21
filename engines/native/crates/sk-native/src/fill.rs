// SPDX-License-Identifier: AGPL-3.0-only
//! Rectilinear solid fill by scanlines (docs/walls.md › Bottom fill).

use crate::geom::{Point, Shapes};

/// Lines `spacing` apart at `angle` radians across `area`, in zigzag order (each line's
/// direction alternates). Spans shorter than `spacing` are dropped.
pub fn rectilinear(area: &Shapes, spacing: f64, angle: f64) -> Vec<[Point; 2]> {
    let (sin, cos) = angle.sin_cos();
    // Rotate by −angle so the lines are horizontal.
    let rotate = |p: Point| [p[0] * cos + p[1] * sin, -p[0] * sin + p[1] * cos];
    let unrotate = |p: Point| [p[0] * cos - p[1] * sin, p[0] * sin + p[1] * cos];
    let edges: Vec<(Point, Point)> = area
        .iter()
        .flat_map(|s| s.iter())
        .flat_map(|c| (0..c.len()).map(move |i| (c[i], c[(i + 1) % c.len()])))
        .map(|(a, b)| (rotate(a), rotate(b)))
        .collect();
    if edges.is_empty() || spacing <= 0.0 {
        return Vec::new();
    }
    let min_y = edges.iter().map(|(a, _)| a[1]).fold(f64::INFINITY, f64::min);
    let max_y = edges.iter().map(|(a, _)| a[1]).fold(f64::NEG_INFINITY, f64::max);
    let first = (min_y / spacing - 0.5).ceil() as i64;
    let last = (max_y / spacing - 0.5).floor() as i64;
    let mut lines = Vec::new();
    let mut xs: Vec<f64> = Vec::new();
    let mut forward = true;
    for k in first..=last {
        let y = (k as f64 + 0.5) * spacing;
        xs.clear();
        for (a, b) in &edges {
            if (a[1] <= y) != (b[1] <= y) {
                xs.push(a[0] + (y - a[1]) / (b[1] - a[1]) * (b[0] - a[0]));
            }
        }
        xs.sort_by(f64::total_cmp);
        let mut spans: Vec<[Point; 2]> = xs
            .as_chunks::<2>()
            .0
            .iter()
            .filter(|pair| pair[1] - pair[0] >= spacing)
            .map(|pair| [unrotate([pair[0], y]), unrotate([pair[1], y])])
            .collect();
        if spans.is_empty() {
            continue;
        }
        if !forward {
            spans.reverse();
            for span in &mut spans {
                span.swap(0, 1);
            }
        }
        lines.extend(spans);
        forward = !forward;
    }
    lines
}

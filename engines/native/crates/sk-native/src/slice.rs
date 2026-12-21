// SPDX-License-Identifier: AGPL-3.0-only
//! Cross-sections of a mesh (docs/slice.md › Cutting one layer).

use std::collections::HashMap;

use i_overlay::core::fill_rule::FillRule;
use i_overlay::float::simplify::SimplifyShape;

use crate::geom::{Contour, Point, Shapes, distance, drop_collinear, signed_area};
use crate::mesh::Mesh;

/// Contours smaller than this (mm²) are dropped.
pub const MIN_AREA: f64 = 0.01;

/// Points closer than this (mm) to the line through their neighbours are dropped from a cut: two
/// triangles of one flat face cut in one straight line. Far below the G-code's 0.001 mm resolution.
pub const COLLINEAR_TOLERANCE: f64 = 1e-4;

/// One layer's cross-section.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Section {
    pub shapes: Shapes,
    /// Chains that didn't close by themselves (the mesh has holes at this height).
    pub open_chains: usize,
}

type EdgeKey = (u32, u32);

struct Segment {
    start: EdgeKey,
    end: EdgeKey,
    from: Point,
    to: Point,
}

fn crossing(mesh: &Mesh, a: u32, b: u32, cut: f64) -> (EdgeKey, Point) {
    // Always interpolate from the smaller index, so both triangles on an edge get the same bits.
    let (lo, hi) = if a < b { (a, b) } else { (b, a) };
    let p = mesh.vertices[lo as usize].map(f64::from);
    let q = mesh.vertices[hi as usize].map(f64::from);
    let t = (cut - p[2]) / (q[2] - p[2]);
    ((lo, hi), [p[0] + t * (q[0] - p[0]), p[1] + t * (q[1] - p[1])])
}

/// The segments where the plane `z = cut` crosses the mesh, solid on their left.
fn segments(mesh: &Mesh, cut: f64) -> Vec<Segment> {
    let mut out = Vec::new();
    for t in &mesh.triangles {
        let above = t.map(|i| f64::from(mesh.vertices[i as usize][2]) >= cut);
        if above[0] == above[1] && above[1] == above[2] {
            continue;
        }
        let mut down = None;
        let mut up = None;
        for k in 0..3 {
            let (a, b) = (t[k], t[(k + 1) % 3]);
            let (ka, kb) = (above[k], above[(k + 1) % 3]);
            if ka && !kb {
                down = Some(crossing(mesh, a, b, cut));
            } else if !ka && kb {
                up = Some(crossing(mesh, a, b, cut));
            }
        }
        if let (Some((start, from)), Some((end, to))) = (down, up) {
            out.push(Segment { start, end, from, to });
        }
    }
    out
}

/// Joins segments into chains through their shared edge keys: (points, closed by itself).
fn chains(segments: &[Segment]) -> Vec<(Contour, bool)> {
    let mut by_start: HashMap<EdgeKey, usize> = HashMap::with_capacity(segments.len());
    for (i, s) in segments.iter().enumerate() {
        by_start.insert(s.start, i);
    }
    let has_predecessor: std::collections::HashSet<EdgeKey> = segments.iter().map(|s| s.end).collect();
    let mut visited = vec![false; segments.len()];
    let mut out = Vec::new();
    let walk = |first: usize, visited: &mut Vec<bool>| {
        let mut points = vec![segments[first].from];
        let mut i = first;
        loop {
            visited[i] = true;
            points.push(segments[i].to);
            match by_start.get(&segments[i].end) {
                Some(&next) if next == first => {
                    points.pop();
                    return (points, true);
                }
                Some(&next) if !visited[next] => i = next,
                _ => return (points, false),
            }
        }
    };
    // Open chains first, from their heads, then whatever is left lies on closed loops.
    for (i, s) in segments.iter().enumerate() {
        if !visited[i] && !has_predecessor.contains(&s.start) {
            out.push(walk(i, &mut visited));
        }
    }
    for i in 0..segments.len() {
        if !visited[i] {
            out.push(walk(i, &mut visited));
        }
    }
    out
}

/// Cuts `mesh` at `z = cut`. Open chains whose ends are within `close_gap` mm are closed.
pub fn slice_at(mesh: &Mesh, cut: f64, close_gap: f64) -> Section {
    let segments = segments(mesh, cut);
    let mut open_chains = 0;
    let mut loops: Vec<Contour> = Vec::new();
    for (points, closed) in chains(&segments) {
        if !closed {
            open_chains += 1;
            let gap = distance(points[0], points[points.len() - 1]);
            if gap > close_gap {
                continue;
            }
        }
        let points = drop_collinear(&points, COLLINEAR_TOLERANCE);
        if points.len() >= 3 && signed_area(&points).abs() >= MIN_AREA {
            loops.push(points);
        }
    }
    if loops.is_empty() {
        return Section { shapes: Vec::new(), open_chains };
    }
    let mut shapes = loops.simplify_shape(FillRule::NonZero);
    for shape in &mut shapes {
        shape.retain(|c| signed_area(c).abs() >= MIN_AREA);
    }
    shapes.retain(|s| !s.is_empty() && signed_area(&s[0]) > 0.0);
    Section { shapes, open_chains }
}

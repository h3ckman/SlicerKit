// SPDX-License-Identifier: AGPL-3.0-only
//! Toolpaths: the engine's intermediate representation, path ordering, seams, and the spiral
//! (docs/walls.md › Seams, docs/vase.md).

use crate::fill;
use crate::geom::{Contour, Point, distance, segment_distance, signed_area};
use crate::walls::{Island, inset};

/// Where closed loops start.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SeamPosition {
    Aligned,
    Rear,
}

/// What a path is, for speeds and the G-code's `;TYPE:` comments.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Feature {
    OuterWall,
    InnerWall,
    BottomSurface,
}

impl Feature {
    /// The name written after `;TYPE:` (the names OrcaSlicer uses, which GCodeKit reads).
    pub fn name(self) -> &'static str {
        match self {
            Feature::OuterWall => "Outer wall",
            Feature::InnerWall => "Inner wall",
            Feature::BottomSurface => "Bottom surface",
        }
    }
}

/// One extrusion: travel to `points[0]`, then extrude along the rest.
#[derive(Debug, Clone, PartialEq)]
pub struct Path {
    pub feature: Feature,
    pub points: Vec<[f64; 3]>,
    pub width: f64,
    pub height: f64,
    /// The first spiral loop: extrusion ramps from 0 to full along the path (docs/vase.md).
    pub flow_ramp: bool,
}

/// One object's geometry at one layer, before ordering: walls and bottom fill per island.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ObjectLayerGeometry {
    pub islands: Vec<(Island, Vec<[Point; 2]>)>,
    pub open_chains: usize,
}

/// The vertex a closed loop starts at.
pub fn seam_index(contour: &[Point], position: SeamPosition, previous: Option<Point>) -> usize {
    match (position, previous) {
        (SeamPosition::Aligned, Some(prev)) => {
            let mut best = 0;
            let mut best_d = f64::INFINITY;
            for (i, p) in contour.iter().enumerate() {
                let d = distance(*p, prev);
                if d < best_d - 1e-12 {
                    best = i;
                    best_d = d;
                }
            }
            best
        }
        _ => {
            let mut best = 0;
            for (i, p) in contour.iter().enumerate() {
                let b = contour[best];
                if p[1] > b[1] + 1e-9 || ((p[1] - b[1]).abs() <= 1e-9 && p[0] < b[0]) {
                    best = i;
                }
            }
            best
        }
    }
}

/// A closed polyline starting and ending at `contour[start]`.
fn closed_from(contour: &[Point], start: usize, z: f64) -> Vec<[f64; 3]> {
    let n = contour.len();
    (0..=n).map(|k| contour[(start + k) % n]).map(|p| [p[0], p[1], z]).collect()
}

/// Per-object state carried from layer to layer.
#[derive(Debug, Clone, Default)]
pub struct ObjectState {
    pub last_seam: Option<Point>,
}

/// What [`order_layer`] needs from the settings.
#[derive(Debug, Clone, Copy)]
pub struct LayerOptions {
    pub seam: SeamPosition,
    pub width: f64,
    pub z: f64,
    pub height: f64,
}

/// Orders one object's walls and fill for a layer, from the head's position `pos`, choosing
/// seams. Inner walls first, then the outer wall, then fill, island by island (nearest first).
pub fn order_layer(geometry: &ObjectLayerGeometry, options: &LayerOptions, state: &mut ObjectState, pos: &mut Point) -> Vec<Path> {
    let mut paths = Vec::new();
    let mut remaining: Vec<usize> = (0..geometry.islands.len()).collect();
    while !remaining.is_empty() {
        // Nearest island by its outer wall's nearest vertex.
        let (slot, _) = remaining
            .iter()
            .enumerate()
            .map(|(slot, &i)| {
                let island = &geometry.islands[i].0;
                let d = island.loops.first().into_iter().flatten().flatten().map(|p| distance(*p, *pos)).fold(f64::INFINITY, f64::min);
                (slot, d)
            })
            .fold((0, f64::INFINITY), |best, c| if c.1 < best.1 { c } else { best });
        let (island, lines) = &geometry.islands[remaining.remove(slot)];
        for (k, wall) in island.loops.iter().enumerate().rev() {
            let feature = if k == 0 { Feature::OuterWall } else { Feature::InnerWall };
            let mut contours: Vec<&Contour> = wall.iter().collect();
            while !contours.is_empty() {
                let (slot, _) = contours
                    .iter()
                    .enumerate()
                    .map(|(slot, c)| (slot, c.iter().map(|p| distance(*p, *pos)).fold(f64::INFINITY, f64::min)))
                    .fold((0, f64::INFINITY), |best, c| if c.1 < best.1 { c } else { best });
                let contour = contours.remove(slot);
                let previous = state.last_seam;
                let start = seam_index(contour, options.seam, previous);
                if k == 0 && signed_area(contour) > 0.0 {
                    state.last_seam = Some(contour[start]);
                }
                let points = closed_from(contour, start, options.z);
                *pos = [points[0][0], points[0][1]];
                paths.push(Path { feature, points, width: options.width, height: options.height, flow_ramp: false });
            }
        }
        if !lines.is_empty() {
            let reverse = {
                let first = lines[0][0];
                let last = lines[lines.len() - 1][1];
                distance(last, *pos) < distance(first, *pos)
            };
            let ordered: Vec<[Point; 2]> = if reverse { lines.iter().rev().map(|l| [l[1], l[0]]).collect() } else { lines.clone() };
            for line in ordered {
                paths.push(Path {
                    feature: Feature::BottomSurface,
                    points: vec![[line[0][0], line[0][1], options.z], [line[1][0], line[1][1], options.z]],
                    width: options.width,
                    height: options.height,
                    flow_ramp: false,
                });
                *pos = line[1];
            }
        }
    }
    paths
}

/// Bottom fill lines for an island: rectilinear at ±45°, ends a quarter width into the walls.
pub fn bottom_fill(island: &Island, width: f64, layer_index: usize) -> Vec<[Point; 2]> {
    if island.inside.is_empty() {
        return Vec::new();
    }
    let area = inset(&island.inside, width / 4.0);
    let angle = if layer_index.is_multiple_of(2) { std::f64::consts::FRAC_PI_4 } else { -std::f64::consts::FRAC_PI_4 };
    fill::rectilinear(&area, width, angle)
}

/// One spiral loop (docs/vase.md): the largest island's outer wall, rising from `bottom` to
/// `top`. The first loop starts at the contour point nearest to `previous_end` (the caller
/// travels there); later loops start exactly at `previous_end`, so the spiral never travels,
/// and end at that nearest point. The first loop's flow ramps up. `None` if the layer is empty.
pub fn spiral_loop(geometry: &ObjectLayerGeometry, bottom: f64, top: f64, previous_end: Point, width: f64, first: bool) -> Option<Path> {
    let outer = geometry
        .islands
        .iter()
        .filter_map(|(island, _)| island.loops.first())
        .flatten()
        .filter(|c| signed_area(c) > 0.0)
        .max_by(|a, b| signed_area(a).total_cmp(&signed_area(b)))?;
    // The nearest point on the contour, inserted as the start.
    let n = outer.len();
    let (mut best_i, mut best_t, mut best_d) = (0, 0.0, f64::INFINITY);
    for i in 0..n {
        let (d, t) = segment_distance(previous_end, outer[i], outer[(i + 1) % n]);
        if d < best_d - 1e-12 {
            (best_i, best_t, best_d) = (i, t, d);
        }
    }
    let a = outer[best_i];
    let b = outer[(best_i + 1) % n];
    let start = [a[0] + best_t * (b[0] - a[0]), a[1] + best_t * (b[1] - a[1])];
    let mut ring: Vec<Point> = Vec::with_capacity(n + 3);
    ring.push(if first { start } else { previous_end });
    for k in 1..=n {
        let p = outer[(best_i + k) % n];
        if distance(p, *ring.last().unwrap()) > 1e-9 {
            ring.push(p);
        }
    }
    if distance(start, *ring.last().unwrap()) > 1e-9 {
        ring.push(start);
    } else {
        *ring.last_mut().unwrap() = start;
    }
    let total: f64 = ring.windows(2).map(|p| distance(p[0], p[1])).sum();
    if total <= 0.0 {
        return None;
    }
    let mut s = 0.0;
    let mut points = Vec::with_capacity(ring.len());
    points.push([ring[0][0], ring[0][1], bottom]);
    for pair in ring.windows(2) {
        s += distance(pair[0], pair[1]);
        let z = if s >= total { top } else { bottom + (s / total) * (top - bottom) };
        points.push([pair[1][0], pair[1][1], z]);
    }
    Some(Path { feature: Feature::OuterWall, points, width, height: top - bottom, flow_ramp: first })
}

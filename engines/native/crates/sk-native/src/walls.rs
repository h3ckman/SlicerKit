// SPDX-License-Identifier: AGPL-3.0-only
//! Fixed-width walls by insetting (docs/walls.md › Walls).

use i_overlay::mesh::float::outline::offset::OutlineOffset;
use i_overlay::mesh::float::style::{LineJoin, OutlineStyle};

use crate::geom::{Contour, Shape, Shapes, signed_area};
use crate::slice::MIN_AREA;

/// Shapes moved inwards by `distance` mm (outwards if negative).
pub fn inset(shapes: &Shapes, distance: f64) -> Shapes {
    if shapes.is_empty() {
        return Vec::new();
    }
    if distance == 0.0 {
        return shapes.clone();
    }
    let style = OutlineStyle::new(-distance).line_join(LineJoin::Miter(std::f64::consts::PI / 6.0));
    let mut out: Shapes = shapes.outline(&style);
    for shape in &mut out {
        shape.retain(|c| signed_area(c).abs() >= MIN_AREA);
    }
    out.retain(|s| !s.is_empty() && signed_area(&s[0]) > 0.0);
    out
}

/// The walls of one island (one shape of the layer).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Island {
    /// `loops[k]` are wall `k`'s contours (0 = outer); walls that vanish aren't listed.
    pub loops: Vec<Vec<Contour>>,
    /// What's left inside the innermost wall, for fill.
    pub inside: Shapes,
}

/// Walls for every island of a layer: `count` walls of `width` mm.
pub fn walls(shapes: &Shapes, count: usize, width: f64) -> Vec<Island> {
    shapes.iter().map(|shape| island(shape, count, width)).collect()
}

fn island(shape: &Shape, count: usize, width: f64) -> Island {
    let source = vec![shape.clone()];
    let mut island = Island::default();
    for k in 0..count {
        let wall = inset(&source, width / 2.0 + k as f64 * width);
        if wall.is_empty() {
            break;
        }
        island.loops.push(wall.into_iter().flatten().collect());
    }
    island.inside = if island.loops.len() == count { inset(&source, count as f64 * width) } else { Vec::new() };
    island
}

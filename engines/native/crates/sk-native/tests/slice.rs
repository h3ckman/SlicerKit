// SPDX-License-Identifier: AGPL-3.0-only
//! Layers and cross-sections (docs/slice.md › Invariants).

use proptest::prelude::*;
use sk_native::geom::{drop_collinear, shapes_area, signed_area};
use sk_native::mesh::Mesh;
use sk_native::{fixtures, layers, slice};

#[test]
fn layer_plan_follows_the_rule() {
    let plan = layers::plan(20.0, 0.3, 0.2);
    assert_eq!(plan[0].bottom, 0.0);
    assert!((plan[0].top - 0.3).abs() < 1e-12);
    assert!((plan[1].top - 0.5).abs() < 1e-12);
    // Cuts below 20: 0.15, then 0.4 + 0.2 k < 20 → k ≤ 97 → 99 layers.
    assert_eq!(plan.len(), 99);
    for pair in plan.windows(2) {
        assert!(pair[1].cut > pair[0].cut);
        assert!((pair[1].bottom - pair[0].top).abs() < 1e-12);
    }
    assert!(plan.iter().all(|l| l.cut > 0.0 && l.cut < 20.0));
    assert!(plan.last().unwrap().top <= 20.0 + 0.1 + 1e-9);
    assert!(layers::plan(0.0, 0.2, 0.2).is_empty());
}

#[test]
fn a_cube_is_a_square_on_every_layer() {
    let cube = fixtures::cube(20.0);
    for layer in layers::plan(20.0, 0.2, 0.2) {
        let s = slice::slice_at(&cube, layer.cut, 0.9);
        assert_eq!(s.shapes.len(), 1, "layer at {}", layer.cut);
        assert_eq!(s.shapes[0].len(), 1);
        assert!((shapes_area(&s.shapes) - 400.0).abs() < 1e-6);
        assert!(signed_area(&s.shapes[0][0]) > 0.0, "outer boundaries are counter-clockwise");
        assert_eq!(s.open_chains, 0);
    }
}

#[test]
fn flat_faces_cut_in_straight_lines() {
    // Each side of a 48-sided cylinder is two triangles; the cut crosses their shared diagonal, a
    // point on the side's straight line that the section drops, at every height.
    let cylinder = fixtures::cylinder(10.0, 20.0, 48);
    for cut in [0.1, 10.1, 19.7] {
        let s = slice::slice_at(&cylinder, cut, 0.9);
        assert_eq!(s.shapes[0][0].len(), 48, "cut at {cut}");
    }
    // Across the seam: the first point and the last both sit on a straight side.
    let square = [[1.0, 0.0], [2.0, 0.0], [2.0, 2.0], [0.0, 2.0], [0.0, 1.0], [0.0, 0.0]];
    assert_eq!(drop_collinear(&square, 1e-4), [[2.0, 0.0], [2.0, 2.0], [0.0, 2.0], [0.0, 0.0]]);
    let square = [[0.0, 1.0], [0.0, 0.0], [2.0, 0.0], [2.0, 2.0], [0.0, 2.0]];
    assert_eq!(drop_collinear(&square, 1e-4), [[0.0, 0.0], [2.0, 0.0], [2.0, 2.0], [0.0, 2.0]]);
    // A spike that doubles back isn't on the segment between its neighbours, so it stays.
    let spike = [[0.0, 0.0], [2.0, 0.0], [1.0, 0.0], [1.0, 1.0]];
    assert_eq!(drop_collinear(&spike, 1e-4).len(), 4);
}

#[test]
fn a_plane_through_vertices_still_closes() {
    // The cube's top and bottom faces lie exactly on z = 0 and z = 20; a cut through a vertex
    // ring must not produce open chains.
    let tube = fixtures::tube(10.0, 6.0, 10.0, 32);
    let s = slice::slice_at(&tube, 5.0, 0.9);
    assert_eq!(s.open_chains, 0);
    assert_eq!(s.shapes.len(), 1);
}

#[test]
fn a_tube_has_one_hole() {
    let (outer, inner, segments) = (15.0, 10.0, 128);
    let tube = fixtures::tube(outer, inner, 20.0, segments);
    let s = slice::slice_at(&tube, 7.3, 0.9);
    assert_eq!(s.shapes.len(), 1);
    assert_eq!(s.shapes[0].len(), 2);
    assert!(signed_area(&s.shapes[0][1]) < 0.0, "holes are clockwise");
    let polygon = |r: f64| 0.5 * segments as f64 * r * r * (2.0 * std::f64::consts::PI / segments as f64).sin();
    let expected = polygon(outer) - polygon(inner);
    assert!((shapes_area(&s.shapes) - expected).abs() < 1e-6);
}

#[test]
fn overlapping_bodies_merge() {
    let a = fixtures::cube(20.0);
    let b = fixtures::cube(20.0).translated([10.0, 0.0, 0.0]);
    let both = Mesh::merged(&[a, b]);
    let s = slice::slice_at(&both, 10.0, 0.9);
    assert_eq!(s.shapes.len(), 1);
    assert!((shapes_area(&s.shapes) - 600.0).abs() < 1e-6);
}

#[test]
fn separate_bodies_stay_separate() {
    let a = fixtures::cube(10.0);
    let b = fixtures::cube(10.0).translated([30.0, 0.0, 0.0]);
    let s = slice::slice_at(&Mesh::merged(&[a, b]), 5.0, 0.9);
    assert_eq!(s.shapes.len(), 2);
}

#[test]
fn an_open_mesh_reports_its_chains() {
    let mut cube = fixtures::cube(20.0);
    // Remove one side face (two triangles): every layer's loop is broken at one gap of 20 mm.
    cube.triangles.retain(|t| {
        let xs: Vec<f32> = t.iter().map(|&i| cube.vertices[i as usize][0]).collect();
        !xs.iter().all(|&x| x == 20.0)
    });
    let s = slice::slice_at(&cube, 10.0, 0.9);
    assert_eq!(s.open_chains, 1);
    assert!(s.shapes.is_empty(), "a 20 mm gap is too wide to close");
    // A gap narrower than the closing distance is closed.
    let closed = slice::slice_at(&cube, 10.0, 25.0);
    assert_eq!(closed.shapes.len(), 1);
}

#[test]
fn slices_approximate_the_volume() {
    let vase = fixtures::vase();
    let (min, max) = vase.bounds();
    let h = 0.1;
    let volume: f64 =
        layers::plan(max[2] - min[2], h, h).iter().map(|l| shapes_area(&slice::slice_at(&vase, l.cut, 0.9).shapes) * l.height).sum();
    assert!((volume - vase.volume()).abs() / vase.volume() < 0.01, "sliced {volume}, mesh {}", vase.volume());
}

proptest! {
    #[test]
    fn triangle_soup_never_panics(
        tris in prop::collection::vec(prop::array::uniform9(-10.0f32..10.0), 0..40),
        cut in -10.0f64..10.0,
    ) {
        let mut mesh = Mesh::default();
        for t in &tris {
            let base = mesh.vertices.len() as u32;
            mesh.vertices.push([t[0], t[1], t[2]]);
            mesh.vertices.push([t[3], t[4], t[5]]);
            mesh.vertices.push([t[6], t[7], t[8]]);
            mesh.triangles.push([base, base + 1, base + 2]);
        }
        let _ = slice::slice_at(&mesh, cut, 0.9);
    }

    #[test]
    fn boxes_slice_to_their_footprint(w in 1.0f64..80.0, d in 1.0f64..80.0, h in 1.0f64..50.0, frac in 0.01f64..0.99) {
        let mesh = fixtures::cuboid([w, d, h]);
        let s = slice::slice_at(&mesh, h * frac, 0.9);
        prop_assert!((shapes_area(&s.shapes) - w * d).abs() < 1e-6 * w * d + 1e-6);
    }
}

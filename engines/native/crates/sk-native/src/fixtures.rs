// SPDX-License-Identifier: AGPL-3.0-only
//! Reference models built in code, so tests and benchmarks don't depend on files: closed,
//! outward-facing meshes with their lowest point at z = 0.

use std::f64::consts::TAU;

use crate::mesh::Mesh;

/// A box from the origin to `size`.
pub fn cuboid(size: [f64; 3]) -> Mesh {
    let [x, y, z] = size.map(|c| c as f32);
    let vertices = vec![[0.0, 0.0, 0.0], [x, 0.0, 0.0], [x, y, 0.0], [0.0, y, 0.0], [0.0, 0.0, z], [x, 0.0, z], [x, y, z], [0.0, y, z]];
    // Bottom, top, front (y = 0), right (x = size), back, left: two triangles each.
    let triangles = vec![
        [0, 2, 1],
        [0, 3, 2],
        [4, 5, 6],
        [4, 6, 7],
        [0, 1, 5],
        [0, 5, 4],
        [1, 2, 6],
        [1, 6, 5],
        [2, 3, 7],
        [2, 7, 6],
        [3, 0, 4],
        [3, 4, 7],
    ];
    Mesh { vertices, triangles }
}

/// A cube with sides of `side` mm (the conformance kit's `cube_20mm` at 20).
pub fn cube(side: f64) -> Mesh {
    cuboid([side; 3])
}

/// A solid of revolution around the Z axis through (`cx`, `cy`): `rings` are (z, radius) from
/// bottom to top, closed with flat caps.
pub fn lathe(rings: &[(f64, f64)], segments: usize, center: [f64; 2]) -> Mesh {
    let mut mesh = Mesh::default();
    let n = segments as u32;
    for &(z, r) in rings {
        for i in 0..segments {
            let a = TAU * i as f64 / segments as f64;
            mesh.vertices.push([(center[0] + r * a.cos()) as f32, (center[1] + r * a.sin()) as f32, z as f32]);
        }
    }
    for k in 0..rings.len() as u32 - 1 {
        for i in 0..n {
            let (b0, b1) = (k * n + i, k * n + (i + 1) % n);
            let (t0, t1) = (b0 + n, b1 + n);
            mesh.triangles.push([b0, b1, t1]);
            mesh.triangles.push([b0, t1, t0]);
        }
    }
    let bottom = mesh.vertices.len() as u32;
    mesh.vertices.push([center[0] as f32, center[1] as f32, rings[0].0 as f32]);
    let top = bottom + 1;
    mesh.vertices.push([center[0] as f32, center[1] as f32, rings[rings.len() - 1].0 as f32]);
    let last = (rings.len() as u32 - 1) * n;
    for i in 0..n {
        mesh.triangles.push([bottom, (i + 1) % n, i]);
        mesh.triangles.push([top, last + i, last + (i + 1) % n]);
    }
    mesh
}

/// A cylinder standing on the bed, centred on (`radius`, `radius`).
pub fn cylinder(radius: f64, height: f64, segments: usize) -> Mesh {
    lathe(&[(0.0, radius), (height, radius)], segments, [radius, radius])
}

/// A tube (a cylinder with a coaxial hole through it), centred on (`outer`, `outer`).
pub fn tube(outer: f64, inner: f64, height: f64, segments: usize) -> Mesh {
    let mut mesh = Mesh::default();
    let n = segments as u32;
    let c = [outer, outer];
    for (z, r) in [(0.0, outer), (height, outer), (0.0, inner), (height, inner)] {
        for i in 0..segments {
            let a = TAU * i as f64 / segments as f64;
            mesh.vertices.push([(c[0] + r * a.cos()) as f32, (c[1] + r * a.sin()) as f32, z as f32]);
        }
    }
    let (ob, ot, ib, it) = (0, n, 2 * n, 3 * n);
    for i in 0..n {
        let j = (i + 1) % n;
        // Outer wall faces out, inner wall faces in (towards the axis).
        mesh.triangles.extend([[ob + i, ob + j, ot + j], [ob + i, ot + j, ot + i]]);
        mesh.triangles.extend([[ib + i, it + j, ib + j], [ib + i, it + i, it + j]]);
        // Bottom annulus faces down, top annulus faces up.
        mesh.triangles.extend([[ob + i, ib + j, ob + j], [ob + i, ib + i, ib + j]]);
        mesh.triangles.extend([[ot + i, ot + j, it + j], [ot + i, it + j, it + i]]);
    }
    mesh
}

/// The reference vase: 80 mm tall, a bulging profile 40–60 mm across, 96 segments.
pub fn vase() -> Mesh {
    let rings: Vec<(f64, f64)> = (0..=40)
        .map(|k| {
            let z = k as f64 * 2.0;
            let r = 20.0 + 10.0 * (std::f64::consts::PI * z / 80.0 * 0.9).sin();
            (z, r)
        })
        .collect();
    lathe(&rings, 96, [30.0, 30.0])
}

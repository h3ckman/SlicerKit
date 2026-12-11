// SPDX-License-Identifier: AGPL-3.0-only
//! Indexed triangle meshes in millimetres, Z up.

use std::collections::HashMap;

/// Vertices and counter-clockwise (seen from outside) triangles.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Mesh {
    pub vertices: Vec<[f32; 3]>,
    pub triangles: Vec<[u32; 3]>,
}

impl Mesh {
    /// (min, max) corners; zeros for an empty mesh.
    pub fn bounds(&self) -> ([f64; 3], [f64; 3]) {
        if self.vertices.is_empty() {
            return ([0.0; 3], [0.0; 3]);
        }
        let mut min = [f64::INFINITY; 3];
        let mut max = [f64::NEG_INFINITY; 3];
        for v in &self.vertices {
            for i in 0..3 {
                min[i] = min[i].min(v[i] as f64);
                max[i] = max[i].max(v[i] as f64);
            }
        }
        (min, max)
    }

    /// Signed volume (positive for a closed, outward-facing mesh), mm³.
    pub fn volume(&self) -> f64 {
        let v = |i: u32| {
            let p = self.vertices[i as usize];
            [p[0] as f64, p[1] as f64, p[2] as f64]
        };
        self.triangles
            .iter()
            .map(|t| {
                let (a, b, c) = (v(t[0]), v(t[1]), v(t[2]));
                (a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0]) + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6.0
            })
            .sum()
    }

    /// True when every edge is shared by exactly two triangles, once in each direction.
    pub fn is_closed(&self) -> bool {
        let mut directed: HashMap<(u32, u32), i32> = HashMap::with_capacity(self.triangles.len() * 3);
        for t in &self.triangles {
            for k in 0..3 {
                let (a, b) = (t[k], t[(k + 1) % 3]);
                *directed.entry((a, b)).or_default() += 1;
            }
        }
        !self.triangles.is_empty() && directed.iter().all(|(&(a, b), &n)| n == 1 && directed.get(&(b, a)) == Some(&1))
    }

    /// A copy moved by `offset`.
    pub fn translated(&self, offset: [f64; 3]) -> Mesh {
        let vertices = self
            .vertices
            .iter()
            .map(|v| [(v[0] as f64 + offset[0]) as f32, (v[1] as f64 + offset[1]) as f32, (v[2] as f64 + offset[2]) as f32])
            .collect();
        Mesh { vertices, triangles: self.triangles.clone() }
    }

    /// A copy transformed by a 4×4 affine matrix in column-major order (simd order, as in
    /// SlicerKit's job documents). A mirroring transform flips triangle order to stay outward.
    pub fn transformed(&self, m: &[f64; 16]) -> Mesh {
        let vertices = self
            .vertices
            .iter()
            .map(|v| {
                let (x, y, z) = (v[0] as f64, v[1] as f64, v[2] as f64);
                [
                    (m[0] * x + m[4] * y + m[8] * z + m[12]) as f32,
                    (m[1] * x + m[5] * y + m[9] * z + m[13]) as f32,
                    (m[2] * x + m[6] * y + m[10] * z + m[14]) as f32,
                ]
            })
            .collect();
        let det = m[0] * (m[5] * m[10] - m[9] * m[6]) - m[4] * (m[1] * m[10] - m[9] * m[2]) + m[8] * (m[1] * m[6] - m[5] * m[2]);
        let triangles = if det < 0.0 { self.triangles.iter().map(|t| [t[0], t[2], t[1]]).collect() } else { self.triangles.clone() };
        Mesh { vertices, triangles }
    }

    /// Several meshes as one (vertices aren't welded across them).
    pub fn merged(meshes: &[Mesh]) -> Mesh {
        let mut out = Mesh::default();
        for mesh in meshes {
            let base = out.vertices.len() as u32;
            out.vertices.extend_from_slice(&mesh.vertices);
            out.triangles.extend(mesh.triangles.iter().map(|t| [t[0] + base, t[1] + base, t[2] + base]));
        }
        out
    }

    /// Welds vertices with identical coordinates and drops degenerate triangles; returns how
    /// many triangles were dropped. Deterministic: vertices keep their first-seen order.
    pub fn weld(&mut self) -> usize {
        let key = |v: [f32; 3]| v.map(|c| if c == 0.0 { 0u32 } else { c.to_bits() });
        let mut index: HashMap<[u32; 3], u32> = HashMap::with_capacity(self.vertices.len() / 2);
        let mut remap = Vec::with_capacity(self.vertices.len());
        let mut vertices = Vec::with_capacity(self.vertices.len() / 2);
        for &v in &self.vertices {
            let next = vertices.len() as u32;
            let id = *index.entry(key(v)).or_insert_with(|| {
                vertices.push(v.map(|c| if c == 0.0 { 0.0 } else { c }));
                next
            });
            remap.push(id);
        }
        let before = self.triangles.len();
        self.triangles =
            self.triangles.iter().map(|t| t.map(|i| remap[i as usize])).filter(|t| t[0] != t[1] && t[1] != t[2] && t[0] != t[2]).collect();
        self.vertices = vertices;
        before - self.triangles.len()
    }
}

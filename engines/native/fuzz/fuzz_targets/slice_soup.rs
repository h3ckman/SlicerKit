// SPDX-License-Identifier: AGPL-3.0-only
//! Broken meshes: arbitrary triangle soups slice without panicking (docs/slice.md).
#![no_main]
use libfuzzer_sys::fuzz_target;
use sk_native::mesh::Mesh;

fuzz_target!(|data: &[u8]| {
    if data.len() < 4 {
        return;
    }
    let cut = f32::from_le_bytes([data[0], data[1], data[2], data[3]]);
    if !cut.is_finite() {
        return;
    }
    let mut mesh = Mesh::default();
    for chunk in data[4..].chunks_exact(36) {
        let base = mesh.vertices.len() as u32;
        for v in chunk.chunks_exact(12) {
            let c = |i: usize| f32::from_le_bytes([v[i], v[i + 1], v[i + 2], v[i + 3]]);
            let p = [c(0), c(4), c(8)];
            if p.iter().any(|x| !x.is_finite() || x.abs() > 1e6) {
                return;
            }
            mesh.vertices.push(p);
        }
        mesh.triangles.push([base, base + 1, base + 2]);
    }
    mesh.weld();
    let _ = sk_native::slice::slice_at(&mesh, cut as f64, 0.9);
});

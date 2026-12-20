// SPDX-License-Identifier: AGPL-3.0-only
//! STL import and export (docs/stl.md).

use std::fmt;

use crate::mesh::Mesh;

/// Why a file isn't a readable STL.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StlError(pub String);

impl fmt::Display for StlError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "unreadable STL: {}", self.0)
    }
}

impl std::error::Error for StlError {}

fn error<T>(message: impl Into<String>) -> Result<T, StlError> {
    Err(StlError(message.into()))
}

/// Reads a binary or ASCII STL into a welded mesh.
pub fn read(bytes: &[u8]) -> Result<Mesh, StlError> {
    let mut mesh = if is_binary(bytes) {
        read_binary(bytes)?
    } else if bytes.trim_ascii_start().starts_with(b"solid") {
        read_ascii(bytes)?
    } else if bytes.len() < 84 {
        return error("too short");
    } else {
        return error("the triangle count doesn't match the file size and it isn't ASCII");
    };
    if mesh.vertices.iter().flatten().any(|c| !c.is_finite()) {
        return error("a coordinate isn't a finite number");
    }
    mesh.weld();
    if mesh.triangles.is_empty() {
        return error("no triangles");
    }
    Ok(mesh)
}

fn is_binary(bytes: &[u8]) -> bool {
    if bytes.len() < 84 {
        return false;
    }
    let count = u32::from_le_bytes([bytes[80], bytes[81], bytes[82], bytes[83]]) as u64;
    bytes.len() as u64 == 84 + 50 * count
}

fn read_binary(bytes: &[u8]) -> Result<Mesh, StlError> {
    let count = (bytes.len() - 84) / 50;
    let mut mesh = Mesh { vertices: Vec::with_capacity(count * 3), triangles: Vec::with_capacity(count) };
    for record in bytes[84..].as_chunks::<50>().0 {
        let f = |o: usize| f32::from_le_bytes([record[o], record[o + 1], record[o + 2], record[o + 3]]);
        let base = mesh.vertices.len() as u32;
        for v in 0..3 {
            let o = 12 + v * 12;
            mesh.vertices.push([f(o), f(o + 4), f(o + 8)]);
        }
        mesh.triangles.push([base, base + 1, base + 2]);
    }
    Ok(mesh)
}

fn read_ascii(bytes: &[u8]) -> Result<Mesh, StlError> {
    let Ok(text) = std::str::from_utf8(bytes) else { return error("ASCII STL isn't valid UTF-8") };
    let mut mesh = Mesh::default();
    let mut pending: Vec<[f32; 3]> = Vec::with_capacity(3);
    let mut tokens = text.split_ascii_whitespace();
    while let Some(token) = tokens.next() {
        match token {
            "vertex" => {
                let mut v = [0.0f32; 3];
                for c in &mut v {
                    let Some(t) = tokens.next() else { return error("a vertex has fewer than three numbers") };
                    let Ok(value) = t.parse::<f32>() else { return error(format!("'{t}' isn't a number")) };
                    *c = value;
                }
                pending.push(v);
                if pending.len() > 3 {
                    return error("a facet has more than three vertices");
                }
            }
            "endloop" => {
                if pending.len() != 3 {
                    return error("a facet doesn't have three vertices");
                }
                let base = mesh.vertices.len() as u32;
                mesh.vertices.append(&mut pending);
                mesh.triangles.push([base, base + 1, base + 2]);
            }
            _ => {}
        }
    }
    if !pending.is_empty() {
        return error("the file ends inside a facet");
    }
    Ok(mesh)
}

fn normal(mesh: &Mesh, t: &[u32; 3]) -> [f32; 3] {
    let p = |i: u32| mesh.vertices[i as usize].map(f64::from);
    let (a, b, c) = (p(t[0]), p(t[1]), p(t[2]));
    let u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
    let v = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
    let n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
    let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
    if len > 0.0 { n.map(|c| (c / len) as f32) } else { [0.0; 3] }
}

/// Writes a binary STL.
pub fn write_binary(mesh: &Mesh) -> Vec<u8> {
    let mut out = Vec::with_capacity(84 + 50 * mesh.triangles.len());
    let mut header = [0u8; 80];
    let label = b"SlicerKit Native";
    header[..label.len()].copy_from_slice(label);
    out.extend_from_slice(&header);
    out.extend_from_slice(&(mesh.triangles.len() as u32).to_le_bytes());
    for t in &mesh.triangles {
        for c in normal(mesh, t) {
            out.extend_from_slice(&c.to_le_bytes());
        }
        for &i in t {
            for c in mesh.vertices[i as usize] {
                out.extend_from_slice(&c.to_le_bytes());
            }
        }
        out.extend_from_slice(&[0, 0]);
    }
    out
}

/// Writes an ASCII STL.
pub fn write_ascii(mesh: &Mesh, name: &str) -> String {
    use std::fmt::Write;
    let mut out = format!("solid {name}\n");
    for t in &mesh.triangles {
        let n = normal(mesh, t);
        let _ = writeln!(out, "  facet normal {} {} {}\n    outer loop", n[0], n[1], n[2]);
        for &i in t {
            let v = mesh.vertices[i as usize];
            let _ = writeln!(out, "      vertex {} {} {}", v[0], v[1], v[2]);
        }
        out.push_str("    endloop\n  endfacet\n");
    }
    let _ = writeln!(out, "endsolid {name}");
    out
}

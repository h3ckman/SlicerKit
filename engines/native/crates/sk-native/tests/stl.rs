// SPDX-License-Identifier: AGPL-3.0-only
//! Reading STL (docs/stl.md › Invariants).

use proptest::prelude::*;
use sk_native::fixtures;
use sk_native::stl;

#[test]
fn binary_and_ascii_give_the_same_mesh() {
    let cube = fixtures::cube(20.0);
    let binary = stl::read(&stl::write_binary(&cube)).unwrap();
    let ascii = stl::read(stl::write_ascii(&cube, "cube").as_bytes()).unwrap();
    assert_eq!(binary, ascii);
    assert_eq!(binary.triangles.len(), 12);
}

#[test]
fn welding_closes_a_cube() {
    let cube = stl::read(&stl::write_binary(&fixtures::cube(20.0))).unwrap();
    assert_eq!(cube.vertices.len(), 8);
    assert!(cube.is_closed());
    assert!((cube.volume() - 8000.0).abs() < 1e-6);
}

#[test]
fn a_binary_file_whose_header_says_solid_is_still_binary() {
    let mut bytes = stl::write_binary(&fixtures::cube(10.0));
    bytes[..5].copy_from_slice(b"solid");
    let mesh = stl::read(&bytes).unwrap();
    assert_eq!(mesh.triangles.len(), 12);
}

#[test]
fn degenerate_triangles_are_dropped() {
    let text = "solid t\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\n\
                facet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 0 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid t\n";
    let mesh = stl::read(text.as_bytes()).unwrap();
    assert_eq!(mesh.triangles.len(), 1);
}

#[test]
fn errors() {
    assert!(stl::read(b"").is_err());
    assert!(stl::read(b"solid x\nfacet normal 0 0 1\nouter loop\nvertex 0 0 nope\n").is_err());
    assert!(stl::read(b"solid empty\nendsolid empty\n").is_err());
    let mut bytes = stl::write_binary(&fixtures::cube(10.0));
    bytes.truncate(bytes.len() - 7);
    assert!(stl::read(&bytes).is_err());
    let mut nan = stl::write_binary(&fixtures::cube(10.0));
    nan[84 + 12..84 + 16].copy_from_slice(&f32::NAN.to_le_bytes());
    assert!(stl::read(&nan).is_err());
}

#[test]
fn fixtures_are_closed_and_outward() {
    for mesh in [fixtures::cube(20.0), fixtures::cylinder(10.0, 30.0, 48), fixtures::tube(15.0, 10.0, 20.0, 64), fixtures::vase()] {
        assert!(mesh.is_closed());
        assert!(mesh.volume() > 0.0);
    }
    let r: f64 = 10.0;
    let c = fixtures::cylinder(r, 30.0, 256);
    assert!((c.volume() - std::f64::consts::PI * r * r * 30.0).abs() / c.volume() < 0.001);
}

proptest! {
    #[test]
    fn arbitrary_bytes_never_panic(bytes in prop::collection::vec(any::<u8>(), 0..600)) {
        let _ = stl::read(&bytes);
    }

    #[test]
    fn arbitrary_ascii_never_panics(text in "(solid|facet|normal|outer|loop|vertex|endloop|endfacet|endsolid|[0-9.e+-]{1,6}| |\n){0,80}") {
        let _ = stl::read(text.as_bytes());
    }
}

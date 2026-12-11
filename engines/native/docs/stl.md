# Reading STL (2026-12-10)

**Sources:** 3D Systems, *StereoLithography Interface Specification* (1989), and its common
description (the "STL (file format)" article on Wikipedia): binary layout and ASCII grammar.

## Format
- **Binary:** an 80-byte header, a little-endian `u32` triangle count `n`, then `n` records of 50
  bytes: normal (3 × `f32`), three vertices (3 × 3 × `f32`), and a 2-byte attribute count.
  A file is binary when its length is exactly `84 + 50 n`.
- **ASCII:** `solid [name]`, then per facet `facet normal nx ny nz`, `outer loop`, three
  `vertex x y z`, `endloop`, `endfacet`, and finally `endsolid`. Some binary files start with the
  word `solid` in their header, so the length test above decides first; a file whose length doesn't
  match and which starts with `solid` is parsed as ASCII.
- The stored normal is ignored: the vertex order (counter-clockwise seen from outside) is the
  orientation every later stage uses.

## Indexed mesh
- Vertices are welded by exact bit pattern of their three `f32` coordinates (with `-0.0` read as
  `0.0`), in order of first appearance, so the result is deterministic and shared edges get shared
  vertex indices. Slicing relies on that to join segments without comparing floats.
- Degenerate triangles (two equal vertex indices after welding) are dropped and counted.
- Non-finite coordinates make the file unreadable.

## Errors
Unreadable when: shorter than 84 bytes and not ASCII; a binary count that doesn't match the length and
no valid ASCII body; a malformed number; no triangles left.

## Invariants (tests)
- A binary and an ASCII file of the same triangles give the same mesh.
- Welding: a closed cube (12 triangles) has 8 vertices; every edge is shared by exactly two triangles.
- The signed volume of a closed, outward-oriented mesh is positive (divergence theorem: the sum of
  `v0 · (v1 × v2) / 6` over triangles).
- Any byte string either parses or returns an error; never a panic (fuzzed).

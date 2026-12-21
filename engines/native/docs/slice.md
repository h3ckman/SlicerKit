# Layers and cross-sections (2026-12-10)

**Sources:** R. Minetto, N. Volpato, J. Stolfi, R. Gregori, M. da Silva, *An optimal algorithm for
3D triangle mesh slicing*, Computer-Aided Design 92 (2017); Y.-K. Choi, K.-W. Kwok, *A tolerant
slicing algorithm for layered manufacturing*, Rapid Prototyping Journal 8 (2002); the even-odd and
non-zero fill rules as defined in the SVG specification; `i_overlay`'s documentation for its
simplify operation.

## Layer heights
- Inputs: model height `H` (after placing the model on the bed, so its lowest point is `z = 0`),
  first layer height `h1`, layer height `h`.
- Layer 0 spans `[0, h1]`. Layer `i > 0` spans `[h1 + (i-1) h, h1 + i h]`.
- Each layer is cut at the middle of its span. A layer exists while its cut is below `H`; so the
  last layer's top may sit up to `h/2` above the model, as in common slicers' behaviour.
- Tops are computed as `h1 + i·h` (not by repeated addition) so they don't drift.

## Cutting one layer
For a plane `z = c`:
1. A vertex counts as **above** when `z ≥ c`, otherwise **below**. A vertex exactly on the plane is
   therefore above, so every triangle is either not cut or crossed by the plane on exactly two edges
   (this is the symbolic perturbation in Minetto et al.).
2. For a crossed edge `(a, b)` (one end above, one below), the crossing point is the linear
   interpolation at `t = (c - z_a) / (z_b - z_a)`. It's keyed by the edge's vertex pair (smaller
   index first), so both triangles that share the edge produce the same key.
3. Each crossed triangle gives one directed segment between its two crossing points. The direction is
   chosen so the solid lies on the **left** when the triangle's vertices are counter-clockwise seen
   from outside: walking the triangle's edges in order, the segment goes from the crossing on the edge
   that goes **above → below** to the crossing on the edge that goes **below → above** (its direction
   is `z × n` for the triangle's outward normal `n`). Seen from above, outer boundaries then come out
   counter-clockwise and holes clockwise.
4. Segments join into loops through the edge keys: each segment's end key is the next segment's start
   key. On a closed (manifold) mesh every chain closes. Chains that don't close (holes in the mesh)
   are closed by joining their ends when the gap is below 2 × the line width, and dropped otherwise,
   with a warning.
5. Points within 0.0001 mm of the segment between their neighbours are dropped: two triangles of
   one flat face cut in one straight line, so the cut has one point per side of the face, as the
   model's own outline does. Left in, such points make tiny edges (down to a few µm near a
   triangle's corner) that the offsetting turns into corner artefacts and that rounding to the
   G-code's 0.001 mm turns into steep Z steps in a spiral.
6. Loops are cleaned into **shapes** (one outer boundary and its holes) with a polygon union under
   the **non-zero** fill rule, so overlapping bodies in one STL merge and self-touching loops are
   resolved. Loops with an area below a minimum (0.01 mm²) are dropped.

## Invariants (tests)
- A 20 mm cube gives one square of area 400 mm² (± 1e-6) on every layer, with no holes.
- A tube (outer radius R, inner r) gives one shape with one hole; areas match `π(R² − r²)` within the
  tessellation error.
- Two overlapping cubes in one mesh give one merged shape.
- A 48-sided cylinder gives 48 points on every cut; collinear points across a contour's seam go too.
- Layer count for `H`, `h1`, `h` matches the rule above; cuts are strictly increasing, all inside
  `(0, H)`.
- Area of each layer's shapes, summed × layer heights, approximates the mesh volume (property, within
  a tolerance that shrinks with `h`).
- Slicing never panics on arbitrary triangle soups (property and fuzzing).

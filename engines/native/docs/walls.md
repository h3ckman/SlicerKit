# Walls, seams and bottom fill (2026-12-10)

**Sources:** polygon offsetting as described by X. Chen and S. McMains, *Polygon offsetting by
computing winding numbers*, ASME IDETC 2005, and `i_overlay`'s outline documentation; the Slic3r
manual's *Flow math* page (extrusion cross-section, as documentation of behaviour); scanline polygon
filling (J. Foley, A. van Dam et al., *Computer Graphics: Principles and Practice*, scan conversion
of polygons); behaviour of common slicers' "aligned" and "rear" seams as described in their user
documentation.

## Walls (fixed width)
- Inputs: a layer's shapes, wall count `n`, line width `w`.
- Wall `k` (0 = outer) is the boundary of the shapes inset by `w/2 + k·w`. Insetting uses a negative
  offset with mitred joins, so a square stays a square.
- Each resulting contour (outer boundaries and holes) is one closed extrusion loop at that offset. A
  shape that vanishes at an inset produces no further walls; a shape that splits produces loops for
  each part.
- The area left for infill (unused in N0 except for bottom fill) is the shapes inset by `n·w`.
- Loops are printed inner to outer within an island (inner walls first, then the outer wall), so the
  outer wall is laid against something on both sides.

## Seams
- The seam is the point where a closed loop starts and ends.
- **aligned** (default): the loop starts at its vertex nearest to the previous seam position of the
  same object (the first layer uses the rear rule).
- **rear:** the loop starts at its vertex with the largest `y`, ties broken by the smallest `x`.
- Loops are rotated to start at the seam vertex; the closing segment returns to it.

## Bottom fill (rectilinear, solid)
- Used for the first `bottom_layers` layers of each object (N0 has no region detection yet, so
  "bottom" means the first layers of the object, which is right for vases and boxes).
- The fill lines' centres end `n·w + w/4` inside the outline (n walls), so each line overlaps the
  innermost wall by a quarter of a width and bonds to it.
- Lines run at 45° on even layers and −45° on odd layers, spaced `w` apart. For each scanline, its
  crossings with every contour are sorted; inside spans are the pairs (1st–2nd, 3rd–4th, …) under
  the even-odd rule. Spans shorter than `w` are dropped.
- Lines are joined in zigzag order: scanlines are visited in order, alternating direction, so travel
  between lines is short.

## Extrusion amount
- Cross-section of a line of width `w` and height `h`: a rectangle with semicircular ends,
  `A = (w − h)·h + π (h/2)²` (Slic3r manual, *Flow math*).
- Filament length for a segment of length `L`: `E = A·L / (π (d/2)²) × flow`, where `d` is the
  filament diameter and `flow` the filament's extrusion multiplier.

## Invariants (tests)
- Walls stay inside their layer's shapes (every wall vertex is inside or within 1e-6 of the outline).
- The outer wall of a 20 mm square with `w = 0.45` is a 19.55 mm square.
- Wall `k` is `w` away from wall `k − 1` (distance between parallel sides).
- A shape narrower than `2·(w/2)` produces no wall.
- Every fill line lies inside the fill area; no two lines of one layer overlap; spacing is `w`.
- Seam selection is deterministic and picks a vertex of the loop.

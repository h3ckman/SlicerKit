# Spiral vase (2026-12-10)

**Sources:** user documentation of the mode in common slicers (Prusa Knowledge Base, *Spiral vase*;
OrcaSlicer wiki, *Spiral vase*) and the G-code they produce: after a few solid bottom layers, the
object is printed as a single outer wall whose height rises continuously, so there's no layer seam.

## Behaviour
- Requires exactly one object. A layer with more than one island keeps the largest by area and
  warns (`vase_islands`), as a vase has one outline per height.
- Layers `0 … bottom_layers − 1`: printed normally with **one** wall (the outer wall) and solid
  bottom fill (`walls.md`).
- From layer `bottom_layers` on, each layer is one loop: the outer boundary inset by `w/2`. Holes are
  ignored (a vase has no inner walls).
- **Continuous Z:** along a loop of total length `P`, a point at cumulative length `s` gets
  `z = z_prev_top + (s / P)·h`, where `z_prev_top` is the previous layer's top. So each loop ends
  exactly at its layer's top, where the next loop starts.
- **Start point:** the first spiral loop starts at the point of its polygon nearest to where the
  bottom layers ended (projected onto the nearest segment), reached by a travel move. Every later
  loop starts exactly where the previous loop ended and ends at its own polygon's point nearest to
  that start, so the first segment bridges the small change between layers and the spiral never
  travels. Loops keep their counter-clockwise direction.
- **Flow:** the first spiral loop sits on a flat solid layer, so its extrusion ramps from 0 to full
  height along its length (`E` scaled by `s / P`, written in pieces of at most 0.5 mm so the ramp is
  smooth and no piece is a long, thin extrusion); later loops extrude the full layer height.
- No retraction and no travel between spiral loops. The last loop ends at the top of the last layer.
- Cooling and speed: the outer wall speed throughout (N0 has no minimum layer time).

## Invariants (tests)
- In the G-code, `Z` never decreases after the spiral starts, and increases on every extruding move
  of a spiral loop (except where a loop has zero length).
- There are no travel moves and no retractions between the first and last spiral moves.
- Each spiral loop ends at its layer's top `z` (within 1e-6).
- A cylinder vase has `bottom_layers` layers with fill, then one loop per layer.

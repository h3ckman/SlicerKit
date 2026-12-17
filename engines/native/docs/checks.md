# Sanity checks on G-code (2026-12-10)

**Sources:** the safety net in [`docs/engines/native.md`](../../../docs/engines/native.md) › *The
safety net* (the G-code guard's rules), the RepRap wiki's *G-code* page, and firmware behaviour
documented by Klipper (`min_extrude_temp`, `max_extrude_cross_section`) and Marlin (cold-extrusion
prevention, `EXTRUDE_MINTEMP`).

These run on **any** slicer's G-code (ours, Orca's), so they live in `sk-gcode`, apart from the
engine. They're the first rules of the guard that will move into GCodeKit (MPL-2.0, Swift); this
crate's copyright is ours, so moving them is a rewrite in Swift from this page, not a port.

## Machine limits (inputs)
Bed width and depth (origin at 0,0), maximum print height, nozzle diameter, filament diameter,
maximum XY and Z speeds, maximum nozzle and bed temperatures, minimum extrusion temperature
(default 170 °C).

## Rules
| Rule | Fails when |
|---|---|
| `well_formed` | A G0/G1/G92/M104/M109/M140/M190 parameter isn't a finite number, or a word letter is missing its number |
| `homes_first` | A G0/G1 move comes before the first `G28` |
| `inside_bed` | Any move ends outside `[0, W] × [0, D]`, or `Z` outside `[0, H]` (± 0.01 mm) |
| `heats_before_extruding` | An extruding move comes before an `M109` (or `TEMPERATURE_WAIT SENSOR=extruder`) to a target at or above the minimum extrusion temperature; or the bed target was set above 0 and never waited for (`M190`) before it |
| `temperatures_in_range` | A nozzle target above the maximum nozzle temperature, a bed target above the maximum bed temperature, or a negative target |
| `extrusion_in_range` | An XY extruding move's implied cross-section `ΔE · π(d/2)² / L` is above `4 × nozzle²` (error), or (for moves longer than 1 mm) above 0 but below `0.01 mm²` (warning: under-extrusion, which spiral ramp-ins do on purpose) |
| `speeds_in_range` | An extruding move with a feed rate of 0 (error); an XY move faster than the maximum XY speed, or a move whose Z component is faster than the maximum Z speed (warnings) |
| `no_move_below_layer` | An extruding move more than 0.01 mm below the highest Z extruded so far, outside the start sequence (before the first `;LAYER_CHANGE`) |
| `complete_end` | After the last extruding move, the nozzle and bed heaters aren't both set to 0 |

Each violation names the rule, its severity, the line number (1-based) and a short message. Checks
stop collecting after 100 violations per rule.

**Severity.** Under-extrusion and speeds above the machine's limits are **warnings**. For speeds, firmware clamps every move to its
own limits, and slicers rely on that (OrcaSlicer asks for Z moves at travel speed, for example), so
they aren't a reason to block a file. Everything else is an **error**. A file *passes* (what the guard
needs) when it has no errors; our own engine's output must be *clean*: no violations at all.

## Invariants (tests)
- Each rule has a minimal failing example and a passing one.
- Our engine's G-code passes every rule for the vase and the cube shell, on Klipper and Marlin
  (golden tests), and for random valid settings (property tests).
- The checker never panics on arbitrary text (property test, fuzzing hook).

# Specs for our own engine

Every algorithm in `engines/native` is written here in words, with its sources, **before** its code
(the clean-room line in [`docs/engines/native.md`](../../../docs/engines/native.md) › *License*). Code is
written from these pages; tests are written from their *Invariants* sections first.

Allowed sources: papers, documentation, format specifications, how slicers behave, and the G-code they
produce. Not allowed: OrcaSlicer, PrusaSlicer, Bambu Studio, CuraEngine or Slic3r source code open
beside the file being written, pasted, translated or ported.

| Page | Stage | Crate |
|---|---|---|
| [`stl.md`](stl.md) | Reading STL files into an indexed mesh | `sk-native` (`stl`, `mesh`) |
| [`slice.md`](slice.md) | Layer heights, cross-sections, loops into shapes | `sk-native` (`layers`, `slice`) |
| [`walls.md`](walls.md) | Walls by offsetting, seams, bottom solid fill | `sk-native` (`walls`, `fill`, `plan`) |
| [`vase.md`](vase.md) | Spiral vase mode | `sk-native` (`plan`) |
| [`gcode.md`](gcode.md) | Extrusion amounts, Klipper and Marlin G-code, start and end | `sk-native` (`gcode`) |
| [`estimate.md`](estimate.md) | Print time and filament | `sk-gcode` (`motion`) |
| [`checks.md`](checks.md) | Sanity checks on any G-code (the guard's first rules) | `sk-gcode` (`check`) |
| [`bench.md`](bench.md) | Benchmark results, one JSON file per run | `sk-native-cli` |
| [`settings.md`](settings.md) | The engine's settings and profile files | `sk-native` (`settings`, `profiles`) |

Each page carries the date it was written; a change in behaviour updates the page first.

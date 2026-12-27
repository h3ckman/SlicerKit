# Golden cases for PrusaSlicer's engine

_The engine's results against PrusaSlicer's own app, and against its own last ones ([#132](https://github.com/h3ckman/SlicerKit/issues/132))._

[`cases.json`](cases.json) lists the cases. `PrusaGoldenTests` slices each once and checks it twice, wherever `SlicerKitPrusaTests` runs with the engine: `swift test` on a Mac, and `xcodebuild test` in the simulator.

- **Against PrusaSlicer's app:** the same release as the engine's core, sliced from the same STL files with the same profiles. [`desktop/`](desktop/) has what its files measure: layers, height, footprint, filament for each feature, the app's own time estimate, and every setting that it wrote into the file. The tolerances are `GoldenComparison`'s own: filament within 1%, time within 3%, settings exactly.
- **Against the recorded results** (`recorded` in `cases.json`): filament within 0.2% and time within 1%, so a change in what the engine slices fails until someone records it, and the diff shows what moved.

The cases use the nozzle a CORE One is sold with (0.4 mm high flow), the only one that the app's command line can pick for it, and the Ender-3 Pro, whose profiles the app loads from a folder. The models are `ConformanceFixture.extended`'s (MPL-2.0, generated).

## What may differ from the app
As recorded with 3.0.0-beta1, everything else matches in all twelve cases.

| What | Why |
|---|---|
| `binary_gcode`, `post_process`, `thumbnails`, `gcode_label_objects` | The engine sets them for itself: plain text, no scripts, and pictures and object labels as the job asks for them (`shim/job.cpp`) |
| `extruder_colour` | The color that the app gives a filament on its screen. It changes nothing in the print |
| Where several objects stand (`four-cubes`) | The app's arranging needs a file (`printer_gantries/geometries.json`) that 3.0.0-beta1 doesn't ship to the core. The engine puts the objects in rows from the middle of the bed |

## Recording
With PrusaSlicer in `/Applications` (`PrusaSlicer-3.0.0-beta1.app`) and the engine built (`engines/prusa/scripts/build-engine.sh`):
```bash
swift run conformance-fixtures --extended .build/prusa-golden/fixtures
engines/prusa/scripts/golden/desktop-slice.py .build/prusa-golden/fixtures .build/prusa-golden/desktop
engines/prusa/scripts/golden/baselines.sh --record --desktop .build/prusa-golden/desktop
```
The first two are for a new PrusaSlicer release or a new case; without them, `baselines.sh --record` records only the engine's own results. The app gets a data folder of its own, so your settings stay as they are. Commit what changes with the change that moved it.

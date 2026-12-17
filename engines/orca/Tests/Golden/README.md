# Golden cases and recorded baselines

_The Orca engine's golden tests ([#42](https://github.com/h3ckman/SlicerKit/issues/42), [#77](https://github.com/h3ckman/SlicerKit/issues/77)). CI: [`docs/guides/ci.md`](../../../../docs/guides/ci.md) › `orca-golden.yml`._

[`baselines.json`](baselines.json) lists the golden cases and what the engine gave for each when they were last recorded. Two checks use it:

- **Against the desktop app** (`OrcaGoldenTests`, `orca-golden.yml`): each case sliced on the iOS Simulator must match the desktop OrcaSlicer of the same release, sliced from the same STL with the same profiles (`scripts/golden/desktop-slice.sh`). That catches the phone and the desktop drifting apart, but not both moving together after an Orca or core bump.
- **Against the recorded numbers** (`OrcaBaselineTests`): each case's layers, height, filament (Orca's own totals, mm and g), Orca's time estimate and the settings listed in `settings` must stay within `tolerances` of the recorded ones (layers and settings exactly). It runs wherever `SlicerKitOrcaTests` runs with the engine: every Engine build, the golden workflow, the Release workflow, and `xcodebuild test` on a Mac. So any change in what the engine slices fails until someone re-records, and the re-recorded file's diff shows exactly what moved.

## The cases
Every case is a model from `ConformanceFixture.extended` (MPL-2.0, generated in `Sources/SlicerKitConformance/Fixtures.swift`; no model files), sliced on the Creality Ender-3 Pro with a 0.4 mm nozzle on a textured PEI plate:

| Case | Model | Profile | Why |
|---|---|---|---|
| `cube_20mm`, `d20_30mm`, `cylinder_20x30mm`, `plate_4x_cube_10mm` | the conformance kit's standard four | 0.20 mm Standard, Generic PLA | walls, slopes, curves, several objects |
| `mini_32mm` | a 32 mm figure turned like a chess piece, with robe folds | 0.12 mm Fine, Generic PLA | small detail at fine layers |
| `vase_twisted_128` | the 90 mm twisted vase, 128 steps around, sent as a triangle soup | 0.20 mm Standard in spiral vase mode, Generic PLA | the vase that sliced empty before 0.2.0 ([#66](https://github.com/h3ckman/SlicerKit/issues/66)) |
| `knurl_25x20mm` | a cylinder knurled with 40 crossing ridges 0.6 mm deep | 0.20 mm Standard, Generic PLA | fine surface texture |
| `wave_spring_36mm` | a closed band 0.8 mm thick that waves in and out six times | 0.20 mm Standard, Generic TPU | a thin part that flexes |

A case's `overrides` are process settings: the engine gets them as overrides, and `desktop-slice.sh` writes them into the desktop's copy of the process preset. `input: soup` hands the engine the mesh in memory as a triangle soup, the way many apps' importers give it; the desktop always reads the STL. To add a case, add its model to `ConformanceFixture.extended`, add it here without `expected`, and record.

## Re-recording
```bash
engines/orca/scripts/golden/baselines.sh --record
```
slices every case on an iPhone simulator with the engine `Package.swift` takes (a local `engines/orca/build/OrcaEngineCore.xcframework`, or the binary `engine.lock.json` names) and rewrites each case's `expected` and `recorded_with`. Without `--record` it only checks. Commit the new file in the same PR as the change that moved it: an engine, core or Orca bump, a shim change, or a new case. The golden workflow's `golden-report` artifact and the Engine build's `baselines` artifact also hold the measured file (`baselines.json`) and what moved beyond the tolerances (`baselines-diff.md`), so a PR can take them from CI.

The Orca core watch (`orca-release-watch.yml`) records the baselines on the new core every time; when they move beyond the tolerances it commits the new file to its PR, adds the changes to the PR's description, and leaves the PR for a person instead of merging it.

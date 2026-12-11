# Benchmarks: one JSON result per run (2026-12-10)

**Source:** Forge D-41 (*measure from day one, on every platform, against every slicer*): each run
records engine and version, model, profile, platform and device, time per stage, peak memory,
binary size and the G-code measurements; results are plain data files a static dashboard reads
later (SQLite or DuckDB can query them).

## Running
```bash
sk-native bench model.stl --profile profiles/ender3pro-klipper.json --profile profiles/vase-0.2.json \
  --profile profiles/pla.json --results bench/results [--repeat 3] [--compare-orca]
```
- Slices the model `--repeat` times (default 3) and records the fastest run's timings, with every
  run's total time.
- Writes `<results>/<UTC timestamp>-<engine>-<model>-<profile hash 8>.json`.
- `--compare-orca` (or `--orca <path>`) also slices the same model and settings with OrcaSlicer's
  CLI when it's installed (`/Applications/OrcaSlicer.app` on macOS, or `orca-slicer` on the
  `PATH`), measures its G-code with the same code, and writes a second result. Our settings are
  mapped to Orca's keys in `sk-native-cli/src/orca.rs`; a setting with no Orca equivalent is listed
  under `orca.unmapped`. If Orca isn't found or fails, the result says so (`status`) and the run
  continues.

## Result (schema `sk-bench/1`)
| Field | What |
|---|---|
| `schema` | `"sk-bench/1"` |
| `timestamp` | UTC, RFC 3339 |
| `status` | `ok`, `failed` (with `error`), or `skipped` |
| `engine` | `{id, name, version, revision}` (revision: git commit when known) |
| `model` | `{file, sha256, triangles, size_mm: [x, y, z], volume_mm3}` |
| `profile` | `{files, sha256 (of the resolved settings), settings}` (the common settings used) |
| `platform` | `{os, os_version, arch}` |
| `device` | `{model, cpu, cores, memory_bytes}` |
| `timing` | `{wall_ms, runs_ms: [...], stages_ms: {load, slice, walls, fill, gcode}}` (stage times are summed across threads; Orca reports only `wall_ms`) |
| `peak_memory_bytes` | Peak resident memory of the slicing process (our CLI's own; Orca's child process) |
| `binary_size_bytes` | Size of the engine binary that ran (our CLI; Orca's executable) |
| `gcode` | Measurements from `sk-gcode`: `{bytes, lines, layers, moves, extrude_moves, travel_moves, retractions, extrude_mm, travel_mm, filament_mm, filament_g, estimated_time_s, bounds, features}` |
| `estimate` | The engine's own estimate: `{duration_s, filament_mm, filament_g}` |
| `checks` | `{passed, violations: [{rule, line, message}]}` from `checks.md` |
| `orca` | Only on Orca results: `{executable, settings_files, unmapped}` |

`estimated_time_s` in `gcode` is computed by our time model from the file itself, so both engines'
G-code are timed the same way; `estimate` is what each engine wrote in its own file.

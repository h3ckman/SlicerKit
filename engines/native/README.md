# Our own slicing engine (`engines/native`)

_Milestone **N0** (2026-12-10, [h3ckman/SlicerKit#7](https://github.com/h3ckman/SlicerKit/issues/7)): walls-only and spiral vase prints, Klipper and Marlin G-code, through SlicerKit's ABI on macOS. Not a SlicerKit product yet. The plan: [`docs/native-engine.md`](../../docs/native-engine.md) (SK-29, Forge D-32)._

## Licence and contributions: different from the rest of SlicerKit
- **Licence: AGPL-3.0, or a commercial licence from the Forge project** ([`LICENSE`](LICENSE); Alex, 2026-12-10). Open-source apps and services can use it under the AGPL. Closed apps, printer makers and anyone who can't meet the AGPL need a commercial licence. This is stricter than the rest of SlicerKit (MPL-2.0) on purpose.
- **Contributions: the Forge CLA, not the DCO.** Unlike every other folder in this repo, outside contributions here need the Forge CLA ([`CLA.md` in h3ckman/forge](https://github.com/h3ckman/forge/blob/main/CLA.md)): a licence grant, no assignment. It's what makes the commercial licence possible: the Forge project holds the rights to offer the engine under other terms (to a printer company, or in Forge's own App Store and paid builds), and to change the licence of future versions without moving the code. Versions already released stay under the licence they were released with.
- **Clean-room:** never copy, translate or port AGPL code into this folder (OrcaSlicer, PrusaSlicer, Bambu Studio, CuraEngine, Slic3r). Papers, documentation, behaviour, profiles as facts and G-code output are fine ([`docs/native-engine.md`](../../docs/native-engine.md) › *The line*). Every algorithm is written down in words with its sources first, in [`docs/`](docs/README.md).
- **Dependencies stay permissive** (MIT, Apache-2.0, BSD, Zlib, Boost), so the commercial licence stays possible: [`NOTICE.md`](NOTICE.md).
- Every source file starts with `// SPDX-License-Identifier: AGPL-3.0-only` (with the commercial option stated in this README and the LICENSE notice).

## Layout
| Path | What |
|---|---|
| `crates/sk-native` | The engine library: STL, layers, cross-sections, walls, bottom fill, spiral vase, G-code writer, settings and profiles, the pipeline |
| `crates/sk-gcode` | Reads any slicer's G-code: measurements, the time model, and the sanity checks that became GCodeKit's guard rules |
| `crates/sk-native-cli` | `sk-native`: `slice`, `bench`, `check`, `measure`, `fixture`, `settings` |
| `crates/sk-native-ffi` | `abi/sk_engine.h` for SlicerKit: a `cdylib`/`staticlib` exporting only `sk_native_engine`; `include/sk_native_engine.h` |
| `profiles/` | Our profile files (Ender-3 Pro on Klipper and Marlin, shell and vase processes, PLA and PETG) |
| `docs/` | One spec per stage, written before its code |
| `bench/results/` | Benchmark results, one JSON file per run (schema `sk-bench/1`, [`docs/bench.md`](docs/bench.md)) |
| `fuzz/` | `cargo-fuzz` targets: STL import, slicing broken meshes, checking arbitrary G-code |
| `scripts/` | `abi-smoke.sh` (C against the real header), `coverage.sh` (the coverage gates) |

## Commands
Rust 1.100.1 from rustup, which reads it from `rust-toolchain.toml` (with clippy, rustfmt and llvm-tools); Homebrew's Rust isn't supported (forge D-55). `scripts/coverage.sh` needs cargo-llvm-cov 0.9.4 (`cargo install cargo-llvm-cov --locked --version 0.9.4`).
```bash
cargo test --workspace                                   # every test
cargo build --release                                    # target/release/sk-native and libsk_native_engine.{dylib,a}
target/release/sk-native slice fixture:vase -p profiles/creality-ender3pro-klipper.json \
  -p profiles/process-0.20mm-vase.json -p profiles/filament-generic-pla.json -o vase.gcode --check
target/release/sk-native bench fixture:cube_20mm -p … --results bench/results --compare-orca
scripts/abi-smoke.sh                                     # the C ABI against abi/sk_engine.h
scripts/coverage.sh                                      # needs cargo-llvm-cov
```
SlicerKit's Swift API drives the library through `Tests/SlicerKitTests/ExternalEngineTests.swift` (the environment variables are in that file); CI runs it on macOS (`.github/workflows/apple.yml`, job `native`: on dispatch, weekly and in releases).

## What N0 does and doesn't
- **Does:** STL (binary and ASCII) and in-memory meshes; layers at a fixed height; walls by insetting; solid bottom layers; walls-only and spiral vase; aligned and rear seams; retraction and z-hop; Klipper (`EXCLUDE_OBJECT`, `SET_PRINT_STATS_INFO`) and Marlin (`M486`) G-code with a heat-home-prime start and a complete end; time from a kinematic model and filament from the file itself; cancel and progress; layers in parallel with bounded memory, G-code streamed.
- **Doesn't yet** (it says so with `SK_ERR_UNSUPPORTED`, so SlicerKit can fall back to Orca): sparse infill, top layers, per-object settings, copies, supports, skirt and brim, thumbnails, 3MF. Those are N1 and later.
- **Not yet built:** iOS, Android and WebAssembly packages (iOS needs rustup's `aarch64-apple-ios` targets).

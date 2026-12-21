# Benchmarks

Measured numbers per engine, device, and fixture. Each entry names the build (Debug or Release),
the device or simulator, and the date. Regressions over 20% block a release until explained
(`on-device.md`).

## G-code preview (GCodeKit + GCodeKitUI)

_2026-12-10, [#13](https://github.com/h3ckman/SlicerKit/issues/13): Release build of the sample's Preview Benchmark, iPhone 18 Pro simulator (iOS 27.2) on an M-series Mac. Plates repeat a 28 mm mini (OrcaSlicer 2.5.3, 0.20 mm, tree supports, Ender-3 Pro) on the bed, layer by layer. The simulator draws with the Mac's GPU, caps at 60 Hz, and reports no GPU timestamps: frame times are intervals between frames. Device runs are pending._

| Plate | Moves | G-code | Parse | First frame (Metal) | Metal GPU buffers | Scrub, median / p95 | Orbit, all layers, median / p95 | RealityKit `LowLevelMesh` (spike) |
|---|---|---|---|---|---|---|---|---|
| 1 mini (bundled) | 86 k | 2.4 MB | not run | not run | 2.4 MB (computed) | smooth by hand | not run | not run |
| 16 minis | 1.28 M | 51 MB | 174 ms | 100 ms | 34 MB | 16.7 / 19.1 ms | 16.7 / 20.1 ms | 525 MB, built in 269 ms; scrub 16.7 / 17.3 ms |
| 60 minis | 4.79 M | 192 MB | 972 ms | 618 ms | 128 MB | 18.3 / 41.2 ms | 38.0 / 48.1 ms | 1.92 GB, built in 1.1 s; scrub 18.1 / 50.1 ms |

- Parsing on the Mac itself (`swift test -c release`): 37 MB of OrcaSlicer output for ten copies at 0.12 mm (1.28 M moves) in 0.21 s.
- The document took about 74 bytes per move in these runs, because the parser reserved columns for the file size. It now trims them after parsing; expect about 40 bytes per move.
- With every layer of the 60-mini plate in view, orbiting is vertex-bound: 4.8 M beads of 10 vertices. If devices confirm it, simpler beads or culling while orbiting are the levers.

### Metal and wgpu on the same machine (SK-32)

_2026-12-11, [#40](https://github.com/h3ckman/SlicerKit/issues/40): `PreviewBenchmarkTests` (Release, `SK_PREVIEW_BENCHMARK=16`) on GitHub's macOS runner (Apple Paravirtual device, Metal), in CI's `gpu.yml` (now `apple.yml`'s `gpu` job). The plate is the sample's 16-mini plate. Offscreen at 1800×1800 with 4× MSAA; every frame is waited for, so a frame's time is its CPU and GPU time together, not a display interval. Two runs; the scoreboard keeps each one._

| Renderer | First frame | GPU buffers | Scrub, median / p95 | Orbit, all layers, median / p95 |
|---|---|---|---|---|
| Metal (SK-31) | 250 ms; 241 ms | 35 MB | 11.9 / 21.9 ms; 12.2 / 24.3 ms | 24.1 / 26.1 ms; 23.3 / 25.0 ms |
| wgpu 26.0.1 (shader bounds checks on; off) | 167 ms; 188 ms | 35 MB | 18.3 / 27.5 ms; 19.6 / 35.1 ms | 28.7 / 37.1 ms; 29.1 / 38.0 ms |
| Metal, 2026-12-11, [#52](https://github.com/h3ckman/SlicerKit/issues/52) | 410 ms | 35 MB | 12.7 / 22.9 ms | 23.4 / 25.9 ms |
| ViewportKit's G-code layer (wgpu 26.0.1, shared pass), same run | 347 ms | 35 MB | 19.8 / 33.0 ms | 29.9 / 36.2 ms |

- The pictures are identical (GCodeKitUITests' parity snapshots, mean difference 0.00/255), and stay so with ViewportKit's G-code layer drawing into its shared pass (#52: six frames, 0 pixels off).
- Moving into ViewportKit's renderer kept the same shape: wgpu's first frame is faster, memory is equal, and scrub and orbit are about 6–7 ms a frame slower.
- On this virtual GPU wgpu isn't "no worse" per frame. On an iPhone 18 Pro at 120 Hz Alex saw no difference (2026-12-11), so wgpu became the default (SK-32). The gap is near-constant per frame; part of it is wgpu-hal's Metal fence wait (1 ms sleeps), which only this offscreen measurement pays.
- Sampo3D 0.4.0's renderer (wgpu 31, Rust 1.100.1; [#97](https://github.com/h3ckman/SlicerKit/issues/97)), built from source, on an M3 Max laptop rather than CI (2026-12-20; 16 minis, 1,276,928 moves): Metal first frame 67.0 ms, scrub 3.6 / 6.5 ms, orbit 6.6 / 7.1 ms; wgpu 67.1 ms, 3.7 / 6.6 ms, 6.9 / 7.5 ms (median / p95), 35 MB each, parity snapshots identical.
- Not run yet: the sample's Preview Benchmark with both renderers on the iPhone 18 Pro simulator and on devices (it now measures Metal, then wgpu, when the app links the XCFramework).

## Our own engine against OrcaSlicer (N0)

_2026-12-10, [#7](https://github.com/h3ckman/SlicerKit/issues/7): `sk-native bench --compare-orca` on an M3 Max (macOS 26.6), Release build, best of five; OrcaSlicer 2.5.3's CLI on the same model and settings (its time includes starting the app). Ender-3 Pro on Klipper, 0.20 mm, PLA. Raw results: `engines/native/bench/results/`._

| Plate | Ours: wall time, peak memory | OrcaSlicer: wall time, peak memory | Filament, ours / Orca | Time from the G-code, ours / Orca |
|---|---|---|---|---|
| `cube_20mm`, 2 walls | 1.8 ms, 5.5 MB | 463 ms, 64 MB | 531 / 531 mm | 335 / 647 s |
| `cylinder_20x30mm`, 2 walls | 32 ms, 8.2 MB | 303 ms, 90 MB | 623 / 623 mm | 385 / 758 s |
| 80 mm vase, spiral | 56 ms, 9.6 MB | 261 ms, 105 MB | 2,550 / 2,588 mm | 1,902 / 3,122 s |

Binaries: our engine library 1.2 MB (CLI 1.3 MB); OrcaSlicer's executable 344 MB. Times from the G-code are our time model applied to each file; on Orca's own files it agrees with Orca's estimate within 2%.

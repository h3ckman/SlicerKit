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

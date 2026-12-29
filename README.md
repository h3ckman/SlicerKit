# SlicerKit

Slice 3D models into G-code on iPhone and iPad: on device, private, with real slicer engines behind one Swift API.

How SlicerKit fits with the Thingforge app and our OrcaSlicer fork: [Thingforge in one page](https://github.com/h3ckman/forge/blob/main/docs/summary.md).

## The big picture, kept focused
SlicerKit aims to be *the* way Apple-platform apps slice, and later Android and the web too. That's a big goal, so it moves in gated steps and each one ships something usable:

1. **0.1.0: one engine, done properly.** OrcaSlicer on iPhone, iPad and Mac, Apple-style API, tests, docs, sample app, and a public scoreboard of each engine's results.
2. **0.8.0: a second engine.** PrusaSlicer, as a beta, so apps can offer a choice. Next for it: a slice on a real iPhone or iPad, and a print.
3. **Right after 0.1.0: more reach.** The same engines for Android (an AAR with a Kotlin API on Maven Central) and the web (WebAssembly with a JS/TS API on npm); our fork publishes the raw cores ([`docs/engines.md`](docs/engines.md) › *Packaging per platform*).
4. **Our own engine,** written from scratch in Rust, AGPL-3.0 or a commercial licence ([`docs/native-engine.md`](docs/native-engine.md)): starting now, in parallel; the default engine for supported plates as soon as its everyday milestone lands, with OrcaSlicer as the fallback.

Anything not on that path waits.

## How it fits together
```mermaid
flowchart LR
  APP["Your app"] --> SK["SlicerKit<br/>Swift API (MPL-2.0)"]
  APP --> ORCA["SlicerKitOrca<br/>engines/orca (AGPL)"]
  APP -.-> PRUSA["SlicerKitPrusa<br/>engines/prusa (AGPL)"]
  ORCA --> SK
  PRUSA --> SK
  SK --> ABI["Engine ABI<br/>abi/sk_engine.h"]
  ORCA --> OBIN["OrcaSlicer engine<br/>prebuilt binary"]
  PRUSA --> PBIN["PrusaSlicer engine<br/>prebuilt binary"]
```
Engines plug in like drivers: each one implements the same small C interface, and your app picks which to link. In the UI, people just see "slicers". The interface and each engine's adapter are the same on every platform; Apple platforms come first, and Android and the web follow right after 0.1.0. The OrcaSlicer engine is built from a prebuilt Orca core that our fork, [h3ckman/OrcaCore](https://github.com/h3ckman/OrcaCore), publishes per platform (iOS so far); apps get it ready-made in SlicerKit's releases.

**Use as much or as little as you want:** link one engine or several, use `GCodeKit` alone to parse and preview G-code from any slicer, or skip the UI products and draw your own.

```swift
import SlicerKit
import SlicerKitOrca

let engine = OrcaSlicerEngine()
let library = try await engine.bundledProfiles
let printer = try library.printer(named: "Creality Ender-3 Pro")
let configuration = SlicingSession.Configuration(
    printer: printer,
    process: try library.process(named: "0.12mm Fine", for: printer),
    filament: try library.filament(named: "Generic PLA", for: printer))
let file = try await SlicingSession.slice(plate, with: engine, configuration: configuration, to: outputURL)
print(file.estimate.duration, file.layerCount)
```

## Products
| Product | Engine | License | Status |
|---|---|---|---|
| `SlicerKit`, `GCodeKit`, `GCodeKitUI` | None (API, G-code parsing and preview) | MPL-2.0 | Working: `GCodeKitUI`'s `GCodePreview` since 2026-12-10 (the wgpu renderer by default since 2026-12-11, Metal as the fallback; from Sampo3D, a declared dependency since 0.3.0, at 0.11.0 since 0.6.0) |
| `SlicerKitOrca` | OrcaSlicer 2.5.x | AGPL-3.0 | Released, since 0.1.0 (2026-12-11) |
| `SlicerKitPrusa` | PrusaSlicer 3.0.0-beta1 | AGPL-3.0 | Released as a beta, since 0.8.0 (2026-12-29): tested on the simulator and the Mac; nobody has sliced with it on an iPhone or an iPad yet, or printed from it |
| `SlicerKitNative` | Our own, in Rust | AGPL-3.0 or commercial | Starting now; default for supported plates from N1, with a G-code guard and Orca as fallback; contributions take the CLA |

Apps take on the license of the engines they link. The core contains no engine code. License files: [`LICENSE`](LICENSE) (MPL-2.0) at the root, and `LICENSE` (AGPL-3.0) in each engine folder. Each engine binary carries its third-party notices ([`engines/orca/NOTICE.md`](engines/orca/NOTICE.md), [`engines/prusa/NOTICE.md`](engines/prusa/NOTICE.md)); apps pass them on, and `SlicerKitOrcaLicenses.notices()` and `SlicerKitPrusaLicenses.notices()` give an app each one with its text, offline. MPL-2.0 lets any app use the core and GCodeKit, closed apps included; changes to these files are shared back.

## Repo layout
| Path | What |
|---|---|
| `abi/` | The engine interface every engine implements |
| `engines/orca/`, `engines/prusa/` | One folder per engine: lock file, C++ shim, build scripts |
| `docs/` | All documentation ([start here](docs/README.md)) |
| `.github/workflows/` | Four files: `ci.yml` (Linux checks on pull requests), `apple.yml` (every Mac job and the engine builds), `release.yml`, `weekly.yml` (maintenance, the weekly Mac run, the release watch) |

## Where to go next
- **New here:** [`docs/README.md`](docs/README.md), the map of every doc.
- **The design:** [`docs/design/overview.md`](docs/design/overview.md) and [`docs/design/api.md`](docs/design/api.md) (API) and [`docs/engines.md`](docs/engines.md) (engines, adding one).
- **What's next:** [`docs/roadmap.md`](docs/roadmap.md).
- **Building the Orca engine:** `engines/orca/scripts/build-engine.sh` ([`docs/engines/orca-build-notes.md`](docs/engines/orca-build-notes.md)). The first build takes about 25 minutes; later ones, seconds to minutes.
- **The rules:** [`CONVENTIONS.md`](CONVENTIONS.md). **Coding agents:** [`AGENTS.md`](AGENTS.md); Claude Code runs `/kickoff`.

## Used by
[Thingforge](https://thingforge.app) ("Thingforge: Make It Real"), an iPhone and iPad 3D-printing studio that slices on the device with SlicerKit ([h3ckman/forge-ios](https://github.com/h3ckman/forge-ios)). SlicerKit is a library for any app and is never sold (forge D-38).

## Upstream
An independent project, not affiliated with or endorsed by OrcaSlicer or Prusa Research. The engines are built from [OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer) (through our fork [h3ckman/OrcaCore](https://github.com/h3ckman/OrcaCore), which adds a core-only build per platform and offers it upstream) and [PrusaSlicer](https://github.com/prusa3d/PrusaSlicer) (through our fork [h3ckman/PrusaCore](https://github.com/h3ckman/PrusaCore)), both AGPL-3.0.

## Contributing
Issues and pull requests are welcome; commits take a DCO sign-off (`git commit -s`). See [`CONTRIBUTING.md`](CONTRIBUTING.md).

# SlicerKit

Slice 3D models into G-code on iPhone and iPad: on device, private, with real slicer engines behind one Swift API.

> **Status (2026-12-10): working, not yet released.** The Swift API, GCodeKit, and the OrcaSlicer 2.5.3 engine slice on the iPhone Simulator (all tests pass); CI builds and publishes releases, the first of which is next. First release (0.1.0) = this API + the OrcaSlicer engine. How SlicerKit fits with the Forge app and our OrcaSlicer fork: [Forge in one page](https://github.com/h3ckman/forge/blob/main/docs/summary.md).

## The big picture, kept focused
SlicerKit aims to be *the* way Apple-platform apps slice, and later Android and the web too. That's a big goal, so it moves in gated steps and each one ships something usable:

1. **0.1.0: one engine, done properly.** OrcaSlicer on iPhone and iPad, Apple-style API, tests, docs, sample app.
2. **0.2: a second engine.** PrusaSlicer, so apps can offer a choice.
3. **Right after 0.1.0: more reach.** The same engines for macOS (SwiftPM), Android (an AAR with a Kotlin API on Maven Central) and the web (WebAssembly with a JS/TS API on npm); our fork publishes the raw cores ([`docs/engines.md`](docs/engines.md) › *Packaging per platform*).
4. **Exploratory: our own engine** in Swift ([`docs/native-engine.md`](docs/native-engine.md)), only if a spike says it's worth it.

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
| `SlicerKit`, `GCodeKit`, `GCodeKitUI` | None (API, G-code parsing and preview) | MPL-2.0 | `SlicerKit` and `GCodeKit` working; `GCodeKitUI` planned |
| `SlicerKitOrca` | OrcaSlicer 2.5.x | AGPL-3.0 | Working on the simulator; first release next |
| `SlicerKitPrusa` | PrusaSlicer 2.9.x | AGPL-3.0 | Planned: second |
| `SlicerKitNative` | Our own, in Swift | MPL-2.0 | Exploratory |

Apps take on the license of the engines they link. The core contains no engine code. License files: [`LICENSE`](LICENSE) (MPL-2.0) at the root, and `LICENSE` (AGPL-3.0) in each engine folder. Each engine binary carries its third-party notices ([`engines/orca/NOTICE.md`](engines/orca/NOTICE.md)); apps pass them on. MPL-2.0 lets any app use the core and GCodeKit, closed apps included; changes to these files are shared back.

## Repo layout
| Path | What |
|---|---|
| `abi/` | The engine interface every engine implements |
| `engines/orca/`, `engines/prusa/` | One folder per engine: lock file, C++ shim, build scripts |
| `docs/` | All documentation ([start here](docs/README.md)) |
| `.github/workflows/` | One build and one release watch per engine |

## Where to go next
- **New here:** [`docs/README.md`](docs/README.md), the map of every doc.
- **The design:** [`docs/design.md`](docs/design.md) (API) and [`docs/engines.md`](docs/engines.md) (engines, adding one).
- **What's next:** [`docs/roadmap.md`](docs/roadmap.md).
- **Building the Orca engine:** `engines/orca/scripts/build-engine.sh` ([`docs/orca-build-notes.md`](docs/orca-build-notes.md)). The first build takes about 25 minutes; later ones, seconds to minutes.
- **Coding agents:** [`AGENTS.md`](AGENTS.md); Claude Code runs `/kickoff`.

## Upstream
An independent project, not affiliated with or endorsed by OrcaSlicer or Prusa Research. The engines are built from [OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer) and [PrusaSlicer](https://github.com/prusa3d/PrusaSlicer) (AGPL-3.0), through our forks that add iOS builds.

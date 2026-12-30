# SlicerKit roadmap

Covers the core (SlicerKit) and the official engines (SlicerKitOrca, SlicerKitPrusa); each task says which repo it lands in. Sizes: **S** ≈ an evening · **M** ≈ a few sessions · **L** ≈ a multi-week effort. Tick boxes as work lands; add tasks you discover.

**Gates.** **G1** = SlicerKit 0.1.0 with SlicerKitOrca published on GitHub (SK-26); Forge's Phase 2b waits on it. **G2** = the SlicerKit release that adds SlicerKitPrusa (0.2.0 went to ABI 1.1); Forge's slicer picker and cross-engine Compare waited on it. Passed 2026-12-29 with 0.8.0.

## M0: Build it at all (= Forge spike S7) (M)
Two tracks that run in parallel: the engine build takes hours, and the core doesn't need it.

**Track A, SlicerKitOrca: day one, start the first local build.** It runs for hours (Boost alone is 20–40 minutes per slice), so kick it off before anything else.
- [x] From `engines/orca`: `scripts/build-core.sh --slice ios-simulator` (then `--slice ios`) (2026-12-10). Fold every fix the scripts need back into `scripts/`
- [x] `LICENSE` files (2026-12-09): MPL-2.0 at the root, AGPL-3.0 in each engine folder; SPDX lines in the ABI header and the Orca scripts and shim
- [ ] Repo hygiene on `github.com/h3ckman/SlicerKit`: gitleaks pre-commit hook + CI check, OrcaSlicer's `.clang-format`/`.clang-tidy` for `shim/`, `CONTRIBUTING.md` (DCO)
- [x] First light on 2.4.2 (2026-12-10: simulator slice 69 MB merged, [#4](https://github.com/h3ckman/SlicerKit/issues/4); device slice and XCFramework 41.7 MB zipped: [#9](https://github.com/h3ckman/SlicerKit/issues/9)): both slices build; `scripts/package-xcframework.sh` produces `build/OrcaEngineCore.xcframework` (static for now); record the zipped size ([h3ckman/SlicerKit#4](https://github.com/h3ckman/SlicerKit/issues/4))
- [x] Minimal shim in `shim/` (2026-12-10; a cube slices on the simulator through `scripts/smoke/`) implementing the ABI subset needed to slice: `info_json`, `create`, `load_profiles`, `resolve_profiles`, `job_create`, `job_run` with progress, `job_cancel`, `job_result_json`, `last_error` (`docs/engines/orca-build-notes.md` › *Using libslic3r*) ([h3ckman/SlicerKit#5](https://github.com/h3ckman/SlicerKit/issues/5))
- [ ] Slice `cube_20mm.stl` from a Swift test through SlicerKit's `NativeEngine` (local packages) (done 2026-12-10 on the simulator: 0.27 s through `SlicingSession.slice`, [h3ckman/SlicerKit#10](https://github.com/h3ckman/SlicerKit/issues/10)); measure time and peak memory for the cube and a 0.12 mm mini on the iPhone 18 Pro; start SlicerKit's `docs/benchmarks.md`
- [x] **Port to 2.5.3 in the fork** (2026-12-10, [h3ckman/OrcaCore#1](https://github.com/h3ckman/OrcaCore/issues/1)) (SK-21, `engines/orca-fork.md`): `h3ckman/OrcaCore`, branch `core/v2.5.3`, topics 1–5 as commits plus Orca's own CMake iOS mode (`deps/` and main `CMakeLists.txt`, `build_core.sh`); lock file CGAL 6.2.1, Assimp 5.4.3; compare with the script build (libraries, symbols, a cube slice) ([h3ckman/OrcaCore#1](https://github.com/h3ckman/OrcaCore/issues/1))
- [x] Fork CI: Orca's own workflows disabled in the fork (2026-12-10); `.github/workflows/core.yml` publishes a prebuilt Orca core, one archive per platform (iOS so far), on a `core-v<version>-r<n>` tag, so the engine build only compiles the shim (first run: `core-v2.5.3-r1`)
- [x] `engines/orca` builds from the fork's commit (2026-12-10, [#11](https://github.com/h3ckman/SlicerKit/issues/11)): the lock file records fork, branch, commit; `shim/CMakeLists.txt` includes the fork's build and makes the dynamic framework; `scripts/build-engine.sh`; the Engine build workflow and the release flow follow; step scripts and `patches/` deleted
- [ ] Compare the G-code with desktop OrcaSlicer 2.5.3 using the same profiles; note differences
- [x] `NOTICE.md` from what's linked (2026-12-10): the framework carries `LICENSE`, `NOTICE.md` and `Licenses/` (every dependency's licence files from the OrcaCore package, plus `engines/orca/licenses/` for libraries that keep their licence in their sources)
- [ ] Check the binary's symbols for required-reason APIs; `PrivacyInfo.xcprivacy`
- [ ] Turn on CI: the engine build (`apple.yml`, `-f engines=orca`) on a branch, then a release that builds and attaches the engine; enable the release watch (`weekly.yml`) (`docs/ci.md`)

**Track B, SlicerKit core (no engine needed):**
- [ ] Create `~/Development/SlicerKit` from the seed; public repo (license per SK-20), gitleaks, `CONTRIBUTING.md`, `SECURITY.md`, code of conduct
- [x] `Package.swift` with `SlicerKitABI` (the header), `SlicerKit`, `GCodeKit`, and `SKTestEngine`, a small MPL-2.0 C engine that implements the ABI and writes deterministic fake G-code ([h3ckman/SlicerKit#6](https://github.com/h3ckman/SlicerKit/issues/6))
- [ ] JSON Schemas for the ABI documents in `abi/schemas/`; decoding them in Swift
- [ ] `NativeEngine` + `SlicingSession` skeleton (engine thread, outputs, progress, cancel) passing tests against the test engine
- [ ] CI: `swift build` + `swift test` on Linux and on an iOS Simulator for every PR

**Exit:** a cube sliced on the iPhone from Swift with OrcaSlicer 2.5.3 through the ABI; SlicerKit's tests green on Linux and the simulator; a CI run that produces a draft engine release; numbers in the issues.

## M1: 0.1.0 → gate G1 (M/L)
Goal: releases Forge and other apps can depend on.
- [x] **0.0.1 first** (released 2026-12-11, then 0.0.2): today's API and the OrcaSlicer 2.5.3 engine through the whole release chain (OrcaCore `core-v2.5.3-r1` → engine release → `release.yml` tag), so Forge builds on releases (h3ckman/forge-ios#6). Not announced; 0.1.0 is the launch (Forge D-43)
- [x] **SlicerKit:** the API per `design/api.md` and `conventions/kit.md`: `SlicingEngine`, `EngineDescriptor`, `availability`, `SlicingSession` (`process(requests:)`, `outputs`, `progress`, `estimate()`, `cancel()`, one-call `slice`), `Plate` (files and in-memory meshes), `GCodeFile` (`Transferable`), profile hashes, `CommonSetting`, `SettingsSchema`, `Configuration.carried(to:)`, `SlicingSession.Error` (2026-12-10, [#19](https://github.com/h3ckman/SlicerKit/issues/19); per-object overrides wait for an engine that supports them)
- [x] **SlicerKit:** engine on its own thread; cancellation from `cancel()` and task cancellation; memory-pressure cancel; thread cap; signposts per stage; `Logger` subsystem; `Localizable.xcstrings` for errors and stage names (2026-12-10, [#19](https://github.com/h3ckman/SlicerKit/issues/19))
- [x] **SlicerKit:** `SlicerKitConformance` complete (`engines.md`), passing against the test engine (2026-12-10, [#19](https://github.com/h3ckman/SlicerKit/issues/19))
- [ ] **GCodeKit** (MPL-2.0, from scratch): streaming parse, layers, moves by feature, Orca/PrusaSlicer/Cura dialects and metadata; **GCodeKitUI**: `GCodePreview`
  - [x] Header-only metadata (`GCodeDocument.metadata(contentsOf:)`, head and tail only) and embedded thumbnails (PNG/JPG/QOI) ([h3ckman/SlicerKit#8](https://github.com/h3ckman/SlicerKit/issues/8))
  - [x] Streaming byte-level parse, compact columns (~40 bytes per move), features mapped across Orca/Bambu/Prusa/Cura, layer markers, widths, arcs, fan and tools (2026-12-10, [#13](https://github.com/h3ckman/SlicerKit/issues/13))
  - [x] **GCodeKitUI `GCodePreview`** on Metal (SK-31): beads, color modes and overridable palette, layer and move scrubbing without rebuilding buffers, Forge's camera conventions, VoiceOver (2026-12-10, [#13](https://github.com/h3ckman/SlicerKit/issues/13))
  - [x] The renderer on wgpu (SK-32, forge D-53): one Rust crate for Apple, Android and the web, behind a flag in GCodeKitUI, with parity snapshots and same-machine benchmarks in CI (2026-12-11, [#40](https://github.com/h3ckman/SlicerKit/issues/40))
  - [ ] Preview benchmark on real devices (iPhone 15 Pro floor, an M-series iPad) for both renderers; then SK-32 decides which is the default and SK-31 is superseded. Seams, retractions, a one-layer mode, time per layer and feature
  - [ ] G10/G11 firmware retraction; temperature and layer-time colorings
  - [x] G-code guard (`GCodeGuard`): an engine-neutral check before sending, eleven rules with stable identifiers (bed and build volume, below the layer, temperatures, heating before extruding, extrusion, speeds, accelerations, homing, a complete end, truncation, malformed numbers); streams 100 MB in under a second; passes on Orca 2.5.3 output (2026-12-10, [#20](https://github.com/h3ckman/SlicerKit/issues/20))
- [ ] **SlicerKitOrca:** the full shim (schema export from Orca's option registry with the common-setting mapping, catalog, validation, estimate, in-memory meshes, statistics, warnings); conformance passing — schema, validation, estimate and conformance in [#25](https://github.com/h3ckman/SlicerKit/pull/25), released with engine binary r2; OBJ and 3MF input and thumbnails drawn on the CPU (2026-12-11, [#44](https://github.com/h3ckman/SlicerKit/issues/44)), in engine binary r4 (SlicerKit 0.1.1); Orca's slicing errors with their detail (ABI 1.1) and triangle-soup meshes (2026-12-12, [#66](https://github.com/h3ckman/SlicerKit/issues/66)), in r5 (SlicerKit 0.2.0)
- [x] **SlicerKitOrca:** package the engine as a **dynamic framework** exporting only `sk_orca_engine` (SK-22; recipe in `docs/engines/orca-build-notes.md`); verify with `nm` that nothing else is exported
- [ ] **SlicerKitOrca:** bundled Creality profile subset (export script following `inherits`); golden tests (cube, d20, mini, decimated scan × 0.20/0.12) with the normalization rules; `scripts/ci/golden.sh` so CI runs them
  - [x] Golden tests (2026-12-11, [#42](https://github.com/h3ckman/SlicerKit/issues/42)): the golden tests (then `orca-golden.yml`, now `apple.yml`'s `golden` job) slice the conformance fixtures (cube, cylinder, d20, a four-part plate) with the desktop OrcaSlicer 2.5.3 AppImage on Linux and with the engine on the iOS Simulator, and `GoldenComparison` compares layers, height, footprint, filament by feature, time estimate and shared settings; all four match. Recorded baselines and four more generated models (a 0.12 mm mini, a spiral vase as a triangle soup, a knurled cylinder, a TPU wave spring), all matching the desktop app (2026-12-13, [#77](https://github.com/h3ckman/SlicerKit/issues/77)); a decimated scan and the option-set drift ([#47](https://github.com/h3ckman/SlicerKit/issues/47)) to come
- [ ] macOS slices for both packages (the next platform after iOS: cheap, for Apple developers and Forge's Mac helper, Forge D-40; the core archive is [h3ckman/OrcaCore#5](https://github.com/h3ckman/OrcaCore/issues/5)); `swift test` on the Mac. Deferred (2026-12-11): the engine now builds on OrcaCore's published core (`core-v2.5.3-r2`, [h3ckman/OrcaCore#3](https://github.com/h3ckman/OrcaCore/issues/3)), but that core has no macOS archive yet (OrcaCore#5); without one, a macOS slice would build Orca's core from source, another 1.5 hours of Mac runner on every engine build
- [ ] C ABI tests in Catch2 on the Mac for the shim (desktop libslic3r), also under AddressSanitizer/UBSan; malformed-input cases
- [ ] Sample project *Slicing models on iPhone and iPad*: import → engine and profiles → slice (progress, cancel, background) → stats → `GCodePreview` → share; iPhone and iPad layouts; Benchmark screen
  - [x] Slices (2026-12-10, [#21](https://github.com/h3ckman/SlicerKit/issues/21)): import, profiles, common settings, estimate, slice with progress and cancel, stats, preview, share; `beginBackgroundTask` (BGContinuedProcessingTask next). Not yet tried on a simulator; Benchmark screen kept
  - [x] Started (2026-12-10, [#13](https://github.com/h3ckman/SlicerKit/issues/13)): `Examples/SlicingModels` opens G-code (a bundled Orca 2.5.3 file or Files) in `GCodePreview` on iPhone and iPad, with a preview benchmark screen; CI builds it
- [x] DocC for SlicerKit and SlicerKitOrca, published on GitHub Pages: landing pages, *Getting Started with SlicerKit*, *Choosing an engine*, *Choosing profiles*, *Common settings and engine settings*, *Previewing G-code*, *Keeping memory in check*, *Slicing in the background*, *SlicerKit updates* (2026-12-10, [#21](https://github.com/h3ckman/SlicerKit/issues/21): SlicerKit, GCodeKit, GCodeKitUI, SlicerKitConformance; Pages needs its source set to GitHub Actions once; SlicerKitOrca with *Slicing with OrcaSlicer* on 2026-12-11)
- [ ] Sign the XCFramework (self-signed for now; fingerprint in the README)
- [ ] **Public scoreboard** (Forge D-41): CI publishes each release's conformance and golden results per engine and version (the same fixtures, normalised G-code statistics, time and filament against the desktop CLI of the same version) as a static page built from the test output, in this repo; slice time and peak memory per device class follow once real devices run the fixtures. Part of the G1 launch (Forge D-43) and the native engine's oracle
  - [x] First page (2026-12-10, [#22](https://github.com/h3ckman/SlicerKit/issues/22)): one JSON report per run on the `scoreboard-data` branch (test engine on Linux and macOS, each engine build, the native bench), a static page and CSV/JSON built with the docs. Golden comparisons against the desktop CLI and device runs to come
- [ ] **G1, with Alex's OK:** first engine release from CI (`engine-orca-2.5.3-r1`) published; `CHANGELOG.md`s; tags SlicerKit `0.1.0` and SlicerKitOrca `0.1.0`; the sample builds from the published packages in a clean checkout; optionally list both on the Swift Package Index
  - [x] Released 2026-12-11: SlicerKit `0.1.0`, then `0.1.1` (the legend fix and engine binary r4, `engine-orca-2.5.3-r4`, built on the published core). Left: the sample from the published packages in a clean checkout; the Swift Package Index

**Exit (G1):** a fresh Xcode project adds SlicerKit and SlicerKitOrca from GitHub and slices an STL on the iPhone and the iPad.

## Right after G1: more reach (Forge D-40)
M2 (the second engine) and M4 (Android and WebAssembly packages) start right after G1 and run in parallel; macOS is in M1. Also:
- [ ] **`sk_engine.h` as a published spec:** versioned text (CC BY 4.0; the header itself stays MPL-2.0), the JSON Schemas of its documents (`abi/schemas/`), and `SlicerKitConformance` as the test any engine passes
- [ ] With Alex's OK: invite the other mobile Orca ports (OrcaPad, Orca Slicer Mobile, SliceBeam) to build on the ABI or the packages instead of keeping private bridges

## Our own profile library (planned, [`engines/profiles.md`](engines/profiles.md), Forge D-44)
Alongside M1–M2; never blocks a release.
- [ ] P0: mapping tables Orca ↔ PrusaSlicer ↔ Cura ↔ common settings, generated from each engine's own definitions and reviewed
- [ ] P0b: settings → G-code study: our reference models, a runner for each engine's CLI, GCodeKit measurements, one-setting sweeps, community-shared working profiles with outcomes; the first settings dictionary and open dataset
- [ ] P1: materials, starting from `fdm_materials` (CC0) merged with Orca and Prusa filament values
- [ ] P2: machines from all three sources, merged with provenance; our own start/end templates per firmware
- [ ] P3: quality and intent presets of our own, checked by test prints and the scoreboard
- [ ] P4: exporters to Orca and PrusaSlicer, then our engine's format
- [ ] Lawyer review of the sourcing (facts, the EU database right) before the library ships

## M2: The second engine, and what Forge's slice screen needs → gate G2 (M/L)
- [ ] **SlicerKitPrusa:** create `engines/prusa` from the `engines/orca` template (`engines.md` › *Adding an engine*); on PrusaSlicer 3.0's core (3.0.0-beta1 first), which the fork [PrusaCore](https://github.com/h3ckman/PrusaCore) builds and publishes the way OrcaCore does Orca's ([the plan](https://github.com/h3ckman/forge/blob/main/docs/plans/prusacore.md), [#132](https://github.com/h3ckman/SlicerKit/issues/132)); first light on device and simulator
  - [x] The fork, the core's release and the engine on the simulator and the Mac (2026-12-27, [`engines/prusa-build-notes.md`](engines/prusa-build-notes.md), [#154](https://github.com/h3ckman/SlicerKit/pull/154))
  - [ ] A slice on a real device, and a print
- [ ] **SlicerKitPrusa:** shim (schema from PrusaSlicer's option registry, its YAML profiles, plain-text G-code with object labels for Klipper), conformance, golden tests against the PrusaSlicer CLI of the same version, dynamic framework exporting only `sk_prusa_engine`, CI
  - [x] Shim, conformance, golden tests and framework (2026-12-27, [#154](https://github.com/h3ckman/SlicerKit/pull/154))
  - [x] GitHub's jobs work from one list of engines ([`ci.md`](ci.md), [#159](https://github.com/h3ckman/SlicerKit/issues/159))
  - [ ] A first run of those jobs on GitHub, with the Prusa engine built there
- [ ] **Two engines in one app:** the sample links both; slicing alternately with each works; `nm` shows only the two entry symbols; record the app-size cost
  - [x] The sample links both engines and slices with each in turn (2026-12-29, [#177](https://github.com/h3ckman/SlicerKit/pull/177))
- [ ] Cross-engine report: the fixtures through both engines on the floor device and Alex's iPad (time, filament, layers, peak memory) in `docs/benchmarks.md`
- [ ] Object labels for Klipper's exclude-object verified in both engines' output
- [ ] 3MF import; per-object overrides; support options as capabilities
- [ ] Re-slice after a settings change reuses finished steps where libslic3r allows
- [ ] Performance budgets checked on the floor device (iPhone 15 Pro) and an M-series iPad; tune `estimate()` and the triangle budget
- [x] **G2, with Alex's OK:** SlicerKit [`0.8.0`](https://github.com/h3ckman/SlicerKit/releases/tag/0.8.0), the first release with SlicerKitPrusa (2026-12-29)

## M3: Polish and reach (M)
- [ ] DocC tutorial (step by step, Apple style)
- [ ] `SlicerKitUI` (later product): `SettingsForm` rendered from any engine's schema, `ProfilePicker`, engine picker; only if Forge and the sample both want them
- [ ] *Adding an engine* proven by following it from scratch (a third engine spike, e.g. Bambu Studio, or a dry run)
- [ ] (Done by the fork plan above: the iOS build lives in OrcaSlicer's own CMake, SK-21)
- [ ] With Alex's OK, once the fork builds cleanly: a GitHub Discussion on OrcaSlicer offering the core-only build and its platforms, then a PR from `core-build` if they want it; topics 4 and 5 as their own small PRs. PrusaSlicer the same way after G2

## M4: Android and WebAssembly packages, right after G1 (M/L)
Starts right after G1, alongside M2 (Forge D-40). Nobody publishes either, and both are recipe work on top of what exists. The Forge apps for Android and the web still follow iOS 1.0 (Forge D-29); with these packages, those apps only need a UI. OrcaCore publishes the raw cores ([h3ckman/OrcaCore#5](https://github.com/h3ckman/OrcaCore/issues/5)); this repo packages them (`ci.md`).
- [ ] **Android engine:** SlicerKitOrca's shim on OrcaCore's Android archives (arm64-v8a; x86_64 for the emulator), a `.so` per ABI linked with 16 KB page alignment, exporting only `sk_orca_engine`; a JNI smoke test slices the cube on an Android device
- [ ] **Android package:** an AAR with a Kotlin API over the ABI, published to **Maven Central** (engine-neutral parts MPL-2.0, the engine AGPL-3.0, Forge D-23). How much the Kotlin API has to cover is settled by the Android trial ([h3ckman/forge-android#1](https://github.com/h3ckman/forge-android/issues/1)): if SlicerKit's Swift runs there, a thin wrapper; if not, the same calls in Kotlin ([`design/api.md`](design/api.md) › *The calls every app makes*)
- [ ] **WebAssembly engine:** the same shim on OrcaCore's WebAssembly archive (Emscripten), slicing the cube in a test page with cross-origin isolation; record size, time, and memory
- [ ] **Web package:** an **npm** package with a JS/TS API and types, the same licence split
- [ ] SlicerKit's core and GCodeKit built with the Swift SDK for Android, at the same time; note what didn't port
- [ ] **G-code preview** on Android and the web: Sampo3D's renderer and its G-code layer (forge D-56 steps 6 and 7) in a `SurfaceView` and a `<canvas>`, fed GCodeKit's move buffer, with a Compose and a canvas sample
- [ ] Results and sizes in `docs/benchmarks.md`, `on-device.md` and the scoreboard

**Exit:** an Android app adds the AAR from Maven Central, and a web page the npm package, and each slices the cube.

## Native track (exploratory, SK-29)
Never blocks Forge or the official engines. Details: `native-engine.md`.
- [x] Alex decides the license and the timing (2026-12-10: **MPL-2.0**, clean-room; start now, in parallel; Forge D-32)
- [x] **GCodeKit G-code guard** (engine-neutral, MPL-2.0): bounds, temperatures, heating before extruding, extrusion and speed limits, complete start/end; checks every file before it's sent, Orca's included ([`native-engine.md`](native-engine.md) › *The safety net*; done 2026-12-10, [#20](https://github.com/h3ckman/SlicerKit/issues/20))
- [ ] `engines/native/` with its own LICENSE and README (done 2026-12-10); a CLA check (CLA Assistant Lite) that runs only on pull requests touching that folder, once the Forge CLA text is final
- [ ] **N0 starts now, in parallel** (Alex, 2026-12-10; SK-29): the Rust library and CLI with `sk_engine.h`; mesh → layers → walls; spiral vase and walls-only modes; Klipper and Marlin G-code; a quick Swift-vs-Rust check for showstoppers; prints of a vase and a cube shell
  - [x] Library, CLI, `sk_engine.h` on macOS, walls-only and spiral vase, Klipper and Marlin, estimates, benchmarks against Orca, sanity checks (2026-12-10, [#7](https://github.com/h3ckman/SlicerKit/issues/7); `native-engine.md` › *N0 results*)
  - [ ] Prints of the vase and the cube shell on the Ender; the Swift-vs-Rust check; iOS slices (needs `rustup`)
- [ ] **N1 Everyday:** walls, top/bottom, rectilinear/grid/gyroid infill, skirt and brim, retraction, travel, cooling, pressure advance, estimates; the **default engine** for every plate whose settings it supports, Orca slicing the rest automatically; then N2 quality and N3 advanced (`native-engine.md` › Milestones). Where its code lives (own repo or `engines/native`) is Alex's call before N0's first commit

## Later
- Spike: OrcaSlicer 2.5's Design-tab CAD kernel (`SLIC3R_CAD`: OCCT + SolveSpace) for iOS; size and memory; if it fits, a separate product of SlicerKitOrca for Orca-compatible parametric models on device
- visionOS slices
- A custom-engine path for non-native engines (e.g. Kiri:Moto in JavaScriptCore)
- Full profile libraries as optional, packed resource products
- **1.0:** API frozen once Forge 1.0 ships on it and both engines pass conformance

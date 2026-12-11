# Session log

Newest first. Each entry: context · what changed · findings · decisions touched · next.

## 2026-12-11 (night): wgpu is GCodePreview's default; the sample's list-opened preview loads ([#58](https://github.com/h3ckman/SlicerKit/issues/58))
- **Why:** Alex ran the sample on an iPhone 18 Pro with both renderers and saw no difference in viewing or the G-code controls, which passes D-56's gate. His video also showed the bundled G-code, opened from the home list, stuck on "Reading G-code…".
- **Changed:**
  - `GCodePreview` draws with ViewportKit's wgpu G-code layer by default, and the Metal renderer is the fallback (SK-31, SK-32).
  - `viewportkit.lock.json` names the ViewportKit 0.1.0 release asset, so GCodeKitUI links the renderer without a Rust build.
  - The sample reads G-code in `AppModel` (`AppModel+GCode.swift`), not in the preview screen's task.
- **Finding:**
  - In a collapsed `NavigationSplitView` (iPhone), pushing the detail from the list starts the screen's `.task` and cancels it about 45 ms later, during the transition. It isn't started again, and the old code swallowed the `CancellationError`. Reproduced on the iPhone 18 Pro Max simulator and confirmed with `os_log`. Slice › Preview is a normal push and never hit it.
  - This session's sandbox couldn't decode video (VideoToolbox's services are blocked); `ffmpeg`, installed by Alex, decodes on the CPU.
- **Decisions touched:** SK-31, SK-32.
## 2026-12-11: release notes from the PRs (forge D-57, [h3ckman/forge#43](https://github.com/h3ckman/forge/issues/43))
- **Why:** generated notes are PR titles, written for reviewers. Under forge D-57, each PR writes its own note for users.
- **Built:** the PR template's `release-note` block; `pr-release-note.yml` runs forge's check, required on `main`. `release.yml` writes the body with forge's `tools/release/notes.py` (plus an optional intro) and falls back to generated notes, grouped by `.github/release.yml`, only for a first version. `orca-release-watch.yml` and `orca-engine-build.yml` write their PRs' notes and post the check's status. `docs/ci.md` covers the CHANGELOG step in the release PR, and `AGENTS.md` has the rule.
- **Tried:** `notes.py assemble SlicerKit 0.1.0 0.1.1` gives #53 under Fixed and #50 under Under the hood.
- **Later:** fold the `engine-orca-*` releases into the SemVer releases (forge plan release-notes, step 8).

## 2026-12-11: the wgpu G-code renderer moves to ViewportKit ([#52](https://github.com/h3ckman/SlicerKit/issues/52); forge D-55 step 4, D-56 step 2)
- **Why:** D-55 puts 3D drawing in ViewportKit, and D-56 makes its one wgpu renderer draw every 3D view. `gpu/sk-gcode-render` became that renderer's G-code layer ([h3ckman/ViewportKit#12](https://github.com/h3ckman/ViewportKit/pull/12)).
- **Built:**
  - `gpu/` is gone. GCodeKitUI's wgpu path calls ViewportKit's C ABI (`vkr_scene_add_gcode_layer`, `vkr_gcode_layer_set`, `vkr_target_draw`), linked from `build/ViewportKitRenderFFI.xcframework`, which `scripts/build-viewportkit-render.sh` builds at the commit `viewportkit.lock.json` pins.
  - `GPUSegment(_:at:)` packs a move as ViewportKit's spec says, and `MoveBufferSpecTests` runs the spec's vectors against it.
  - `gpu.yml` now has one macOS job: the vectors match ViewportKit's, parity snapshots, both renderers' benchmarks, and the sample.
  - SK-31 and SK-32 updated; AGENTS scope and layout.
  - ProMotion: `FrameLink`, a display link asking for up to 120 Hz while frames are wanted and paused when idle, drives both renderers. Metal used to draw on `setNeedsDisplay`. The sample sets `CADisableMinimumFrameDurationOnPhone`, and its benchmark steps at the display's rate, reporting fps and the display's maximum.
- **Findings:** none in the code. The Android and wasm builds of the renderer ended here; they return in ViewportKit with D-56 steps 6 and 7.
- **Not done:** nothing published. When the wgpu path becomes the default, a ViewportKit release replaces the pinned commit in `viewportkit.lock.json`, and that needs Alex. forge's `docs/log/` gets its line from the forge session.
- **Decisions touched:** SK-31, SK-32.

## 2026-12-11 (evening): engine binary r4 and SlicerKit 0.1.1, built and tested on the Mac ([#50](https://github.com/h3ckman/SlicerKit/pull/50))
- **Why:** #50 moves the engine onto OrcaCore's published core (`core-v2.5.3-r2`), so the lock needed a new engine binary; GitHub's macOS runners were nearly unavailable, and Alex decided to run the pipeline locally. 0.1.1 carries that and the legend fix (#53) that forge-ios needs.
- **Done:**
  - `engine-orca-2.5.3-r4`: both slices built with `build-engine.sh` from the core archives, then packaged. Each slice exports only `sk_orca_engine`, with dSYMs in the XCFramework. Zip SHA-256 `b1f67ceb…a026`, 27.8 MB.
  - Tests: `xcodebuild test -scheme SlicerKit-Package` on an iPhone 18 Pro simulator, 176 passed. The framework under test was byte-identical to r4's simulator slice.
  - The lock points at r4, with its inputs hash checked; #50 merged; `release.yml` tagged 0.1.1. On CI, #50's golden compare also passed with r4.
  - CHANGELOG: `0.1.0` dated, `0.1.1` added.
- **Findings:**
  - Run plainly, `xcodebuild` and `xcrun simctl` work from a Claude session once they're excluded from the sandbox. With `cd … &&`, `;` or a redirect, the command stays sandboxed: SwiftPM's `sandbox_apply` fails, or xctest can't reach testmanagerd.
  - Publishing a release and running `release.yml` were refused by Claude's permission check, so Alex ran both. He has since made library and binary releases routine once their tests pass (#55).
  - One full test run at a load of about 180 had 6 SlicerKitOrcaTests failures (slicing, thumbnails, settings, cancel, conformance). They didn't come back alone or in a full rerun. If they return, they get an issue as flaky under load.
- **Not done:** forge's roadmap and log are a PR in forge.
- **Decisions touched:** none.

## 2026-12-11: the engine builds on a published Orca core ([h3ckman/OrcaCore#3](https://github.com/h3ckman/OrcaCore/issues/3), [#4](https://github.com/h3ckman/OrcaCore/issues/4))
**Context:** Alex wanted the fork's first core release on GitHub so other repos can reference it. Both CI attempts (`core-v2.5.3-r1`, then `r2`) waited over an hour and were cancelled: GitHub never assigned a macOS arm64 runner.

**Done:** `core-v2.5.3-r2` (fork `96cade1cb2`) was built on Alex's Mac with `build_core.sh -P ios -a` from a clean, tagged checkout, then published with the Core workflow's own publish step (same title, notes and assets as CI). Before publishing: checksums, the workflow's licence check (30 licence folders per archive), no build paths in the CMake package, and the engine linked against an unpacked copy. `engine.lock.json` now names the release; the engine builds both slices from the downloads in about a minute. `build-engine.sh` configures the shim with `--fresh` (a reused cache kept a source-built prefix's JPEG and PNG paths).

**Checked:** smoke app all passed; `xcodebuild test` 176/176 on the simulator. The engine is 17 MB per slice (22 MB before, with the same zip size): the old build folder's cache likely kept extra symbol tables; not traced further.

**Found:** the fork's checkout path has parentheses, and libpng's build writes paths into an unquoted shell command, so `build_core.sh -o` must point outside it. GitHub runners stay the permanent path: a branch run on `core/v2.5.3` warms the dependency cache.

## 2026-12-11: the rest of 0.1.0: golden tests, SlicerKitOrca's DocC, OBJ, 3MF and thumbnails ([#42](https://github.com/h3ckman/SlicerKit/issues/42), [#21](https://github.com/h3ckman/SlicerKit/issues/21), [#44](https://github.com/h3ckman/SlicerKit/issues/44))
- **Why:** the 0.1.0 items left after engine binary r2: compare the engine with the desktop app, document SlicerKitOrca, and read the model formats and write the thumbnails the desktop does.
- **Built:**
  - Golden tests (#43): `GoldenComparison` and `GCodeStatistics` in the conformance kit, `swift run conformance-fixtures`, `orca-golden.yml` (fixtures and the desktop 2.5.3 AppImage on Linux, the engine on the iOS Simulator). Cube, cylinder, d20 and the four-part plate match: same layers, filament within 0.1% (plate 0.6%), time within 1.2%.
  - SlicerKitOrca's DocC catalog with *Slicing with OrcaSlicer*, on the Pages site (#41).
  - The shim reads OBJ and 3MF (`Model::read_from_file`) and draws thumbnails on the CPU (`thumbnails.cpp`: flat-shaded isometric view, 2×2 supersampling, transparent background), since the desktop's OpenGL renderer isn't on a phone. Conformance checks `jobs.objInput`, `jobs.threeMFInput`, `jobs.thumbnails`; SKTestEngine claims all three.
  - The engine binary is stripped of local symbols, with a dSYM in the XCFramework: 23.5 → 17.7 MB, 50,648 → 537 symbols (a peer's size finding).
- **Findings:**
  - The desktop CLI's options use dashes (`--curr-bed-type`); release AppImages carry vendor profiles as binary `.opc` caches, so the golden job fetches the profile sources at the locked commit; a system preset needs its vendor manifest beside the vendor folder.
  - The engine and the desktop write different option sets: `filament_retract_length_nc` only in ours; `ironing_expansion`, `pellet_*`, `extruder_variant_list` and others only in the desktop's. None changed the fixtures' output ([#47](https://github.com/h3ckman/SlicerKit/issues/47)).
  - Placing a multi-object plate differs from the desktop's arrange (footprint 140 vs 122 mm), so footprints are compared for single objects only.
- **Not done:** macOS slices (deferred: no OrcaCore core release, OrcaCore#3 and #5; a source-built slice costs 1.5 Mac-runner hours a build); publishing r3 (Alex); a profile subset fetched on demand ([#46](https://github.com/h3ckman/SlicerKit/issues/46)); forge's `docs/log/` (this sandbox can't write forge).
- **Decisions touched:** none.

## 2026-12-11: the G-code renderer on wgpu ([h3ckman/SlicerKit#40](https://github.com/h3ckman/SlicerKit/issues/40))
- **Why:** forge D-53: GPU work every platform needs is written once in Rust on wgpu, starting with GCodeKitUI's G-code renderer, before Android and the web each need one.
- **Built:** `gpu/` (MPL-2.0), crate `sk-gcode-render` on wgpu 26.0.1 with WGSL shaders ported from SK-31's Metal ones; C ABI `sk_gcode_render.h` (Apple `CAMetalLayer`, Android `ANativeWindow`, offscreen) and a wasm-bindgen API; GCodeKitUI's `CanvasRenderer` protocol over both renderers, the wgpu one opt-in with `.gcodePreviewRenderer(.wgpu)`; parity snapshots and a same-machine benchmark in GCodeKitUITests; the sample's benchmark screen runs both; `gpu.yml` (Linux on lavapipe, Android via cargo-ndk, wasm via wasm-bindgen, the XCFramework, parity, benchmarks, a fuzz target); preview results on the scoreboard (`previews.csv`).
- **Measured** (SK-32, `benchmarks.md`): pixel-identical pictures; on the same CI Mac wgpu's first frame is faster and GPU memory equal, scrub and orbit about 6 ms a frame slower. Metal stays the default.
- **Findings:**
  - wgpu 27+ needs Rust 1.88; the toolchain shared with the engine is 1.85.1, so wgpu is pinned at 26.0.1.
  - Turning off wgpu's shader bounds checks bought nothing measurable, so they stay on. Proving they could go (a peer session's condition, since move buffers are untrusted) found a real gap: `3 * (m + 1) + 2` could wrap in `u32` on devices allowing more than about 1.43 G moves; scenes are now capped (`bounds.rs`, with tests and a fuzz target).
  - wgpu-hal's Metal fence wait polls in 1 ms sleeps.
  - In Node, wgpu's WebGPU backend panics unless a global `Window` constructor exists; the smoke test provides one.
  - On GitHub's macOS runners Metal works (Apple Paravirtual device), and lavapipe gives Linux real offscreen frames.
  - SwiftPM keeps stale objects when the XCFramework appears or disappears: build clean after either.
  - This sandbox blocks Metal, the simulator and the forge repo, so GPU tests, parity and benchmarks ran in CI only.
- **Not done:** the sample's benchmark on the simulator and devices (the gate for making wgpu the default); GPU timestamps; the AAR and npm packaging (roadmap M4); publishing binaries (needs Alex); forge's D-53 update line and `docs/log/` (written up in the session notes for a session that can write forge).
- **Decisions touched:** SK-32 (new, Proposed); SK-31 stays until SK-32's gate.

## 2026-12-10 (night): our own engine, N0 ([h3ckman/SlicerKit#7](https://github.com/h3ckman/SlicerKit/issues/7))
- **Why:** SK-29 and Forge D-32: start our own engine now, in Rust, AGPL-3.0 or commercial, clean-room, test-first, measured against other slicers from day one (D-41).
- **Built** in `engines/native/` (a Rust workspace; `engines/native/README.md`):
  - Nine spec pages first (`engines/native/docs/`), each with its sources: STL, layers and cross-sections, walls and seams and bottom fill, spiral vase, G-code, the time model, the checks, settings, benchmark results.
  - `sk-native` (the engine), `sk-gcode` (measurements, time model, checks for any slicer's G-code), `sk-native-cli` (`slice`, `bench`, `check`, `measure`), `sk-native-ffi` (`sk_engine.h`, one exported symbol `sk_native_engine`).
  - 115 tests with property tests and fuzz targets; 96% line coverage, 100% for the G-code writer and the checks. CI: `native-engine.yml`.
  - `Tests/SlicerKitTests/ExternalEngineTests.swift`: SlicerKit's Swift API loads any engine library named in the environment and slices through `SlicingSession`; it slices our vase on macOS.
- **Measured** (`benchmarks.md`, `native-engine.md` › *N0 results*): 2–60 ms and 5–10 MB against OrcaSlicer's 0.1–0.5 s and 64–106 MB on the same plates; filament identical on the shells, 1.5% under Orca on the vase; every file of both engines passes the checks.
- **Findings:**
  - `i_overlay` 4.2 and later need Rust 1.88; Homebrew's Rust here is 1.85, so the workspace pins 4.1 (`Cargo.toml` says why).
  - Orca's files take about twice as long as ours for the same settings, though our time model matches Orca's own estimate on them; and our walls carry about twice Orca's vertices. Both are N1 items.
  - Orca relies on firmware to clamp Z speeds, and its spiral ramp-in under-extrudes on purpose, so those checks are warnings; the rest are errors (`checks.md`, matching GCodeKit's guard ids).
  - Orca refuses relative extrusion on Marlin without `G92 E0` in the layer-change G-code; the comparison profile sets it.
  - The tests found two parser bugs before they shipped: `G28 X` (axis letters without numbers) and `M486 A<name>` (text arguments).
  - `sk_engine.h` doesn't say what `job_add_mesh`'s counts count; ours reads `vertex_count` as vertices (three floats each) and `index_count` as indices. Worth one line in the header.
  - Sandbox: `~/.cargo` isn't writable (this session used a temporary `CARGO_HOME`), `swift test` needs `--disable-sandbox`, and merging `main` locally failed because `main` changed `.claude/skills/kickoff/SKILL.md`, which the sandbox keeps read-only; the PR was updated on GitHub instead.
- **Not done:** prints of the vase and cube shell (the G-code is ready); the Swift-vs-Rust check; iOS slices (needs `rustup`, Alex's call to install); forge's D-32 and `docs/log/` (this session can't write the forge repo).
- **Decisions touched:** SK-29 (row and body brought up to date: Rust, AGPL-3.0 or commercial, `engines/native`, N0 landed).

## 2026-12-10 (night): M1 toward 0.1.0: the API, the conformance kit, the guard, docs, sample, scoreboard ([#19](https://github.com/h3ckman/SlicerKit/issues/19), [#20](https://github.com/h3ckman/SlicerKit/issues/20), [#21](https://github.com/h3ckman/SlicerKit/issues/21), [#22](https://github.com/h3ckman/SlicerKit/issues/22))
- **Why:** gate G1 (Forge D-43): SlicerKit 0.1.0 with the full API, docs, the sample and the scoreboard. Alex: merge when green, keep going.
- **API (#23):** `settingsSchema`, `CommonSetting`/`SettingValue` mapped through each engine's schema, overrides checked against it, `carried(to:)`, `estimate()`, `.resolvedSettings` and `.preview`, meshes and transforms, `GCodeFile.settingsHash`/`thumbnails`/`Transferable`, memory-pressure cancel, Logger and signposts, localized errors, privacy manifest. SKTestEngine implements the whole ABI.
- **SlicerKitConformance (#23):** returns a `Codable` report instead of asserting, so it feeds the scoreboard; generated fixtures; the ABI schemas are embedded in code (`scripts/embed-abi-schemas.py`) because a linked resource folder isn't copied on a clean build.
- **Guard (#24, #27):** `GCodeGuard`, eleven rules named like the native engine's `checks.md`; the parser no longer drops `M83` on `G90`.
- **Orca (#25, open):** settings schema from `PrintConfigDef` with the common mapping, `validate_config`, `job_estimate`; needs engine binary r2 (anything under `abi/` or the shim changes the inputs hash).
- **Docs (#28), sample (#31), scoreboard (#26, #30):** DocC for four modules on Pages; the sample slices; reports kept on `scoreboard-data` and built into the site.
- **Findings:** `xcodebuild` and the simulator service don't run in Claude's sandbox; simulator tests run in CI. The Orca core has no published release yet (`fork.core.release` is null), so engine builds compile it from source.
- **Open:** publish engine r2 (Alex) and merge #25; enable Pages (source: GitHub Actions); try the sample once on a simulator; golden tests against the desktop CLI; 0.1.0 tag (Alex).

## 2026-12-10 (evening): GCodePreview, a G-code preview on Metal ([h3ckman/SlicerKit#13](https://github.com/h3ckman/SlicerKit/issues/13))
- **Why:** roadmap M1, on the way to 0.1.0 and G1: GCodeKitUI's `GCodePreview`. It should follow the desktop slicers' proven conventions, adapted for touch, and match the camera of Forge's plate canvas.
- **UX review:** OrcaSlicer 2.5, Bambu Studio and PrusaSlicer 2.8–2.9 on desktop; OrcaPad, PalmSlice and the Android ports on mobile. What the preview takes from them and what it adds for touch is the entry written for forge's `docs/research/ux-landscape.md`. This session's sandbox couldn't write to forge, so the text waits in the session notes (see Open).
- **Camera:** the plate canvas session's numbers, adopted unchanged: Z up, yaw 0 from the front, pitch 30°, a 40° field of view, 0.4°/pt orbit, 1.15× zoom steps, zoom toward the target, and reset on ⌘0, a double tap or a double click. The model follows the finger, so dragging down raises the camera. The standard views are in the view menu with no keys, because Forge uses ⌘1–⌘5 for its Workspace modes. The home view fits the print, not the build volume.
- **GCodeKit, rewritten for big files:**
  - A byte-level, streaming, cancellable parser that stores moves in columns of about 40 bytes each, where `[Move]` of `Double`s took over 120.
  - Line types mapped across Orca, Bambu Studio, PrusaSlicer and Cura (`Feature`).
  - Layers from the slicer's layer markers; widths and heights from comments, or worked out from the filament used.
  - Arcs, `G20`, `G92` offsets, fan, tools and line numbers.
  - Metadata adds the bed shape, filament colors and diameters.
  - Breaking: `Move` uses `Float`, and `Layer.moves` is a zero-based collection.
- **GCodeKitUI:**
  - A Metal renderer: one instanced bead per move, expanded in the vertex shader, with shaders compiled at run time. The scene is built off the main actor, and frames are drawn only on change.
  - Controls: layer range slider, move slider with a tool marker and line info, legend with coloring menu and line-type toggles, view menu.
  - Gestures, pointer and keyboard on iOS (UIKit recognizers, `UIKeyCommand`s) and macOS.
  - Bindings for layers, move, options and camera; a palette modifier for Forge's tokens; a VoiceOver summary.
- **Renderer test (SK-31, `benchmarks.md`):** Metal beat RealityKit's `LowLevelMesh` on memory.
  - 1.28 M moves: 34 MB of GPU buffers against 525 MB.
  - 4.79 M moves: 128 MB against 1.92 GB.
  - Both scrub at the simulator's 60 Hz cap. Metal stays on iOS 17. The spike's code is in the session notes, not the repo.
- **Sample:** `Examples/SlicingModels`, a universal app.
  - It shows a real OrcaSlicer 2.5.3 G-code (our procedural 28 mm mini, settings block trimmed) or any file from Files.
  - It has a Preview Benchmark screen.
  - CI builds it for the simulator.
- **Checked:**
  - In Alex's terminal (outside the sandbox): `swift test` on the Mac, all suites. That includes GCodeKitUI's offscreen Metal frame; in the sandbox, Metal is blocked and that test skips.
  - In Alex's terminal: `xcodebuild test` for GCodeKitTests and GCodeKitUITests on the iPhone 18 Pro simulator passed.
  - On the iPhone 18 Pro and iPad Pro 13-inch simulators: the sample shows the mini, and orbit, layer and move scrubbing, coloring by speed, the legend and reset all work.
  - Linux was not run locally (Docker wasn't running); CI's Linux job covers GCodeKit.
- **Findings:**
  - Here `xcodebuild` builds only with `-IDEPackageSupportDisableManifestSandbox=1` and `OTHER_SWIFT_FLAGS=-disable-sandbox`: SwiftUI's `@State` is a macro in the 27 SDK, and its plugin can't start inside Claude's sandbox.
  - No offline Metal compiler is installed (`xcodebuild -downloadComponent MetalToolchain`), so the shaders are checked when they compile at run time.
- **Open:**
  - Forge's `ux-landscape.md` entry and a line in `ui-design.md` about `gcodePreviewPalette`, which waits for Forge's feature-color tokens.
  - Device benchmarks (iPhone 15 Pro floor, an M-series iPad), then SK-31 to Decided.
  - Seams and retractions, a one-layer mode, time per feature and layer, G10/G11.

## 2026-12-10 (night): a CLA for our own engine ([h3ckman/forge#20](https://github.com/h3ckman/forge/issues/20))
- **Why:** Forge question 19; Alex agreed the engine's contributions take the Forge CLA now, before any code or outside contributor.
- **Changed:** SK-29 and `native-engine.md`: the Forge CLA for the engine, the DCO for the rest of SlicerKit; location (own repo or a folder here) decided before N0.

## 2026-12-10 (late): our own engine is decided ([h3ckman/forge#19](https://github.com/h3ckman/forge/issues/19))
- **Why:** Alex confirmed Forge's store path (D-38): ship Orca in the free App Store build now; our own engine, written from scratch, replaces it there once the scoreboard says its prints are good; then a paid store build.
- **Changed:** SK-29 Decided (build it, MPL-2.0, the apps' store engine); N0 (was spike S15) measures scope and pace, no go/no-go; `native-engine.md` status and `roadmap.md` follow.
- **Open:** Forge question 19, whether contributions to our own engine take a CLA.

## 2026-12-10: Engines for every platform right after 0.1.0; the scoreboard; the native engine is MPL-2.0 ([h3ckman/SlicerKit#12](https://github.com/h3ckman/SlicerKit/issues/12))
- **Why:** Alex's decisions in Forge today: D-40 (engine distribution), D-41 (scoreboard), D-43 (launch early), and D-32's update (native engine MPL-2.0), from the strategy review's P2, P3, P4 and P8. Docs only.
- **Roadmap:** M4 is now Android (AAR, Kotlin API, Maven Central) and WebAssembly (npm, JS/TS API) packages plus the core on the Swift SDK for Android, starting right after G1 alongside M2; macOS stays in M1 as the next platform; the public scoreboard joins M1; a new *Right after G1* section publishes `sk_engine.h` as a versioned spec (with `SlicerKitConformance` as its test) and, with Alex's OK, invites OrcaPad, Orca Slicer Mobile and SliceBeam to use it. The native track's licence box is ticked.
- **Who publishes what:** `engines.md` (packaging table with registries, *Who publishes what*), `ci.md` (the chain per platform), `orca-fork.md` (platform order, what goes upstream). OrcaCore publishes raw cores; SlicerKit publishes packages; nothing moves between the repos.
- **Native engine:** `native-engine.md` and SK-29: MPL-2.0, clean-room; first targets draft previews while dragging, quick estimates, bounded-memory streaming slices; the scoreboard is its oracle. SK-25 and README follow.
- **Fork:** issue [h3ckman/OrcaCore#5](https://github.com/h3ckman/OrcaCore/issues/5) for the macOS, Android and WebAssembly core builds; its README names the order and points app developers to SlicerKit's packages.
- **Open:** Maven Central and npm accounts and signing (Alex); Forge's spike S13 (`platforms.md`, `roadmap.md`) still points at SlicerKit M4 for its engine part, which now comes right after G1 rather than after Forge 1.0.

## 2026-12-10: Orca's core for every platform; the fork is h3ckman/OrcaCore ([h3ckman/OrcaCore#4](https://github.com/h3ckman/OrcaCore/issues/4))
- **Why:** Alex: more platforms will follow, so one source, one recipe and one release per Orca version with an archive per platform. He renamed the fork to OrcaCore (still a fork of OrcaSlicer).
- **Fork:** `build_core.sh -P <platform>`, licences in the package, `core.yml` (tags `core-v<version>-r<n>`), branch `core/v2.5.3` as the default with a README in Orca's structure (fork notice, version parity), and a daily rebase check that opens an issue per new Orca release.
- **Here:** the shim's CMake keeps its portable part apart from the Apple packaging (`de988ae`); the engine build, lock, release watch and docs follow the new names (`4a756cb`, `3873025`); `orca-fork.md` replaces `orca-ios-fork.md`; SK-21 revised; credits for other iOS ports removed where none of their code remains (`25b6da4`).
- **Checked:** the simulator engine builds through `build_core.sh` and exports only `sk_orca_engine`. Not rerun: the smoke app and tests (the shim's C++ didn't change).
- **Open:** `core-v2.5.3-r1` waits on GitHub's macOS runner capacity (the first attempt was never picked up); then the release-watch PR, the download path, the engine's notice file, and the first releases.

## 2026-12-10: Orca's core as a CMake package from the fork; the engine builds on it ([h3ckman/OrcaSlicer#3](https://github.com/h3ckman/OrcaSlicer/issues/3))
**Context:** Alex asked for the fork to publish libslic3r through CI, so SlicerKit pulls it in instead of building Orca.

**The fork** (`bd66cd7`, pushed): `cmake --install` of a core-only build installs **OrcaCore**, a relocatable CMake package (libslic3r and its deps_src libraries, headers under `include/orca`, Orca's find modules, profiles and data under `share/OrcaSlicer`); `build_release_ios.sh` installs it into the dependency prefix and `-a` packs `OrcaCore-<version>-ios-<slice>.tar.xz`; `.github/workflows/ios-core.yml` publishes them when a tag `ios-core-v<version>-r<n>` is pushed. assimp's and OCCT's installed packages are now relocatable too (a shared helper).

**Here:** the shim's CMake project is `find_package(OrcaCore)` and `OrcaCore::libslic3r`; profiles come from `OrcaCore_DATA_DIR` (`SK_BUNDLED_VENDORS`), so `export-profiles.sh` is gone. `build-engine.sh` downloads the core release `engine.lock.json` names (`fork.core`: release, URL and SHA-256 per slice) or, with `--source` or before a release exists, builds it with the fork's script. The Engine build workflow is one `build-engine.sh` call per slice; the release watch opens a PR when the fork publishes a newer core.

**Checked:** an installed core moved to another folder builds the engine in 11 s (shim compile and link); the full source build of both slices from the fork (deps, core, package, framework) on Alex's Mac; smoke app 19/19 and `xcodebuild test` 47/47 on the iPhone 18 Pro simulator; frameworks link only public system libraries.

**Found and fixed:** the first relocation pattern also consumed the start of a generator expression in assimp's package (`$<LINK_ONLY:…libz.tbd>` became `z>`); on Ninja's link line the stray `>` redirected the linker's output into `libexpat.a`, emptying it. Paths are now matched without `$ < > :`. Orca's build names a non-existent include folder (`src/libigl`), which the package drops; Orca's warning flags (`-Werror`) aren't passed on.

**Not done:** Orca's own workflows in the fork (issue and PR bots, shellcheck) are still enabled and acting on the fork's issues; disabling them was refused to Claude, so Alex disables them in the fork's Actions tab. The first core release isn't published yet.

## 2026-12-10: A relocatable dependency prefix; everything inside `engines/orca/build/` ([h3ckman/OrcaSlicer#3](https://github.com/h3ckman/OrcaSlicer/issues/3))
**Context:** first step towards the fork publishing a prebuilt core: a dependency prefix built on one machine has to work on another. Alex also asked whether `~/Development/SlicerKit-deps` could go.

**Changed:** the fork (`7b91dab`): after installing OpenCV, a short step rewrites its CMake module file relative to its own location, and links the SDK's zlib by name. It was the only installed CMake file with absolute paths (22 files held the build path; the other 21 are pkg-config, libtool and helper-script files nothing here reads). Here: `build-engine.sh` keeps the fork checkout, the dependencies and the frameworks in `engines/orca/build/` (git-ignored); `SK_DEPS_ROOT` and `SlicerKit-deps` are gone; CI caches the prefix from there.

**Checked:** copied both slices' prefixes from `SlicerKit-deps` into `engines/orca/build/`, rebuilt the engine from the copies (6 minutes, in Claude's sandbox): the build files reference the old folder nowhere, libjpeg resolves from the new place, the framework still exports only `_sk_orca_engine`. The binary still contains six build-path strings from OCCT's and Boost.Log's `__FILE__` messages: harmless, and CI-built releases carry runner paths only.

**Next:** the fork exports libslic3r as an installable CMake package and publishes per-slice core releases (#3); `SlicerKit-deps` can be deleted by Alex.

## 2026-12-10: The Orca engine builds from the fork as a framework (OrcaSlicer 2.5.3) ([h3ckman/SlicerKit#11](https://github.com/h3ckman/SlicerKit/issues/11), [h3ckman/OrcaSlicer#1](https://github.com/h3ckman/OrcaSlicer/issues/1))
**Context:** Alex asked to port to 2.5.3 as an iOS mode in the fork, then, seeing the first SlicerKit-side scripts (a flags extractor in Python, a hand-kept library list, `common.sh`), to make it clean: CMake does the work, and Forge only ever sees published releases.

**The fork (`h3ckman/OrcaSlicer`, `ios/v2.5.3`, `16ba177`, pushed):** 11 commits on the v2.5.3 tag, one topic each, desktop builds unchanged (`orca-build-notes.md` › *What the fork changes*): core-only options for the dependency and main builds, the iOS dependency mode (adapted from angelo-hub/orcaslicer, credited), fixes for patches with an outside build directory, MPFR without makeinfo, `get_process_name` without libproc, the core for iOS with MD5 from CommonCrypto, `build_release_ios.sh`, NanoSVG in core-only builds, and the build usable as a subproject. OCCT, OpenCV and OpenVDB are built for iOS (2.5.3 uses them in STEP import, texture painting, and tree supports).

**Here:**
- `engines/orca/shim/CMakeLists.txt` includes the fork's build and links the shim to the `libslic3r` target: libslic3r's settings and ~70-library link set come from CMake; the directory-level settings Orca sets outside the target are copied from libslic3r's directory. Output: `OrcaEngineCore.framework` per slice, exporting only `_sk_orca_engine` (SK-22 now decided), `-dead_strip` and `-dead_strip_dylibs` (which drops the UIKit and IOKit links OpenCV and OCCT ask for), with the bundled profiles inside.
- `scripts/build-engine.sh` (fork's dependency build, then CMake, then `package-xcframework.sh`); `export-profiles.sh` stages profiles from the same checkout; the smoke app embeds the framework. Removed: `build-core.sh`, the 20 step scripts, `scripts/lib/` (`common.sh`, library lists), `patches/`, `hash-inputs.py`, `use-upstream-version.sh`, `orca-scripts.md`, `orca-patches.md`.
- `Package.swift` takes the engine binary from `build/OrcaEngineCore.xcframework`, else from the published release `engine.lock.json` names; no linker settings (the framework carries them); nothing on Linux. `OrcaSlicerEngine` imports `OrcaEngineCore` and finds its profiles in the framework.
- Shim: 2.5.3's `Print::validate` returns a list of warnings.

**Checked:** both slices and the XCFramework build in 6 minutes with the dependencies built (each slice's dependencies: 8–11 minutes once). Frameworks 22 MB; XCFramework 70 MB; zip **26 MB** (a static build zipped to 129 MB). The engine links only libz, libc++, libiconv, libobjc, Foundation, CoreFoundation and ModelIO. Smoke app on the iPhone 18 Pro simulator: 19/19, the cube in 0.04 s (120 printers, 1,821 filaments bundled). `xcodebuild test` on the simulator: 47/47 (run in Alex's terminal). `swift test` on the Mac: 40 pass, the Orca suite skips. Workflows parse; shellcheck and actionlint weren't available locally.

**Licenses (Forge D-23):** the binary now also contains OCCT (LGPL-2.1 with the Open CASCADE exception), OpenCV (Apache-2.0), OpenVDB, Blosc, OpenEXR/Imath and Assimp (MPL-2.0, Apache-2.0, BSD-3). All are compatible with the engine's AGPL-3.0 and ship in desktop OrcaSlicer. Apache and BSD terms require their notices with the binary, so the release needs a NOTICE file and the licenses inside the framework before the first engine release is published.

**Next:** NOTICE and licenses in the framework; run the Engine build in CI, then the first engine release and SlicerKit tag (Alex publishes); Forge's CI follows published versions; the fork publishing a prebuilt Orca core.

## 2026-12-10: OrcaSlicer through SlicerKit's Swift API ([h3ckman/SlicerKit#10](https://github.com/h3ckman/SlicerKit/issues/10))
**Context:** Alex asked to wire the shim into the Swift layer apps use.

**Changed:**
- Core (MPL): `Profiles.swift`: `ProfileSource`, `PrinterProfile`, `ProcessProfile`, `FilamentProfile`, and `ProfileLibrary` (lookups by name or id, compatibility filters, `LookupError`). `SlicingEngine` gains `bundledProfiles` and `profiles(contentsOf:)`, implemented once for every native engine (`load_profiles` on an engine thread). `Configuration(printer:process:filament:)`; the session checks the three come from one library of this engine, then resolves them with the overrides in the engine (`resolve_profiles`) before each job. `NativeEngine(entryPoint:resourcesDirectory:)` for resources in a bundle subfolder. `CatalogDocument`, `ProfileSelectionDocument`.
- SlicerKitOrca (AGPL): `engines/orca/Sources/SlicerKitOrca/OrcaSlicerEngine.swift` (the adapter: entry point plus `OrcaResources`); `SlicerKitOrcaTests` (7 tests). `scripts/export-profiles.sh` (also run by step 19) writes the bundled subset (Creality + OrcaFilamentLibrary, info/, flush/: 7.9 MB, 1,560 files), git-ignored for now.
- `Package.swift`: `localEngine(...)` adds `OrcaEngineCore` (binary), `SlicerKitOrca`, and its tests when the local XCFramework and the exported profiles exist; the binary links on iOS only (no macOS slice), so on the Mac the adapter builds and reports the engine unavailable.
- Shim: one `job_run` at a time per process (see Findings).

**Checked:** Mac: `swift test` 40 core tests pass, the Orca suite skips, availability passes. iPhone 18 Pro simulator (`xcodebuild test … ARCHS=arm64`, run in Alex's terminal because the sandbox can't reach CoreSimulator): all 47 pass. Bundled profiles load in 0.32–0.45 s (100 printers, 353 processes, 821 filaments); the cube through `SlicingSession.slice` in 0.27 s end to end (profiles loaded, resolved, sliced), 100 layers, 23 min 57 s, 4.0 g; GCodeKit reads its metadata; `M190 S55` with the PEI plate; progress monotonic from `prepare` to `gcode`; cancel ends with `processingCancelled`; an unknown override fails the request.

**Findings:**
- The first iOS run crashed in `Model::setPrintSpeedTable`: Swift Testing ran three slices at once, and libslic3r fills process-wide tables. Apps could do the same with two sessions, so the shim now takes a process-wide lock around `job_run` (a waiting job still sees `job_cancel`); `engines.md` allows this.
- The engine's simulator slice is arm64 only; generic simulator builds need `ARCHS=arm64`.
- Open: whether the bundled profiles are committed (7.9 MB of upstream JSON) or shipped with the binary release; the ABI can't say which override was unknown (`unknownSetting` stays unused).

**Next:** peak memory and a 0.12 mm mini on a real iPhone (needs signing); the dynamic framework (M1); the 2.5.3 port.

## 2026-12-10: The Orca shim slices a cube on iOS ([h3ckman/SlicerKit#5](https://github.com/h3ckman/SlicerKit/issues/5)); both slices packaged ([#9](https://github.com/h3ckman/SlicerKit/issues/9))
**Context:** Alex ran `engines/orca/scripts/build-core.sh` (all slices) in the morning; then the minimal ABI shim.

**Device slice and XCFramework (#9):** 06:45–06:51, about 6 minutes end to end with the sources already downloaded (Boost about 30 s here; the long first-run times were downloads and failed attempts). Device sysroot 344 MB; `SlicerKit-deps/orcaslicer` now 2.8 GB. Repackaged at 07:18 with the shim in both slices: each slice 70 MB (37 libraries, 1,500 objects), `OrcaEngineCore.xcframework` 141 MB, zipped **41.7 MB**. The Mac now has 73 GB free.

**Changed (#5):** `engines/orca/shim/` (`shim.hpp`, `engine.cpp`, `profiles.cpp`, `job.cpp`, about 750 lines, written from scratch against libslic3r's headers):
- `info_json` from `engine.lock.json` (tag, commit, binary revision passed by `17_shim.sh`); capabilities `cancel`, `progress`, `mesh_input`, `input:stl`, `object_labels`, `tree_supports`, `organic_supports`, `arachne_walls`.
- `create` sets libslic3r's temporary, resources and data directories (process-wide) and its log level.
- `load_profiles` indexes Orca's vendor bundles (`<Vendor>.json` lists); a broken vendor or file is skipped. Catalog ids are `<Vendor>/<name>`; only `instantiation: true` profiles are listed.
- `resolve_profiles` loads each chain base first with libslic3r's own `load_from_json` (legacy keys renamed) onto its defaults, printer then process then filament; sets `*_settings_id`; applies overrides (unknown key: `SK_ERR_INVALID_CONFIG`). One filament for now.
- Jobs: models read at `job_create` (unreadable: `SK_ERR_UNREADABLE_MODEL`); `job_add_mesh`; objects without a transform are centered and laid out in rows on the bed (no real arrange yet); out of the volume: `SK_ERR_OUTSIDE_BUILD_VOLUME`; `post_process` cleared, thumbnails off, object labels on request; `job_run` caps TBB with `global_control`, maps Orca's percentages to the ABI's stages, catches `CanceledException`, removes partial G-code; statistics from `GCodeProcessorResult` and `PrintStatistics`; path conflicts and slice warnings become warnings.
- Not yet (M1): `settings_schema_json`, `validate_config`, `job_estimate`, per-object overrides, 3MF/OBJ claims, thumbnails, `resolved_settings_sha256` (null).
- `scripts/smoke/`: `SKOrcaSmoke`, a tiny iOS app that drives the ABI from Swift (`build-smoke.sh [ios-simulator|ios]`), because `simctl spawn` isn't available everywhere and a test bundle needs the M1 framework.
- Scripts: `NCPU` falls back to `getconf` when `sysctl` is blocked (Claude's sandbox).

**Checked on the iPhone 18 Pro simulator (iOS 27.2), 19 of 19 pass:** ABI 2 refused; table size; 100 printers, 353 processes, 821 filaments from Creality + OrcaFilamentLibrary in 0.6–0.7 s; Ender-3 Pro 0.4 + 0.20mm Standard + Generic PLA resolves to 631 keys in 2 ms; a 20 mm cube from STL slices in **0.04 s** (100 layers, 23 min 57 s, 1,333 mm, 4.0 g, 274 KB, `;TYPE:` comments, `; printing object` labels, start G-code with M190/M109); progress monotonic through every stage; the same G-code twice; an in-memory cube ×2; cancel returns 1–4 ms after `job_cancel` with no file left; missing file, 300 mm cube and empty plate map to their statuses. App footprint 12 → 33 MB. The whole test app's executable is **24 MB** (from the 70 MB archive). The device build of the smoke app links; not run (needs signing).

**Findings:**
- `DynamicPrintConfig::full_print_config()` copies enum-list options without their value tables (`keys_map` null), so deserializing into a copy of the defaults crashes. The desktop app never does that; the shim reattaches the tables (`reset_to_defaults`). Worth an upstream fix.
- Orca's default plate is the Cool Plate, so PLA gets a 35 °C bed unless `curr_bed_type` is set (the Ender's profile doesn't). The smoke test sets `Textured PEI Plate` (55 °C). Apps need a plate-type control; candidate common setting.
- On iOS 27 an app without `UIApplicationSceneManifest` is stopped at launch, and the simulator only runs signed arm64 apps (ad hoc is enough).

**Next:** slice the cube through SlicerKit's Swift `NativeEngine`/`SlicingSession` (an `OrcaSlicerEngine` adapter on the local XCFramework); measure a 0.12 mm mini; then the dynamic framework (M1) and the 2.5.3 port.

## 2026-12-10: First light on the simulator slice ([h3ckman/SlicerKit#4](https://github.com/h3ckman/SlicerKit/issues/4))
**Context:** Alex ran `engines/orca/scripts/build-core.sh --slice ios-simulator` on his Mac (Orca 2.4.2).

**Run 1 (2026-12-09, 21:24–22:13):** toolchain and every dependency built (Boost 1.84, nowide, oneTBB, expat, GMP, MPFR, CGAL 5.6.2, cereal, Qhull, then Orca's deps: Eigen 5.0.1, NLopt, libnoise, draco, libjpeg-turbo). Stopped at libslic3r's configure: no CMake config for `boost_locale` (Orca finds Boost through BoostConfig, CMP0167, and asks for locale and nowide). Fixed in step 05 (8cdfc2b).

**Run 2 (ended 23:38):** Boost added locale and nowide incrementally (done 23:36); libslic3r configured and compiled in about 2 minutes (252 steps, 0 errors, 569 warnings, mostly deprecations); step 17 skipped (no `shim/*.cpp` yet); step 18 merged `build/slices/ios-simulator/libOrcaEngineCore.a`: arm64, 69 MB, 1,497 objects.

**Disk:** `~/Development/SlicerKit-deps/orcaslicer` 2.3 GB (sources and build trees 2.0 GB, sysroot 344 MB); the merged slice 69 MB. Alex's Mac has 24 GB free (98% used; forge#13).

**Next:** the device slice and the XCFramework (`build-core.sh` with no `--slice`, then the zipped size; h3ckman/SlicerKit#9); the minimal ABI shim (#5).

## 2026-12-10: GCodeKit reads headers and thumbnails without parsing moves ([h3ckman/SlicerKit#8](https://github.com/h3ckman/SlicerKit/issues/8))
**Context:** Forge's Projects tab (h3ckman/forge-ios#5) lists hundreds of G-code files with time, filament, layer height and a preview; a full parse of each multi-MB file is far too slow.

**Changed:** `GCodeDocument.metadata(contentsOf:headBytes:tailBytes:)` reads the comments in the first 512 KB and last 256 KB only (OrcaSlicer/PrusaSlicer: header plus footer; Cura: header). `Metadata.thumbnails` and `largestThumbnail` from `thumbnail begin … end` blocks (PNG; `thumbnail_JPG`, `thumbnail_QOI`), in both the full and the header-only parse. A thumbnail cut off by the head limit is dropped instead of swallowing the tail.

**Checked:** 36 tests pass (5 new: thumbnails, formats, head/tail equals full parse, small files, cut-off thumbnail). On real files from Alex's folder (PrusaSlicer 2.2 and 2.7, Cura 5.13; 1–48 MB): correct time, filament and layer height, about 20 ms each once the file is local (the first touch of an iCloud-synced file costs a second or more).

**Next:** unchanged; GCodeKit's streaming parse stays in M1.

## 2026-12-09 (night, 7): M0 track B: the package, the test engine, schemas, CI ([h3ckman/SlicerKit#6](https://github.com/h3ckman/SlicerKit/issues/6))
**Changed:** root `Package.swift` (Swift tools 6.1+; iOS 17 / macOS 14): `SlicerKitABI` (target path `abi/`, so `sk_engine.h` stays canonical; `abi/sk_engine_check.c` holds compile-time checks because SwiftPM can't build a header-only C product), `SlicerKit` (`SlicingEngine`, `NativeEngine`, `EngineDescriptor`, capabilities, availability, `SlicingSession` with progress, cancel, one-call `slice`, `Plate`, `GCodeFile`, `PrintEstimate`, `SettingKey`; GCodeKit re-exported), `GCodeKit` (`GCodeDocument`: metadata and layers of G0/G1 moves; OrcaSlicer, PrusaSlicer, and Cura headers), `SKTestEngine` (C, MPL-2.0), 10 JSON Schemas in `abi/schemas/`, `.github/workflows/core.yml` (Linux in a digest-pinned `swift:6.4.3-noble`; macOS tests and a simulator build). 31 tests pass on macOS, also under Address and Thread Sanitizer; the simulator build passes. Linux: first checked by CI.

**Deviations from `design.md` (to fold back in M1):** `SlicingEngine` exposes `descriptor`, `availability`, and `nativeEngine` (how a session reaches the engine wasn't specified); the adapter one-liner in `design.md` doesn't compile when the vtable is visible, the working form is `NativeEngine(entryPoint: { OpaquePointer(sk_orca_engine($0)) }, …)`; added `Reason.invalidDescriptor`, `EngineDescriptor.upstream`/`.profileFormat`, `Error.alreadyProcessing` (and `Equatable`); `Configuration()` without profiles; one `sk_engine` per session for now.

**Open questions for the ABI:** who hashes the resolved settings (`engines.md` says SlicerKit, `job_result_json` carries the engine's `resolved_settings_sha256`)? `category` is in the header's setting fields but not in `engines.md`. May the progress and log callbacks be NULL? Errors don't say which object failed. Choices made in the schemas: `log_level` a string; `outputs.resolved_settings`/`preview_data` booleans; `transform` 16 numbers, column-major; thumbnails `{width, height, format}`; catalog compatibility as `compatible_printers` ids plus a printer `model`.

**Inside Claude's sandbox:** `swift build|test --disable-sandbox`; `xcodebuild … -IDEPackageSupportDisableManifestSandbox=YES -IDEPackageSupportDisablePluginExecutionSandbox=YES 'OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox'`. Not needed in CI or a normal terminal.

## 2026-12-09 (night, 6): The native engine's maintenance cost is the open question
**Changed:** `native-engine.md`: spike S15 measures what keeping our own slicer going would cost (effort per feature, validation rig, scope) before any go; OrcaSlicer stays supported behind the ABI. Forge D-32 and D-38 updated the same way.

## 2026-12-09 (night, 5): First look at angelo-hub's iOS work; native engine after the MVP
**Context:** Alex cloned angelo-hub/orcaslicer to `~/Development/orcaslicer-(angelo-hub)`: take its best parts, no co-existence. Own engine: right after Forge's end-to-end MVP.

**Findings (read-only look):** based on Orca `main` `3880f2c` (2.5.0-alpha); 28 iOS/mobile commits by Angelo Girardi since 2026-09; `deps/deps-ios.cmake` is 96 lines using CMake's own iOS support (no ios-cmake), a `DEPS_MOBILE` switch, SDK resolution for autotools recipes; 7 iOS conditions in `deps/CMakeLists.txt`, 20 in the main `CMakeLists.txt`; `build_ios_core.sh` 325 lines. They also build OpenSSL 1.1.1 (license conflict; we use CommonCrypto), embed CPython for plugins, keep a C++ mobile facade, and ship an app (AltStore PAL, App Store Connect workflows).

**Changed:** `orca-ios-fork.md` › *Prior work* (take / leave out / make ours better); SK-29 and `native-engine.md` (timing, lessons list).

## 2026-12-09 (night, 4): Survey of OrcaSlicer forks; GitHub tracking
**Context:** Alex asked which Orca forks are worth knowing or cherry-picking from, and set up GitHub Issues as the work tracker (forge D-37).

**Findings:** [angelo-hub/orcaslicer](https://github.com/angelo-hub/orcaslicer) already builds iOS through Orca's own `deps/` superbuild (`deps/deps-ios.cmake`, `ORCA_MOBILE`, `scripts/build_ios_core.sh`, `build_ios.yml`; verified the files exist; AGPL-3.0; last push 2026-10-26; ~1,300 commits behind upstream). iSteeb/OrcaPad (iPad app, shims, C bridge), Android ports (LucasCoraca, mirage2032, cl1x porting notes), and WASM builds (Muon-3D, Hiosdra/OrcaWasm) are useful references. Vendor forks are too divergent; none has a retraction cap. Summary in `orca-ios-fork.md` › *Prior work*.

**Changed:** `orca-ios-fork.md` (prior work); AGENTS.md (GitHub tracking rule; fork commits upstream-quality); `.github/` issue forms and PR template.

**Next:** review angelo-hub's work (issue in the fork) before writing the `deps/` iOS mode; contacting them needs Alex's OK.

## 2026-12-09 (night, 3): The fork becomes the build source (SK-21)
**Context:** Alex prefers putting iOS support into OrcaSlicer's own CMake in a fork (`h3ckman/OrcaSlicer`, created the same evening), keeping the step scripts only until the first build proves the recipe, and offering the result upstream.

**Changed:** SK-21 rewritten and decided; new `orca-ios-fork.md` (split of pieces between fork and SlicerKit, `ios/<tag>` branches, keep-it-targeted rule, CI in the fork and here, the learnings checklist, order); roadmap M0 items replaced; `engines.md`, `ci.md`, `orca-scripts.md`, `orca-patches.md`, and the docs index point to it. Also fixed two old step names in `orca-patches.md` that the rename missed.

**Next:** first light with the scripts (Alex's build is running); then `ios/v2.5.3` in the fork.

## 2026-12-09 (night, 2): Step files renumbered to match the steps
**Context:** Alex found the step files confusing: the build printed "Step 13" for `09f_qhull.sh` (PalmSlice's numbering).

**Changed:** `engines/orca/scripts/steps/` renamed `00_…` to `19_…` in run order (git renames, history kept); `build-core.sh`, `ci/hash-inputs.py`, the steps' own messages, and `docs/orca-scripts.md` (new old→new table) updated. Step numbers, `--from`/`--only`, sentinels, and CI are unchanged. Earlier log entries keep the old names.

## 2026-12-09 (night): Script fixes before the first engine build
**Context:** Alex is about to start `engines/orca/scripts/build-core.sh --slice ios-simulator` (Xcode 27.2 installed and selected; 41 GB free, less than the ~100 GB planned).

**Changed:** `steps/09f_qhull.sh` clones tag `2020.2` (checked with `git ls-remote`: `v2020.2` doesn't exist; `2020.2` and `v8.0.2` are the same commit). `steps/14_orca_libslic3r.sh` passes `ASSIMP_ARGS` with `${ASSIMP_ARGS[@]+"${ASSIMP_ARGS[@]}"}`, which macOS's bash 3.2 accepts under `set -u` when the list is empty (tested). `steps/09d_cgal.sh` downloads with `curl -f` to a `.part` file, so an HTTP error or an interrupted download can't pass as the zip.

**Findings:** the other array expansions are never empty (or guarded, like the patch list). With no `shim/*.cpp` yet, step 17 warns and skips, so the first run ends with dependencies and libslic3r built: first light, before the minimal shim (M0 track A).

**Next:** Alex runs the simulator slice; record each failure and fix here.

## 2026-12-09 (evening): Reality check from Claude Code
**Context:** first Claude Code pass over the seed (commit `7cfdd32`), read-only, from the session that runs the printer. Full write-up: Forge `docs/reports/2026-12-09-reality-check.md`.

**Findings:**
- Two verified bugs stop the first build: `steps/09f_qhull.sh:26` clones `v2020.2` (the tag is `2020.2`, inherited from PalmSlice); `steps/14_orca_libslic3r.sh:68` expands an empty `ASSIMP_ARGS` under `set -u`, which macOS's bash 3.2 rejects. Also `09d_cgal.sh:42` needs `curl -f`.
- The Mac has only Xcode-beta 26.0 (SDK 26.0), 43 GB free, and no ninja/automake/libtool. Install Xcode 27 and free disk before building.
- `orca-release-watch.yml` would fire on day one (upstream v2.5.3 > lock v2.4.2) and fail at the patch step: keep it off until `patches/v2.5.3` exists.
- Lost in the repo merge: `scripts/README.md`, `patches/README.md`. Stale names: `engine-build.yml` in `ci.md`, `docs/build-notes.md` in SK-03 and the patch header. No `LICENSE`/`NOTICE` files yet.
- Verified fine: `bash -n` on all scripts, every pinned tag except Qhull's, v2.4.2/v2.5.3 commits match the lock, the patch equals PalmSlice's, the ABI header compiles.
- New requirement from real prints: a retraction cap (OrcaSlicer 2.5.3 has none; Cura's fixed heat-creep jams on this printer). Fits GCodeKit as an engine-neutral post-process.

**Next:** after Mac prep: the script fixes, then `build-core.sh --slice ios-simulator`. Track B can start any time.

## 2026-12-09 (late night): One repo
**Context:** Alex prefers one clean name and created `github.com/h3ckman/SlicerKit`. He also asked that every repo keep all documentation in `docs/`, short and digestible, with root READMEs that give the overview and point onward.

**Changed:** merged SlicerKitOrca and SlicerKitPrusa into this repo: `engines/orca/` (lock file, shim, patches, scripts), `engines/prusa/` (lock file), workflows renamed `orca-engine-build.yml` and `orca-release-watch.yml` (path-filtered, `working-directory: engines/orca`, releases tagged `engine-orca-<version>-r<n>`). Scripts find the shared `abi/` through `SK_REPO_ROOT`; the inputs hash covers `abi/` at the root. Engine docs moved into `docs/` (`orca-build-notes.md`, `orca-scripts.md`, `orca-patches.md`, `prusa-build-notes.md`, `ci.md`). New `README.md` and `docs/README.md`; one `/kickoff`. SK-30 decided.

**Next:** unchanged: M0 day one, `engines/orca/scripts/build-core.sh --slice ios-simulator`.

## 2026-12-09 (late night): A native engine, explored
**Context:** Alex: with AI, why depend on other projects' slicer builds at all? Take the best of the open-source slicers and build a native engine for every platform, starting with iOS, as a third "Beta" flavor; how much would it add before or after the app, and what are the alternatives?

**Changed:** new `docs/native-engine.md`; SK-29; a native track in `roadmap.md`; a row in `engines.md` and the README; Forge D-32 and question 15.

**Findings:** counted 2026-12-09 (C/C++ lines, comments included): OrcaSlicer `src/libslic3r` ~349,000; PrusaSlicer 2.9.7 `src/libslic3r` ~216,000; CuraEngine ~94,000; inside Orca, Arachne ~7,500, supports ~20,000, infill ~19,000. PrusaSlicer's main branch (3.0) has split libslic3r into many `slic3r-*` modules.

**Next:** Alex: license and timing (question 15). Spike S15 after G1 if he says go.

## 2026-12-09 (night): Revision 3, engine-neutral core and engines as packages
**Context:** Alex: make sure SlicerKit gets finished and published (0.1 or 1.0) before the app builds on it; why not compile PrusaSlicer as well, offer both as "flavors" developers pick from, and let the app switch slicers on device; should SlicerKit start as forks of OrcaSlicer and PrusaSlicer for history and visibility; how would anyone add another slicer later ("the slicer almost becomes an iOS driver"); and plan for Android and the web up front while staying native.

**Changed:**
- Split the repo. **SlicerKit** is now the engine-neutral core: Swift API, the engine ABI (`abi/sk_engine.h`, new, compiles as C99 and C++17), GCodeKit/GCodeKitUI, the conformance kit, docs. The Orca build (scripts, patches, workflows, lock file) moved to a new **SlicerKitOrca** repo, renamed for any engine: `engine.lock.json` schema 2 (engine/upstream/toolchain/deps/binary), `engine-<version>-r<n>` releases, `OrcaEngineCore.xcframework`, `patches/<tag>/`, `shim/` + vendored `abi/`, generic CI helpers (tested with `v` and `version_` tag prefixes). A **SlicerKitPrusa** seed holds the plan and the archived PrusaSlicer recipe.
- New `docs/engines.md` (the driver model, the ABI contract, common settings, capabilities, packaging per platform, forks as workshops, conformance, adding an engine). Rewritten: `design.md` (rev 3), `decisions.md` (SK-19…SK-28), `roadmap.md` (gates G1/G2, two-track M0, M4 cross-platform proofs), `README.md`, `AGENTS.md`, `upstream.md`. Updated: `kit-conventions.md`, `on-device.md`.

**Findings:**
- SwiftPM downloads every binary target in a package's graph, even for unused products → one repo per engine. It also clones a package's whole repo → product repos can't be forks of a slicer. GitHub leaves forks out of repository search by default.
- PrusaSlicer: stable 2.9.7 (2026-11-02, commit `450d70d`); 3.0 is at alpha 15. The archived 2.9.6 iOS recipe patches only four CMake files, adds two stub sources and stub headers, and needs heatshrink and libbgcode.
- Two libslic3r forks collide when linked statically into one app; one dynamic framework per engine, exporting one symbol, avoids it (SK-22).
- Swift 6.3 includes the first official Swift SDK for Android; Swift 6.2 added official WebAssembly SDKs. Google Play requires 16 KB-aligned native libraries for apps targeting Android 15+.
- No slice-time numbers exist anywhere yet; `on-device.md` no longer implies there are.

**Decisions:** new SK-19 (engines as packages), SK-20 (core MIT, open), SK-21 (forks as workshops), SK-22 (framework per engine), SK-23 (ABI v1), SK-24 (PrusaSlicer second), SK-25 (portable core), SK-26 (publish gate, decided), SK-27 (conformance), SK-28 (vocabulary). Updated SK-01, SK-05, SK-06, SK-07, SK-09, SK-11, SK-12, SK-14, SK-16; SK-04 superseded.

**Next:** M0 runs on two tracks: SlicerKitOrca's build on the Mac (day one), SlicerKit's package skeleton with the test engine in parallel. Alex: SK-20 (MIT core), the GitHub organization name, and when to start the Prusa engine (Forge questions 13–15).

## 2026-12-09 (evening): Our own build, Apple's Kit pattern, CI on Orca releases
**Context:** Alex: stop relying on PalmSlice (save what's good, it could vanish, and stop treating it as the reference); make SlicerKit follow Apple's *Kit pattern; start building the XCFramework locally as soon as possible; can a GitHub-hosted Mac runner rebuild it when OrcaSlicer releases? Also: what guarantees on-device slicing works well?

**Changed:**
- New `scripts/` (adapted from PalmSlice's build scripts with AGPL notices: repo-relative paths, one sysroot per slice, versions from the new `core.lock.json`, pinned toolchain, CGAL version switching, Assimp step, C API, merge, XCFramework packaging), `patches/orca-v2.4.2/` (its iOS patch, frozen, first light only), `patches/README.md`, `.github/workflows/core-build.yml` and `orca-release-watch.yml`, `.gitignore`, `.shellcheckrc`.
- CI review before handover: a `lock` job fails pull requests whose engine inputs no longer match `core.lock.json`; the inputs hash leaves out notes, docs, and the CI helpers; rebuilding the same Orca tag keeps its pinned commit; the release watch lists Orca's changed dependency folders from a tree-only fetch of the two tags (GitHub's compare API stops at 300 files); workflows call scripts through `bash`; all scripts pass `shellcheck -x`.
- New docs: `kit-conventions.md`, `on-device.md`, `build-notes.md`, `ci.md`. Rewritten: `design.md` (rev 2: `SlicingSession` API, GCodePreview, distribution, CI-driven engine updates), `decisions.md`, `roadmap.md`, `README.md`, `AGENTS.md`. `upstream.md`: our scripts, CI shape, Orca's Design tab.

**Findings:**
- PalmSlice is AGPL-3.0 (Adam Dickin), so adapting its scripts and patch is allowed with notices. Full history archived as `palmslice-8090dbd-2026-11-25.bundle` (3 branches, 98 commits, 11 MB, SHA-256 `0832b82dce22869814863e5d94ffd2b48531a7031948f96ecced298415426aa5`), outside the repo.
- Its iOS patch applies cleanly to OrcaSlicer v2.4.2 but **37 of 79 hunks** fail on v2.5.3, mostly in features we drop (PrusaSlicer import extras, colour mixing). The topics we keep need about a dozen hunks redone.
- OrcaSlicer 2.5 requires **CGAL 6.2** (2.4 used 5.6) and links **Assimp**; it adds an optional parametric CAD kernel (`SLIC3R_CAD`, OCCT + SolveSpace) behind the new Design tab, which stores its recipe in the 3MF.
- GitHub can't trigger on another repo's releases, so a daily job polls. Standard macOS runners are free for public repos (3 M1 cores, 7 GB RAM, 14 GB disk, 6-hour jobs); the cache is 10 GB per repo; scheduled workflows stop after 60 days without activity.
- iOS memory: the increased-memory entitlement only helps on some devices; forum reports put iPhones near a 6 GB per-app ceiling. The archived port measured a full plate at 2.9 → 1.9 GB after instancing.

**Decisions:** SK-03 decided (we own the build; replaces vendoring), SK-15 decided (Apple's Kit pattern). Changed: SK-02 (0.1.0 on 2.5.x; first light on 2.4.2), SK-06 (`SlicingSession`), SK-08, SK-09, SK-12. New proposed: SK-16 (CI candidates), SK-17 (on-device limits), SK-18 (privacy manifest, signature).

**Next:** M0 day one: `scripts/build-core.sh --slice ios-simulator` on the Mac; fold fixes back into `scripts/`.

## 2026-12-09 (later): Built to be adopted
**Context:** Alex wants SlicerKit and Forge designed so OrcaSlicer (or Apple, or others) could adopt them: separate efforts, same vision, pipelines that would slot into Orca's organization.

**Changed:** new `docs/upstream.md`; `CLAUDE.md` content moved to `AGENTS.md` (`CLAUDE.md` now imports it, as in OrcaSlicer's repo); `design.md` (GCodeKit, platform-neutral C API, Orca-native build in M3, Catch2 C API tests, licensing); `decisions.md` (SK-13, SK-14); `roadmap.md`; `README.md`.

**Findings (from OrcaSlicer's repo and site):** volunteer-run by SoftFever and contributors, no company named; Partner Program is for printer/filament vendors; desktop only; `AGENTS.md` + `CLAUDE.md` importing it; Catch2 tests; CMake `deps/` superbuild with per-platform files; `SLIC3R_GUI`/`SLIC3R_STATIC` options; a nightly parity harness with "flat" (flattened inherits) and "raw" preset lanes; Linux arm64 builds; CONTRIBUTING asks for one-topic, tested PRs and welcomes AI tools.

**Next:** M0 includes the convention setup.

## 2026-12-09 (afternoon): Orca CLI reference and a second iOS port
**Context:** Alex pointed at Printago's OrcaSlicer CLI reference and asked to look for other Orca frontends.

**Changed:** `design.md` (golden generation with `--export-settings`, profile-resolution check, second reference for 2.5.x, open question 5), `decisions.md` (SK-02, SK-03), `roadmap.md` (M0 comparison, M2 engine update).

**Findings:**
- The CLI reference is current to OrcaSlicer 2.5.3; 2.5.0 added `--export-statistics`, `--strict`, `--repair`, `--inspect-mesh` and more, none of which exist in 2.4.2. Notes: Forge `docs/guides/orca-cli.md`.
- `--export-settings` writes Orca's fully resolved config, a good oracle for `ProfileLibrary`.
- **Orca Slicer Mobile** (SvenCarstensen, AGPL-3.0) runs OrcaSlicer 2.5.3 natively on iPad with a Flutter UI: upstream submodules pinned unchanged, iOS adjustments generated at build time, a C ABI/JSON bridge, serialized slicing. A second reference next to PalmSlice.

**Next:** M0 now includes comparing the two iOS ports.

## 2026-12-09: Consumption workflow and engine updates (Forge planning chat)
**Context:** Alex asked how to make Forge ↔ SlicerKit seamless (submodule? version pin? main?) and how OrcaSlicer updates will work.

**Changed:** `design.md` (engine binary releases vs SlicerKit versions, `core.lock.json`, day-to-day workflow with Forge, *Updating OrcaSlicer*), `decisions.md` (SK-05, SK-11), `roadmap.md` (M0, M1, M3), `CLAUDE.md`.

**Outcome:** no submodule. Forge tracks `main` (exact commit in its `Package.resolved`) and develops against this checkout through `Forge-dev.xcworkspace`. Engine binaries get their own releases (`core-<orca>-r<n>`) only when C++ inputs change; a CI check on `core.lock.json` keeps `main` consistent. PalmSlice's app target links about 35 static libraries by hand (counted from its `project.yml`).

**Next:** M0 unchanged.

## 2026-12-08: Repo planned (Forge planning chat, revision 4)
**Context:** Alex proposed making SlicerKit its own repo, consumed by Forge, with its tests and an Apple-style sample app inside it.

**Produced:** this seed (`CLAUDE.md`, `README.md`, `docs/design.md`, `docs/decisions.md`, `docs/roadmap.md`, this log).

**Findings carried over from Forge's PalmSlice review** (`forge/docs/research/landscape.md`, section J):
- PalmSlice moved from PrusaSlicer 2.9.6 to OrcaSlicer 2.4.2 on 2026-11-07 (driven by Snapmaker U1 support); its C bridge API stayed the same.
- Its app target compiles the bridge against ~13 sysroot header paths with libslic3r's defines and links each static library by hand; `scripts/11_xcframework.sh` packages only `libslic3r.a`. SlicerKit folds all of it into one binary instead (SK-04).
- `scripts/common.sh` hardcodes `$HOME/ios-sources` and `$HOME/ios-sysroot-{sim,dev}`, and `ORCA_TAG` pins the engine.
- No public GitHub repo used the name "SlicerKit" as of 2026-12-08.

**Decisions touched:** decided: SK-01, SK-02, SK-10, SK-12. Proposed: the rest of `decisions.md`.

**Next:** M0 in `roadmap.md` (it doubles as Forge's spike S7).

## Engine logs from before the merge
### 2026-12-09 (night): Repo created from SlicerKit's engine build
**Context:** SlicerKit became the engine-neutral core (SlicerKit SK-19); everything OrcaSlicer-specific moved here.

**Changed:** moved in from SlicerKit: `scripts/`, `patches/`, `.github/workflows/`, `docs/build-notes.md`, `docs/ci.md`, the lock file. Renamed for any engine: `engine.lock.json` (schema 2: `engine`, `upstream` with `tag_prefix`, `toolchain`, `deps`, `binary`), `OrcaEngineCore.xcframework` / `libOrcaEngineCore.a`, `engine-<version>-r<n>` releases, `patches/<tag>/`, `20_shim.sh` compiling `shim/*.cpp` against the vendored `abi/sk_engine.h`, `ci/latest-upstream-release.sh` and `ci/use-upstream-version.sh` (tag prefixes `v` and `version_`), workflow inputs `upstream_tag`/`upstream_commit`. Dependencies now default to `~/Development/SlicerKit-deps/orcaslicer`. Added `shim/include/` (entry header with a forward-declared table, module map `COrcaEngineCore`) and a packaging recipe for the dynamic framework (`docs/build-notes.md` › *Packaging*). Corrected the build notes: iOS apps can embed their own dynamic frameworks.

**Checked:** shellcheck and actionlint clean; the CI helpers tested in a scratch copy (same-tag rebuild keeps the commit; new tags copy the newest series and library list; `v2.5.10` sorts after `v2.5.3`; PrusaSlicer-style `version_` tags; the inputs hash ignores notes and docs but sees shim and step changes); the ABI header compiles as C99 and C++17.

**History before this repo:** SlicerKit's `docs/session-log.md`, entries up to 2026-12-09 (evening).

**Next:** M0 Track A: start `scripts/build-core.sh --slice ios-simulator` on the Mac; first light on 2.4.2; the minimal shim; then the 2.5.3 port in the fork workshop.

### 2026-12-09 (night): Seed created
**Context:** Alex asked to compile PrusaSlicer as well as OrcaSlicer and let developers and users choose between them (SlicerKit SK-19, SK-24).

**Changed:** this seed: `README.md`, `AGENTS.md`, `CLAUDE.md`, `engine.lock.json` (PrusaSlicer `version_2.9.7`, commit `450d70d`; dependency versions from the archived iOS recipe, LibBGCode matched to 2.9.7), `docs/build-notes.md`.

**Findings:** the archived 2.9.6 recipe patches only four CMake files and adds two stub sources and stub headers; PrusaSlicer 2.9.7's own dependency recipes pin older versions of several libraries than the iOS recipe used (table in `docs/build-notes.md`); 3.0 is at alpha 15.

**Next:** nothing until gate G1. Then M2: the repo from SlicerKitOrca's layout, the fork workshop, first light.

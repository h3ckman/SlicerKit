# Our own engine

_Status: **decided** (SK-29; Alex, 2026-12-10): we write our own engine from scratch and **start now**, in parallel with SlicerKit 0.1 and Forge's beta. It becomes the default engine for every plate whose settings it supports as soon as N1 lands, with a G-code guard and Orca as the automatic fallback, and then the Forge apps' on-device engine in the App Store (Forge D-32, D-38). License **AGPL-3.0 or commercial** (dual licensing), written clean-room (Alex, 2026-12-10, Forge D-32); the project holds the rights, so it's also the cleanest route to App Store and paid builds (Forge D-38)._

**N0 landed (2026-12-10, [h3ckman/SlicerKit#7](https://github.com/h3ckman/SlicerKit/issues/7)):** a Rust workspace in `engines/native/` (library, CLI, `sk_engine.h` as a macOS `cdylib`), walls-only and spiral vase, Klipper and Marlin; results and what's next in *N0 results* below and in [`engines/native/README.md`](../engines/native/README.md).

**Contributions and location (Alex, 2026-12-10):** the code lives in **`engines/native/`** in this repo, with its own `LICENSE` (AGPL-3.0, with the commercial option) and README calling out the difference: outside contributions there take the **Forge CLA** (a licence grant, no assignment; Forge D-23, D-32), while the rest of SlicerKit keeps the DCO. The CLA bot checks only pull requests that touch that folder. Because contributors grant the rights, the licence of future versions can change later without moving any code; released versions keep the licence they were released with.

## The idea
Alex's question: with AI writing much of the code, why keep depending on other projects' slicer builds? Build our own slicing engine, natively, for every platform, starting with iOS, taking the best of the open-source slicers. It would be SlicerKit's third flavor, **Native (Beta)**, beside the OrcaSlicer and PrusaSlicer engine packages. The engine-neutral design already makes room for it: a native engine is one more package that implements `SlicingEngine`.

## What we'd be taking on
Size of the engines we'd be measured against (lines of C/C++ including comments and blank lines, counted 2026-12-09):

| Engine core | Lines |
|---|---|
| OrcaSlicer `src/libslic3r` (main) | ~349,000 |
| PrusaSlicer 2.9.7 `src/libslic3r` | ~216,000 |
| CuraEngine (`src` + `include`) | ~94,000 |
| Inside Orca: variable-width walls (Arachne) · supports · infill | ~7,500 · ~20,000 · ~19,000 |

- **Writing code is the smaller part.** The rest is a decade of print-tested choices (seams, overhangs, bridges, supports that come off cleanly), robustness on broken real-world meshes, the meaning of hundreds of settings, and profile libraries (Orca's covers about 1,000 printers).
- **AI shortens the writing, not the printing.** Every quality question needs real prints, and there's one printer.

## Only worth it if it's different in kind
A rewrite of libslic3r in another language would be a younger libslic3r. A native engine earns its place with what the upstream engines structurally can't offer:

| | Upstream engines (Orca, Prusa) | Native engine |
|---|---|---|
| License | AGPL-3.0, passed on to every app that links them, held by hundreds of authors | AGPL-3.0 or commercial, held by the Forge project: our own builds and paying licensees aren't bound by the AGPL |
| Size and build | Tens of MB; Boost, CGAL, TBB; hours to build | One language (Rust favoured, or Swift) plus a few permissive libraries; minutes to build |
| Platforms | Ported per platform, with patches | One codebase built natively for Apple platforms, Android, and the web (WebAssembly) |
| Memory | The whole print in memory | Built for phones: layer at a time, streaming, bounded memory |
| Interaction | Batch slices | Incremental: re-slice only what changed; previews update while you drag a setting |
| Settings | Each slicer's own hundreds of keys | SlicerKit's common settings are its native vocabulary; anything else is added on purpose |
| Print quality | Mature | Starts behind; measured, not assumed |

If the engine ends up AGPL anyway (because it ports upstream code), most of these shrink to "small and incremental", and improving the upstream shims would be the better investment.

## First targets: where libslic3r can't follow (Forge D-32)
1. **Our engine makes the final G-code early,** for every plate whose settings it supports (N1), with Orca as an automatic fallback for the rest (below). No long "drafts only" phase.
2. **Instant previews while dragging a setting,** from the same engine that makes the final G-code, so the preview is the print.
3. **Quick time and filament estimates**, e.g. for Discover's "fits your printer".
4. **Streaming slices with bounded memory** for huge models on phones.

## License: AGPL-3.0 or commercial, clean-room (decided)
**Alex, 2026-12-10 (Forge D-32), replacing the earlier MPL-2.0 choice:** the engine is **AGPL-3.0 for everyone, or a commercial licence from the Forge project** (dual licensing, like Qt or MySQL). Open-source apps use it freely; closed apps and printer makers buy a licence; Forge's own App Store and paid builds use it under the project's own rights (every contribution comes in under the CLA, and the code is written clean-room with no third-party copyleft code). It restricts others more than SlicerKit's MPL core does, on purpose: this is where the sauce is. Our engine has its own copyright, so being AGPL like Orca brings none of Orca's App Store issue for our builds.
- **Clean-room.** Implement from published papers, documented behavior, and permissively licensed sources: Clipper2 for polygon clipping and offsetting (Boost Software License), Manifold for mesh booleans and cross-sections (Apache-2.0), Kiri:Moto as a reference (MIT, with attribution). **The line (Alex, 2026-12-10): never copy, translate or port AGPL code into our engine.** Getting close is fine as long as we don't cross it. Allowed: papers, documentation, how slicers behave, their settings and profiles as facts, and the G-code they produce (see [`engines/profiles.md`](engines/profiles.md) › *Settings → G-code*); reading upstream code to understand a behaviour. Not allowed: pasting, line-by-line translation, porting a function, or keeping AGPL code open beside the file being written. Practical guard: write the algorithm's spec first (in words, with its source), then the code from the spec. The hard parts have published methods: variable-width walls (Kuipers et al., 2020, the paper behind Arachne), tree-like supports (Vaněk et al., "Clever Support", 2014), gyroid and other minimal-surface infills (closed-form math).
- **Not chosen: AGPL, porting freely.** Translating proven upstream algorithms would reach good prints faster, but the engine would be AGPL like the others, and the table above mostly collapses.
- Models are trained on public code, so "clean-room" with AI means provenance discipline (a written spec per algorithm with its paper, reviews for similarity to upstream code), not a guarantee. Not legal advice.

## Goals, IP and shape (Alex, 2026-12-10)
- **What "different in kind" means here:** much smaller and much faster than libslic3r, on every platform, with the same or better features. Parity comes in order: everyday prints first (walls, infill, supports, seams for PLA and PETG); Orca keeps carrying the apps behind the same interface until the scoreboard says ours matches it.
- **Copyright versus patents:** copyright protects code, not ideas; clean-room (the line above) handles that. Patents can cover a technique however it's written, for every slicer alike: implementing from published papers and long-established methods (prior art), dated design notes per algorithm, the AGPL's and the CLA's patent grants, and a lawyer's patent check on headline features before anything is sold.
- **Where the "sauce" lives:** the engine is open source (AGPL-3.0) but closed use needs a paid licence, and the CLA keeps the rights with the project. What's ours alone: the apps' polish, the tuned profile library and the print-records data behind it, hosted services, the brand, and speed. Work can be developed privately and published at release.
- **Native:** Rust compiles through LLVM to native ARM64 code like Swift and C++, with no virtual machine and less runtime than Swift; it ships as an XCFramework, as Firefox, 1Password and Signal do on the App Store. "Native" for the UI stays SwiftUI and Compose; the engine is the shared core underneath (Forge D-29).
- **Shape: library and CLI first.** A library crate plus a command-line tool (benchmarks, CI, the scoreboard, and later the hub instead of Orca's CLI), then `sk_engine.h` for SlicerKit, then a package per platform. Other shared compute pieces (mesh import, repair, decimation, G-code analysis) can join the same core when they're needed; everything platform-specific stays Swift or Kotlin.

## Language: Rust favoured, decided by benchmark (updated 2026-12-10)
The engine sits behind the same C interface as the C++ engines (`sk_engine.h`), so its language is invisible to apps; what matters is speed, size and reach.

| | Rust | Swift |
|---|---|---|
| Hot loops | C++-class speed by default: no reference counting, no hidden copies; bounds checks the optimiser mostly removes | Close to C++ only when written carefully (structs, unsafe buffers, `Span`, no classes in hot paths); idiomatic Swift pays for reference counting and per-access checks, often 1.5–3× slower in allocation-heavy code (forum reports, not a benchmark of ours) |
| Data parallelism | `rayon`: parallel iterators, work stealing, mature | Task groups or Dispatch; fine, more overhead per task |
| Memory | No runtime, no per-object headers; predictable | Reference counting and object headers; predictable enough on Apple |
| As a binary | A static or dynamic library with a C ABI (`extern "C"` + a generated header): exactly the shape of today's engines | Possible (`@_cdecl`), but carries the Swift runtime off Apple platforms |
| iOS, macOS | Mature targets (device and simulator), packaged as an XCFramework | Native, best tooling |
| Android | Mature (NDK targets, `cargo-ndk`); used in shipping apps (Firefox, Signal's `libsignal`) | Official since Swift 6.3 (March 2026), young; the runtime is bundled (tens of MB with Foundation's ICU; reported, not measured by us) |
| WebAssembly | The most mature Wasm language (`wasm-bindgen`, threads, small binaries) | Official since 6.2; full Swift several MB, Embedded Swift ~150 KB but without `String`/Codable (reported) |
| Bindings | One core → Swift and Kotlin bindings generated (`UniFFI`, Mozilla), JS via `wasm-bindgen` | Swift on Apple; Kotlin through `swift-java` |
| Geometry ecosystem | `i_overlay` (polygon booleans and offsets, pure Rust), `glam` (SIMD vectors), `rayon`, Manifold and meshoptimizer through C | Clipper2 and Manifold through C++ interop; `simd` built in |
| Build and CI | `cargo`: minutes, no CMake or Boost | SwiftPM: minutes |
| Cost to us | A second language beside Swift (the C++ engines already are one); Claude writes most of it; the borrow checker turns data races into compile errors | One language with SlicerKit and the apps |

**Why Rust is favoured:** the engine's whole job is hot loops, it must run well on low-end Android phones and in browsers (where Rust is strongest and Swift youngest), it ships as a small C-ABI library exactly like today's engines, and the same core can later serve mesh work (import, repair, decimation) on every platform. **What Swift would keep:** one language with the rest of SlicerKit, and the best Apple tooling.

**N0 checks for a showstopper (it no longer gates the choice):** the same kernels in both languages (slice a 1M-triangle mesh into 0.2 mm layers; offset walls; generate gyroid infill; order paths), measured for time per stage, peak memory, binary size and cold start on a low-end Android phone, an iPhone at the device floor, an M-series iPad and a browser. Rust is the plan; it changes only if the check finds a real showstopper. Algorithms and the incremental design matter more than the language; the benchmark keeps that honest.

## Fast everywhere: never the bottleneck (Alex, 2026-12-10)
The engine must be quick on a wide range of hardware, from phones to browsers, not only on the newest iPad. What we want from day one:
- **Data-oriented hot paths:** integer coordinates (as Clipper2 uses), contiguous arrays of plain values (structure of arrays where it pays), no reference counting or allocation inside hot loops, SIMD for the geometry kernels.
- **Parallel by layer:** layers and regions sliced concurrently, with thread caps that follow the device's thermal state and battery.
- **Streaming and bounded memory:** a layer at a time through the pipeline, G-code written as it's produced, a memory budget per device class; big models degrade gracefully instead of being killed.
- **Incremental like a build system:** each stage (slice → regions → walls → infill → supports → paths → G-code) caches its output keyed on its inputs, so changing infill doesn't redo walls and dragging a setting re-slices only what changed. That's the instant preview no libslic3r-based slicer can offer.
- **Measured on every commit:** the scoreboard (Forge D-41) records time and peak memory per stage and per device class (low-end Android, the iPhone floor, iPad, Mac, WebAssembly), with budgets that fail CI when exceeded.
- **GPU only where it clearly wins:** for example distance fields or overhang detection through Metal or WebGPU compute, behind the same stage interface, with a CPU path always present.

## GPU compute, benchmarked (Alex, 2026-12-11)
Slicing a mesh into layers (triangle–plane intersection), offsetting perimeters, and filling infill are data-parallel, so the engine's hot loops get a GPU path where it pays: Metal compute on Apple platforms, Vulkan or WebGPU elsewhere, behind the same Rust interfaces with the CPU path as the reference. Every GPU stage must produce the same G-code as the CPU path (the conformance kit and GCodeGuard decide), and is only switched on where the benchmark shows a win. A benchmark set of large models (several million triangles, big plates of minis) runs CPU vs GPU vs Orca on the scoreboard; expectation: the GPU wins on big meshes, while small parts stay on the CPU where launch overhead dominates.

## Old and low-end hardware (2026-12-10)
**The OS minimum doesn't filter the at-risk devices.** iOS 27 runs on the same iPhones as iOS 26: the iPhone 11 and the 2nd-generation SE (A13, 3–4 GB) and everything newer ([AppleInsider](https://appleinsider.com/articles/26/06/08/ios-27-keeps-iphone-11-and-newer-compatibility), June 2026). Forge's full-feature floor is A17 Pro / M1 with 8 GB (Forge D-26); everything between those, iPhone 11 to iPhone 15, has 3–6 GB, and Android and browsers go far lower. Those are the devices our engine should serve best, because libslic3r serves them worst.
- **Memory is the wall, not the CPU.** iOS and Android kill apps well below the RAM on the box, and a 4 GB phone leaves a slice perhaps 1–1.5 GB (to be measured). Streaming a layer at a time with a per-device memory budget is what keeps them working; the engine reads the budget from the platform (`os_proc_available_memory` on iOS, `ActivityManager.MemoryInfo` on Android, the Wasm memory limit in browsers).
- **Heat:** older chips throttle on long slices. Thread caps follow thermal state, and a long slice can drop to fewer threads rather than slow the whole phone.
- **Degrade, never fail:** above the budget, the engine says what to do (fewer objects per plate, coarser preview, slice on the hub or a Mac) instead of being killed mid-slice. Previews use decimated meshes; G-code is written as it's produced.
- **Fixtures per class:** the scoreboard (Forge D-41) runs the same plates on an iPhone 11-class device, a 4 GB Android phone and a browser, next to the floor devices, with budgets that fail CI.
- **What else becomes the bottleneck when slicing is fast:** viewing big meshes (scans and minis at 1–5 M triangles; decimate for display, keep the full mesh for slicing), the G-code preview (millions of segments; GCodeKitUI's renderer), importing and repairing meshes (large STLs, 3MF unzip, broken scans), one memory budget shared by viewer, engine and preview, and I/O (iCloud downloads, Wi-Fi uploads). A Rust core could also own mesh import, repair, decimation and levels of detail, shared by every platform.

## Architecture
A pipeline of replaceable stages over one intermediate representation (IR): layers → regions → paths, each path with width, height, speed, and feature type. Stages can be improved, swapped, and tested alone, and the IR is what GCodeKit's preview and Forge's Compare view already understand.

| Stage | First version | Later |
|---|---|---|
| Mesh | Load, check, repair, decimate to the triangle budget (Manifold) | — |
| Slice | Cross-section each layer into polygons | Adaptive layer heights |
| Regions | Perimeter, top/bottom solid, sparse, overhang, bridge areas | — |
| Walls | Fixed-width offsets (Clipper2) | Variable-width walls |
| Infill | Rectilinear, grid, gyroid | Lightning, adaptive cubic |
| Supports | — | Normal, then tree |
| Paths | Ordering, seams (aligned, rear), travel that avoids crossing walls, retraction, z-hop | Smarter seams |
| Motion | Speeds by feature, cooling and minimum layer time | Overhang slowdown, pressure-advance-aware planning |
| G-code | Klipper dialect with `EXCLUDE_OBJECT`, metadata header, thumbnails; time from a kinematic model | Marlin and RepRap dialects, arcs |

In Rust, it exports `sk_engine.h`'s C entry point like the C++ engines (one library per platform: an XCFramework for Apple, `.so` files in an AAR for Android, a Wasm module for the web), so SlicerKit loads it like any engine, with no Boost or CMake involved. In Swift, it would implement `SlicingEngine` directly on Apple platforms and export the same C entry point elsewhere. Either way it ships as `SlicerKitNative`; its code lives in `engines/native/` (decided 2026-12-10). **N0 as built:** polygon offsets and booleans come from `i_overlay` (pure Rust, MIT) rather than Clipper2 through C, so the build has no C++ at all; Clipper2 stays an option if `i_overlay` falls short.

## Milestones: fast, with a safety net (Alex, 2026-12-10: "swing for the fences")
| | Goal | In Forge | Prints that confirm it |
|---|---|---|---|
| **N0** (days) | The Rust library and CLI, `sk_engine.h`, mesh → layers → walls; spiral vase and walls-only modes; Klipper and Marlin G-code; a quick Swift-vs-Rust check that only looks for a showstopper | Selectable engine for vase and shell prints | A vase; a 20 mm cube shell |
| **N1** Everyday (weeks) | Walls, top/bottom, rectilinear/grid/gyroid infill, skirt and brim, retraction and z-hop, travel that avoids crossing walls, cooling and fan, pressure advance, time and filament estimates | **The default engine** for every plate whose settings it supports; Orca slices the rest, automatically and labelled | Calibration cube, retraction test, a box with a lid, a boat-style benchmark of our own |
| **N2** Quality | Seams (including scarf), overhang slowdown, bridges, ironing, adaptive layers, normal supports, arc fitting | Default for more plates | Overhang and bridge tests; a 0.12 mm mini without supports |
| **N3** Advanced | Variable-width walls, tree supports, multi-material, more printers | Orca needed only for what's left | Minis with tree supports |

### N0 results (2026-12-10)
- **Size and pace:** about 5,200 lines of Rust plus 2,000 lines of tests, written in one session, test-first from nine spec pages (`engines/native/docs/`). 115 tests (property tests included), 96% of lines covered, 100% for the G-code writer and the checks. The release library is 1.2 MB with one exported symbol; the CLI 1.3 MB.
- **Against OrcaSlicer 2.5.3's CLI** on an M3 Max, same model and settings (`engines/native/bench/results/`; Orca's time includes starting the app, so it's an upper bound):

  | Plate | Ours: time, peak memory | Orca: time, peak memory | Filament, ours / Orca | Moves, ours / Orca |
  |---|---|---|---|---|
  | `cube_20mm` shell, 100 layers | 1.8 ms, 5.5 MB | 87–460 ms, 64 MB | 531 / 531 mm | 1,109 / 1,010 |
  | `cylinder_20x30mm` shell, 150 layers | 29–32 ms, 8.3 MB | 235–303 ms, 90 MB | 623 / 623 mm | 56,267 / 29,110 |
  | 80 mm vase, 400 layers | 55 ms, 9.7 MB | 223–261 ms, 106 MB | 2,550 / 2,588 mm | 77,843 / 40,904 |
- **Every file passes the checks,** ours and Orca's (Orca's with speed warnings: it asks for Z moves at travel speed and lets the firmware clamp them).
- **Our time model agrees with Orca's estimator on Orca's own files** (647 s against Orca's 645 s for the cube), but Orca's files take about twice as long as ours for the same settings. Why (cooling slowdown or speed defaults the comparison doesn't map yet) is an N1 item, and so are our walls having about twice Orca's vertices (the offset adds points at corners: simplify before writing).
- **Not done in N0:** the Swift-vs-Rust kernel check (nothing in N0 suggested a showstopper), iOS/Android/Wasm packages (iOS needs `rustup` targets; Homebrew's Rust has none), and prints of the vase and cube shell on the Ender (the G-code is ready: `sk-native slice fixture:vase …`).

Rough sizes, to be replaced by N0's numbers: N0 days, N1 weeks, N2 a month or two, N3 open-ended. "Good on everyday prints, with the advantages above" ships first; full parity with Orca isn't the bar for being the default.

## The safety net: fallback, not a waiting room
What lets our engine be the default early, safely:
1. **A G-code guard** (in GCodeKit, MPL-2.0, engine-neutral) checks every file before it's sent, ours or Orca's: inside the bed and build volume, no move below the current layer while printing, temperatures within the machine's and material's limits, heating before extruding, extrusion per millimetre within sane bounds, speeds and accelerations within the machine's limits, a complete start and end, no malformed numbers. A failure blocks sending, says why, and offers the fallback.
2. **Automatic fallback:** each engine publishes the settings and features it supports. A plate using anything ours doesn't support is sliced by Orca instead, labelled so you know; "Slice with Orca instead" is always one tap away.
3. **What good G-code looks like** comes from the settings → G-code study ([`engines/profiles.md`](engines/profiles.md)): per setting, the instructions the established engines produce. Our engine is tested against that spec and the guard's limits come from it.
4. **Shadow comparison** (opt-in, early months): now and then the same plate is also sliced by Orca in the background and compared by GCodeKit (volume per layer, wall coverage, travel, time); a large divergence is flagged with the plate so we can fix it.
5. **Troubleshooting:** every print record names the engine and version (Forge's `slice.json`), so a failed print can be re-sliced with Orca in one tap and compared.

## Testing: test-first from the first commit (Alex, 2026-12-10)
Every stage is written test-first, so the engine starts with near-complete coverage and stays there.
- **Unit tests per stage** (slice, regions, walls, infill, supports, paths, motion, G-code), written before the code, from the stage's spec.
- **Property tests** (`proptest`): invariants that must hold for any input, e.g. walls stay inside the slice outline, extruded volume tracks model volume, no travel crosses a perimeter when avoidance is on, every move stays inside the build volume. The G-code guard's rules are properties too.
- **Golden tests** (`insta` snapshots) on our reference models: G-code is compared by GCodeKit's measurements, not byte for byte, so harmless changes don't fail and real ones do.
- **Spec tests** from the settings → G-code study ([`engines/profiles.md`](engines/profiles.md)): for each setting, the instructions it must produce.
- **Fuzzing** (`cargo-fuzz`) of mesh import and slicing with broken meshes.
- **Coverage** measured in CI (`cargo-llvm-cov`): 100% of lines in the G-code writer and the guard, 95% elsewhere; a drop fails the build.
- **Prints** confirm each milestone (below); tests make sure they stay fixed.

## Validation
- **Prints** on the Ender, recorded through Forge's own print records (photos, outcome, notes); a fixed test-print set per milestone.
- **The scoreboard tracks it** (Forge D-41): native against Orca on the same fixtures, measured by CI on every commit and published with each release. It informs which plates our engine handles by default; it doesn't hold the engine back from shipping.
- **Differential checks** against Orca and Prusa on the shared fixtures: SlicerKit's conformance kit, plus metrics computed by GCodeKit (extruded volume against model volume per layer, wall coverage of each slice outline, overhang angles, travel and retraction counts, time and filament). Forge's Compare view shows the same plate from two engines side by side.
- **Robustness:** mesh fuzzing; budgets on the floor device.

## Settings and profiles
- SlicerKit's common settings are the engine's native settings; every extra setting is added on purpose, with a schema entry.
- Printer definitions import from Orca and Prusa profiles through the common mapping (bed, limits, retraction). Start and end G-code use each slicer's own template language, so they need a translator, or Klipper macros (`START_PRINT` with parameters) that sidestep most of it.

## When: start now, in parallel (Alex, 2026-12-10)
- **Not after the MVP any more.** N0 starts now, beside SlicerKit 0.1 and Forge's beta, in its own sessions. It never blocks either: Orca carries the beta, and our engine becomes the default for supported plates as soon as N1 lands.
- **The limit isn't typing.** Claude writes the code; the speed limits are the guard, the fallback and real prints, which is why they come first and stay.
- **Pivot completely?** No: the engine sits behind SlicerKit's ABI, so it slots in without touching the app. Orca stays as the fallback and for comparison; PrusaSlicer as a second upstream engine (G2) becomes optional.

## What we'd do differently (filled in while integrating Orca)
_One line per lesson, with the date: memory peaks, slow stages, settings that confuse, features nobody uses on a phone, APIs we wished libslic3r had._
- 2026-12-10: libslic3r keeps directories, logging and some lookup tables in process-wide globals, so two engine instances can't differ in them. Keep all state in the engine object.
- 2026-12-10: The defaults Orca hands out aren't safe to parse into (enum lists lose their value tables). Defaults should be plain data, always complete.
- 2026-12-10: A setting as basic as the bed temperature hangs on a plate type that printer profiles rarely set. Every value a print depends on should come from the printer, filament or process the user picked, never from a hidden global default.
- 2026-12-10: A 20 mm cube slices in 0.04 s on the simulator, and resolving a profile takes 2 ms, but indexing two vendors' profiles takes 0.6 s: profile indexing, not slicing, is the first thing to cache.

## Alternatives
1. **Upstream engines only** (Orca, Prusa), contributing upstream. Least work; AGPL and heavy builds for good.
2. **Invest in the shims instead:** incremental re-slicing, streaming, and memory budgets inside the upstream engines (partly planned).
3. **Native as a draft engine only** (N1): instant previews without needing print-quality parity.
4. **A full native engine** (this page).

They stack: 1 now, 3 as the first native payoff, 4 if the numbers say so.

## Open questions (Forge's [open questions](https://github.com/h3ckman/forge/blob/main/docs/decisions/questions.md), question 15)
1. ~~License~~: AGPL-3.0 or commercial, clean-room (2026-12-10; was MPL-2.0 earlier the same day).
2. ~~Timing~~: the spike right after the MVP (2026-12-09).
3. Name: `SlicerKitNative`, shown in apps as "Native (Beta)"?

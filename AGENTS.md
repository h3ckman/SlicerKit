# AGENTS.md — SlicerKit

Instructions for coding agents in this repo (Claude Code reads them through `CLAUDE.md`). Keep this file short; the detail lives in `docs/`.

## What this is
**SlicerKit** is the engine-neutral core of a family of Swift packages that slice 3D models into G-code on iPhone and iPad (Mac next), on device. It defines the Swift API, the C ABI every slicer engine implements (`abi/sk_engine.h`), G-code parsing and preview, and the conformance kit. **The core contains no slicer engine.** Engines live in this same repo under `engines/<id>/` (OrcaSlicer in `engines/orca`, PrusaSlicer in `engines/prusa`) and ship as their own products (`SlicerKitOrca`, `SlicerKitPrusa`), each with its own license, lock file, scripts, and binary release (`docs/engines.md`).

**Scope (Alex, 2026-12-11):** slicing, and the G-code that comes out of it: engines and their ABI, profiles and settings, G-code reading, checking (GCodeGuard) and previewing (GCodeKitUI), conformance and the scoreboard. 3D viewing (camera, gestures, overlays, and drawing, the wgpu G-code renderer included) is not here: it's ViewportKit (`h3ckman/ViewportKit`, forge D-52, D-55, D-56). GCodeKit produces the move buffer ViewportKit's spec defines, and `GCodeKitUI`'s wgpu path draws it with ViewportKit's G-code layer; it draws with that layer by default (SK-32), with its own Metal renderer as the fallback. Anything that isn't about slicing or G-code goes elsewhere.

It's shaped like an Apple framework (`docs/kit-conventions.md`), independent of the OrcaSlicer project and Prusa Research, and built so those projects could adopt pieces of it (`docs/upstream.md`).

Read first: `docs/design.md` → `docs/api.md` → `docs/engines.md` → `docs/kit-conventions.md` → `docs/decisions.md` → `docs/roadmap.md`.

## Start of every session
1. Read the files above and the open issues for the work.
2. Before changing anything, write down your reading of the task, a short plan, and anything in the docs that looks wrong or out of date. Check claims about versions and tools against the real environment (`swift --version`, `xcodebuild -version`, the files on disk), not the docs. Plan mode is a good place for this.
3. Keep to the order in `docs/roadmap.md` unless Alex says otherwise. The cross-repo plan and the handoff rules are in forge's `docs/guides/working-with-claude.md`; `/kickoff` runs this checklist.

## Layout
| Path | What |
|---|---|
| `Package.swift` | Products `SlicerKit`, `SlicerKitABI`, `GCodeKit`, `GCodeKitUI`, `SlicerKitConformance` (M0/M1) |
| `abi/` | `sk_engine.h` (the engine ABI, MPL-2.0), `schemas/` (JSON Schemas for the ABI documents, M1) |
| `Sources/SlicerKit/` | The Swift API: `SlicingSession`, `SlicingEngine`, `NativeEngine`, profiles, common settings, schema; `PrivacyInfo.xcprivacy`, `Localizable.xcstrings`, DocC |
| `Sources/GCodeKit/`, `Sources/GCodeKitUI/` | G-code parsing (portable) and the SwiftUI preview. **MPL-2.0, no AGPL-derived code** |
| `Sources/SlicerKitConformance/` | The test suite every engine runs, with its fixtures |
| `Tests/TestEngine/` | `SKTestEngine`: a tiny MPL-2.0 engine in C for tests (deterministic fake G-code) |
| `Tests/` | Swift Testing for the core, GCodeKit, and GCodeKitUI (Apple only) |
| `engines/<id>/` | One folder per engine: `engine.lock.json` (upstream release, fork commit, published binary), `shim/` (the C++ ABI shim and its CMake project, which includes the fork's build), `Sources/` (the Swift adapter), `Tests/`, `scripts/` (build, package, smoke test, CI helpers). Docs: `orca-build-notes.md`, `orca-fork.md`, `prusa-build-notes.md` |
| `viewportkit.lock.json` | The ViewportKit release whose `ViewportKitRender` product GCodeKitUI's wgpu path depends on (patch releases follow), and the commit `scripts/build-viewportkit-render.sh` builds for CI's parity runs |
| `.github/workflows/` | One build workflow and one release watch per engine, triggered only by changes in its folder (`docs/ci.md`) |
| `Examples/SlicingModels/` | Apple-style sample project (*Slicing models on iPhone and iPad*); depends on this package by relative path; has a preview benchmark screen |
| `docs/` | `design.md`, `api.md`, `engines.md`, `kit-conventions.md`, `on-device.md`, `upstream.md`, `native-engine.md` (design as it stands); `decisions.md`, `roadmap.md`, `log/` (one file per month), `benchmarks.md` (working notes); `plans/` (plans spanning sessions, finished ones in `plans/done/`) |

## Working agreements
- **Decisions:** check `docs/decisions.md` (SK-xx) before architectural choices; update an entry when you change it. **No session log** (forge D-46): what a session learned and its cross-repo notes go in the issue's closing comment (`track.py close`), version bumps in the PR's release note, open questions in issues. **Roadmap:** tick `docs/roadmap.md`.
- **Docs pass:** End every session with a docs pass on what you touched (D-46): status lines, links, finished plans to `docs/plans/done/`. Docs follow forge's layout, rules and templates (`../forge/docs/README.md`); `python3 ../forge/tools/docs/check.py .` checks them, and CI runs it. The docs check runs before every commit (`.githooks/pre-commit`; turn it on once per checkout with `git config core.hooksPath .githooks`; it needs forge cloned beside this repo): broken links and merge markers block the commit; read its warnings (related docs, status, drift) and fix what applies.
- **Engine work (`engines/<id>/`):** changes to the upstream slicer go in its fork (h3ckman/OrcaCore, branch `core/<tag>`), one topic per commit, guarded so desktop builds are unchanged, in the upstream's message style; `engine.lock.json` pins the fork commit. SlicerKit-specific code (the shim, packaging) stays here. Each binary exports only its entry symbol; a released binary is never rebuilt under the same name.
- **Engine-neutral, always:** nothing here may depend on one engine. Engine-specific logic goes in that engine's C++ shim, not in Swift here. If a feature needs a capability, check `descriptor.capabilities` and fail with `.unsupported`.
- **Portable core (SK-25):** no SwiftUI, UIKit, AppKit, Metal, or other Apple-only frameworks in `SlicerKit` or `GCodeKit`; UI goes in the `*UI` products. Guard Apple-only calls (`os_proc_available_memory`) with `#if canImport(Darwin)`. The Linux CI job must stay green.
- **ABI changes** (`abi/sk_engine.h`): minor versions only append to the table; update the JSON Schemas and the conformance kit in the same change; note it in `docs/engines.md` and the release note; engines adopt it in their own repos.
- **Apple's Kit pattern for every public API:** find the Apple API with the same shape and follow it; run the checklist in `docs/kit-conventions.md`.
- **Comments in code say how it is and why, or nothing.** No history, status, plans or "changed from X" notes in functional code: those belong in commits, issues, `docs/plans/` and decisions. A comment may link the issue or decision that explains a non-obvious *why*.
- **Track the work in GitHub (D-37, `forge` `docs/guides/github.md`):** every chunk of work has an issue in the repo where it lands (template, labels, milestone, the "Forge" Project), opened or found before the work starts. Commit messages reference it (`Refs h3ckman/<repo>#N`; `Fixes …` when it's done), any decision links it, and it closes with a short outcome comment (what changed, what we learned, follow-ups). Commits, issues, PRs and docs tell the same story; there is no session log (forge D-46). Do it with `~/Development/forge/tools/github/track.py` (open, start, note, close); Claude's `track-work` skill has the steps and the formats. Push branches as `feat/…`, `fix/…`, `docs/…`, `chore/…` (Conventional Commits types) and merge with the PR title as the subject, never the branch name.
- **Release note in every PR (forge D-57, forge `docs/guides/releases.md`):** fill the PR template's `release-note` block with one line per change for the people who use it (`New:`, `Improved:`, `Fixed:` or `Under the hood:`), or `none`. The required `release-note / check` enforces it; release notes and `CHANGELOG.md` are built from these lines with forge's `tools/release/notes.py`.
- **Commits in the OrcaSlicer fork are upstream-quality** (SK-21): one topic per commit, OrcaSlicer's message style (check its `git log`), guarded so desktop builds are untouched; its issues live in the fork (`h3ckman/OrcaCore`).
- **Keep the repos in sync:** when a change here affects another repo (forge, forge-ios, forge-android, SlicerKit, ViewportKit: docs, decisions, paths, shared settings), update that repo in the same session and say so in the issue's closing comment.
- **App-agnostic:** no printer networking, project folders, or app UI. SlicerKit never touches the network.
- **Use as much or as little as you want (forge D-36):** each product is usable alone: the core with any engine, an engine package without the others, `GCodeKit` without slicing (parse or preview any G-code), the `*UI` products optional. Never make one product require another that an app may not use.
- **On-device limits are part of the feature:** anything that grows with model size gets an estimate, a budget, or a cancel path (`docs/on-device.md`).
- **License boundary:** everything here is written from scratch for SlicerKit. Never paste code from AGPL sources (OrcaSlicer, PrusaSlicer, archived iOS ports) into this repo.
- **Every public API change** gets a test, a DocC update, and a `CHANGELOG.md` line. SemVer 0.x: a breaking change bumps the minor version.
- **Apps consume published versions** (Thingforge pins releases, SK-11, SK-26), so keep `main` releasable and tag when a change is done.
- **Releases (Alex, 2026-12-11):** library and asset releases are routine: SlicerKit, ViewportKit, OrcaCore cores, engine and Rust binaries, the AI model and other GitHub release assets. Publish them without asking once their tests pass. Ask Alex before anything that ships an app to the public: App Store, TestFlight or Google Play builds and submissions, store listings, public app downloads, and announcements.
- **Ask Alex before** contacting the OrcaSlicer or PrusaSlicer maintainers, or changing licenses or public API names after 0.1.0.

## Hard constraints
- **License (SK-20, forge D-23):** this repo is **MPL-2.0** (core, `abi/`, GCodeKit, GCodeKitUI, the test engine); each engine folder is **AGPL-3.0** with its own `LICENSE`. Every source file starts with its SPDX line. MPL code never contains AGPL-derived code. Check the license of every new dependency, snippet, or asset against Forge D-23 before it lands.
- **Never commit** build outputs (`build/`, `.build/`, `*.xcframework`), downloaded sources, or secrets.
- **CI:** GitHub-hosted runners only, never self-hosted (public repo); actions pinned by SHA; least-privilege `permissions`.
- **Commits carry no Claude attribution:** no `Co-Authored-By: Claude` trailer or similar lines in commit messages or PR descriptions (Alex, 2026-12-09).
- **Public-repo hygiene:** no secrets, no signing identity (the sample's Team ID goes in a gitignored local config), no personal paths. gitleaks runs pre-commit and in CI. Contributions carry a DCO sign-off.
- **Concurrency:** Swift 6 language mode. `job_run` blocks: run it on its own thread, never on the cooperative pool or the main actor. Every public type is `Sendable`.
- **Units:** millimeters, Z-up models. Converting USDZ (meters, Y-up) is the app's job.

## Commands
_Fill these in as they become real._
- Core tests on Linux or the Mac: `swift test`
- On the simulator: `xcodebuild test -scheme SlicerKit-Package -destination 'platform=iOS Simulator,name=<current iPhone sim>' ARCHS=arm64` (the engine's simulator slice is arm64 only). With `engines/orca/build/OrcaEngineCore.xcframework` present, this also runs `SlicerKitOrcaTests` against the real engine
- Build the Orca engine: `engines/orca/scripts/build-engine.sh` (both slices and the XCFramework, on the Orca core release in `engine.lock.json`, about a minute; `--slice ios-simulator` for one; `--source <fork checkout>` builds Orca's core from a local fork, about 25 minutes the first time)
- Try the Orca engine on the simulator without the Swift layer: `engines/orca/scripts/smoke/build-smoke.sh` (`docs/orca-build-notes.md`)
- The sample: open `Examples/SlicingModels/SlicingModels.xcodeproj` (G-code preview for now; slicing with SlicerKitOrca joins it in M1)
- Docs: `xcodebuild docbuild -scheme SlicerKit -destination 'generic/platform=iOS'`, then `docc process-archive transform-for-static-hosting`
- GCodeKitUI's wgpu path (ViewportKit's G-code layer): `scripts/build-viewportkit-render.sh` (`--slice macos` for one slice; `VIEWPORTKIT_DIR=<checkout>` for a local ViewportKit) makes `build/ViewportKitRenderFFI.xcframework`, which GCodeKitUI then links (`.gcodePreviewRenderer(.wgpu)`). After adding or removing it, build clean (`rm -rf .build`). The renderer's own tests are ViewportKit's
- Our own engine (`engines/native`, Rust): `cargo test --workspace` there; `scripts/abi-smoke.sh` for the C ABI; `target/release/sk-native slice|bench|check …` (`engines/native/README.md`)

## Definition of done
Tests pass on Linux and the simulator · the conformance kit passes against the test engine and every engine whose inputs changed (one standard for all engines, `docs/engines.md`) · DocC + CHANGELOG updated · the sample still builds against SlicerKitOrca · no build outputs or secrets in the diff · ABI changes reflected in schemas, conformance, and `engines.md`.

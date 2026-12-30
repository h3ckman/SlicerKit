# Agent guide: SlicerKit

**SlicerKit** is the engine-neutral core of a family of Swift packages that slice 3D models into G-code on iPhone and iPad (and on the Mac, with PrusaSlicer's engine only so far), on device: the Swift API, the C ABI every engine implements (`abi/sk_engine.h`), G-code parsing, checking and preview, and the conformance kit. **The core contains no slicer engine.** Engines live in `engines/<id>/` and ship as their own products (`SlicerKitOrca`, `SlicerKitPrusa`), each with its own license, lock file, scripts and binary release ([`docs/engines.md`](docs/engines.md)). Its scope is slicing and the G-code that comes out of it (`CONV-1`); 3D viewing is ViewportKit's.

This file is the start for every agent, and for people too. The plan and decisions for every Forge repo live in [forge](https://github.com/h3ckman/forge) (decisions `D-nn`); clone it beside this repo as `../forge`. Read it by path; changes there run in a session there.

## Start here
1. **Start with the kickoff steps** in [`.claude/skills/kickoff/SKILL.md`](.claude/skills/kickoff/SKILL.md) (in Claude Code, `/kickoff`): check the engine build, read the docs, check them against this machine, and write your reading, plan and doubts before changing anything. The order of work across repos: forge `docs/guides/working-with-claude.md`.
2. This file, then [`CONVENTIONS.md`](CONVENTIONS.md): the repo-wide rules and the index of rulebooks.
3. The rulebook for what you touch: public API [`docs/conventions/kit.md`](docs/conventions/kit.md); Swift [`docs/conventions/swift.md`](docs/conventions/swift.md); engines and the ABI [`docs/conventions/engines.md`](docs/conventions/engines.md); docs, forge's [shared doc rules](https://github.com/h3ckman/forge/blob/main/docs/conventions/docs.md).
4. The map, [`docs/README.md`](docs/README.md): the design, the engines, [`docs/decisions/`](docs/decisions/README.md) (SK-nn) and [`docs/roadmap.md`](docs/roadmap.md).
5. Your task's issue and its plan in [`docs/plans/`](docs/plans/README.md). Before changing anything, write down your reading of the task, a short plan, and anything in the docs that looks wrong; check claims about versions and tools against the machine (`swift --version`, `xcodebuild -version`, the files on disk), not the docs.

## Hard rules
One line each; the rule itself is in `CONVENTIONS.md` or the rulebook named.
- **Keep to the order in `docs/roadmap.md`** and its gates unless Alex says otherwise.
- **Ask Alex first** for anything on the list in `CONV-10`; library and asset releases are routine.
- **Engine-neutral, always:** nothing outside `engines/` depends on one engine (`ENG-1`).
- **Portable core:** no Apple-only frameworks in `SlicerKit` or `GCodeKit`; the Linux job stays green (`SWIFT-1`).
- **Licenses:** MPL-2.0 core, AGPL-3.0 engine folders, an SPDX line first in every file, no AGPL code in the core (`CONV-6`, `ENG-8`).
- **Nothing secret, personal or built in git** (`CONV-7`).
- **No Claude attribution** in commits or pull requests; a DCO sign-off (`CONV-9`).
- **Never weaken a check.** `scripts/check.sh` and `.githooks/` come from forge; fix what they report.
- **Session rules are forge's kit** (forge D-66): this repo's `.agents/rules/`, written by a kit release; read the ones that apply before you act (Claude Code loads them through `.claude/rules/` links). Track work with the `track-work` skill and forge's `tools/github/track.py`.
- **Hooks** (Claude Code): `guard-bash` and the settings' deny rules refuse a mistake with its fix, and `check-before-stop` runs `scripts/check.sh` before a session finishes. Follow a denial's reason; never reword a command to get past it. Without them, run `./scripts/check.sh` yourself before you say you're done.

## Where things live
| What | Where |
|---|---|
| The rules, the rulebooks | `CONVENTIONS.md`, [`docs/conventions/`](docs/conventions/) |
| The design, the API, on-device limits | [`docs/design/`](docs/design/overview.md), [`docs/on-device.md`](docs/on-device.md) |
| How engines plug in, building each engine | [`docs/engines.md`](docs/engines.md), [`docs/engines/`](docs/engines/orca-build-notes.md), [`docs/native-engine.md`](docs/native-engine.md) |
| Decisions, the roadmap, plans | [`docs/decisions/`](docs/decisions/README.md), [`docs/roadmap.md`](docs/roadmap.md), [`docs/plans/`](docs/plans/README.md) |
| CI, engine builds and releases | [`docs/ci.md`](docs/ci.md), `.github/workflows/` (four files: `ci.yml` Linux checks, `apple.yml` every Mac job and the engine builds, `release.yml`, `weekly.yml` with the release watch) |
| Products | `Package.swift`: `SlicerKit`, `SlicerKitABI`, `GCodeKit`, `GCodeKitUI`, `SlicerKitConformance`, one per engine |
| The Swift API, G-code, conformance | `Sources/SlicerKit/`, `Sources/GCodeKit/`, `Sources/GCodeKitUI/`, `Sources/SlicerKitConformance/` |
| Tests, the C test engine | `Tests/`, `Tests/TestEngine/` (`SKTestEngine`, MPL-2.0) |
| The engine ABI and its schemas | `abi/sk_engine.h`, `abi/schemas/` |
| One engine | `engines/<id>/`: `engine.lock.json`, `shim/` (C++ ABI shim), `Sources/` (Swift adapter), `Tests/`, `scripts/` |
| The Sampo3D release GCodeKitUI's wgpu path links | `Package.swift` (sampo-3d, exact version) |
| The sample (*Slicing models on iPhone and iPad*) | `Examples/SlicingModels/` |

## Build and test
Turn on the pre-commit docs check once per checkout: `git config core.hooksPath .githooks` (it needs forge cloned beside this repo).
- **Builds:** `swift` and `xcodebuild` as plain commands pointed at paths (`--package-path`, `-project`), output cut with their own options, from your own worktree (`.agents/rules/sandbox-and-commands.md`).
- **Skills** (`.claude/skills/<name>/SKILL.md`, step lists any agent can follow): `kickoff` (this repo's), and the kit's `track-work` (with `tools/github/track.py`), `start-child`, `child-handback`, `merge-slice`, `docs-lookup`, `kit-release` and `debugging`.

```bash
swift test
xcodebuild test -scheme SlicerKit-Package -destination 'platform=iOS Simulator,name=<current iPhone sim>' ARCHS=arm64
./scripts/check.sh
```
- `swift test` runs the core's tests on Linux or the Mac. The simulator run is arm64 only (the engine's slice); with `engines/orca/build/OrcaEngineCore.xcframework` present it also runs `SlicerKitOrcaTests` against the real engine.
- The Orca engine: `engines/orca/scripts/build-engine.sh` (both slices and the XCFramework on the core release in `engine.lock.json`, about a minute; `--slice ios-simulator` for one; `--source <fork checkout>` builds Orca's core from a local fork, about 25 minutes the first time). Without the Swift layer: `engines/orca/scripts/smoke/build-smoke.sh` ([`docs/engines/orca-build-notes.md`](docs/engines/orca-build-notes.md)).
- The PrusaSlicer engine: `engines/prusa/scripts/build-engine.sh` (three slices and the XCFramework, under a minute; `--slice macos` for one). Its C++ tests: `engines/prusa/scripts/test-shim.sh`.
- Our own engine (`engines/native`, Rust): `cargo test --workspace` there; `scripts/abi-smoke.sh` for the C ABI; `target/release/sk-native slice|bench|check …` ([`engines/native/README.md`](engines/native/README.md)).
- GCodeKitUI's wgpu path: Sampo3D's `Sampo3DRender` at the release `Package.swift` names. To build that release's renderer from source: `scripts/build-sampo3d-render.sh` (`--slice macos` for one slice; `SAMPO3D_DIR=<checkout>` for a local sampo-3d), which links it with `swift package edit`; `swift package unedit sampo-3d` goes back to the release.
- The sample: open `Examples/SlicingModels/SlicingModels.xcodeproj`.
- DocC: `xcodebuild docbuild -scheme SlicerKit -destination 'generic/platform=iOS'`, then `docc process-archive transform-for-static-hosting`.
- Docs: `python3 ../forge/tools/docs/check.py . --strict`.

## Done means
`CONV-15` in `CONVENTIONS.md`, and `scripts/check.sh` passing.

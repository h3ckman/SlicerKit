# OrcaSlicer's core for every platform, in a fork (SK-21)

_Decided 2026-12-09 (Alex); made platform-general 2026-12-10; the repo renamed from h3ckman/OrcaSlicer to **h3ckman/OrcaCore** the same day (still a fork of OrcaSlicer). In use: `h3ckman/OrcaCore`, branch `core/v2.5.4` (from 2026-12-20; `core/v2.5.3` before), builds OrcaSlicer 2.5.4's slicing core with Orca's own CMake, for iOS so far, and publishes it; SlicerKit's engine builds on it._

## The idea
**One source, one build recipe, one release per Orca version, with an archive per platform.** A core-only build (libslic3r and the dependencies it needs, no desktop app) belongs in OrcaSlicer's **own** build, next to its macOS, Windows and Linux app builds, so anyone can build on it for any platform, and so it can be offered upstream. Each platform is its own dependency settings (`deps/deps-<platform>.cmake`) and a case in `build_core.sh`. SlicerKit only adds what's SlicerKit-specific.

**Platform order (Forge D-40):** iOS device and simulator (done) → macOS (cheap; Apple developers and Forge's Mac helper) → Android (arm64-v8a and x86_64, 16 KB pages) and WebAssembly, right after SlicerKit 0.1.0 (G1). Tracked in [h3ckman/OrcaCore#5](https://github.com/h3ckman/OrcaCore/issues/5).

The desktop app stays in the fork. A "lite" repo with the desktop code removed would build nothing faster (the core-only build never compiles it), but every Orca release would then conflict with the deletions, and nothing could go upstream.

| Piece | Lives in |
|---|---|
| Building Orca's dependencies and libslic3r for a platform: the core-only options (`DEPS_CORE_ONLY`, `ORCA_CORE_ONLY`), each platform's dependency settings (`deps/deps-ios.cmake` so far), `build_core.sh -P <platform>`, portability fixes, the OrcaCore CMake package with its licences, the release workflow that publishes the **raw core** per platform on GitHub Releases | **The fork** |
| The ABI shim (portable C++) and its CMake project on the OrcaCore package, each platform's packaging (a framework and an XCFramework on Apple platforms, an AAR, an npm package), `engine.lock.json`, releases to SwiftPM, Maven Central and npm, tests | **SlicerKit `engines/orca`** |

The fork's commits, one topic each, are listed in `orca-build-notes.md` › *What the fork changes*. Nothing in them is SlicerKit-specific.

## Branches in the fork
- **`core/<orca-tag>`** (e.g. `core/v2.5.3`): the upstream tag plus our commits, one per topic. This is what SlicerKit builds; `engine.lock.json` records the fork, the branch, and the exact commit.
- **The default branch is the newest `core/<tag>`**, so the repo opens on its own README (what the fork is, version parity with OrcaSlicer). The README commit stays out of the upstream offer. Moving to a new release includes switching the default branch.
- **For an upstream PR:** the same commits rebased onto upstream `main`, on a topic branch (`core-build`), opened as a PR from the fork.
- **New Orca release:** rebase the topic commits onto the new tag as `core/<new-tag>` (git's own tools; the release watch opens an issue as the reminder).

**Keep the fork targeted.** Only (1) the core-only build and its platforms and (2) portability fixes they need, each a guarded, one-topic commit (`if(IOS)`, `ORCA_CORE_ONLY`) that leaves desktop builds untouched. Bug fixes found along the way (topics 4 and 5 today) get their own commits and their own upstream PRs. Features never go in the fork: engine-neutral ones belong in SlicerKit (for example the retraction cap in GCodeKit). Every extra commit is rebase work at every Orca release and makes the upstream offer harder.

## Prior work to start from (surveyed 2026-12-09)
Others have done parts of this. **We take the best of it into our own fork and don't co-exist with theirs** (Alex, 2026-12-09): cherry-pick or adapt what's good, keep each original author on the commit (git does this when cherry-picking; adapted code names its source in the message), and make ours more stable and better tested. All are AGPL-3.0, like our fork.
| Project | What it has | Use |
|---|---|---|
| [angelo-hub/orcaslicer](https://github.com/angelo-hub/orcaslicer) ("Orca Mobile", fork, last push 2026-10-26) | iOS through Orca's own `deps/` superbuild: `deps/deps-ios.cmake` (+ Android), iOS changes to the Boost, GMP, MPFR, OpenCV, OpenSSL, OpenVDB, PNG, TBB, zlib, and Assimp recipes, `-DORCA_MOBILE=ON` building `libslic3r_mobile`, `scripts/build_ios_core.sh` → xcframework, `.github/workflows/build_ios.yml`. 149 commits ahead, ~1,300 behind upstream | **Start here** for the `deps/` iOS mode; compare with our script recipe. See the first look below |
| [iSteeb/OrcaPad](https://github.com/iSteeb/OrcaPad) | SwiftUI/Metal iPad app on unpatched v2.4.2; shims for boost-log, nowide, TBB, OpenSSL, OCCT; a C-ABI bridge; plans "reproducible CMake + xcframework" upstream | Read for the minimum dependency set and the bridge; a natural collaborator |
| [LucasCoraca/orcaslicer-android](https://github.com/LucasCoraca/orcaslicer-android), [mirage2032/orcadroid](https://github.com/mirage2032/orcadroid), [cl1x/Orca-Android](https://github.com/cl1x/Orca-Android) | Android cross-compiles: `deps-android.cmake`, a short "skip desktop-only packages" patch, porting notes with concrete compile bugs (`enum_bitmask`, most-vexing parse in `FontProp`, nanosvg in GUI code, Hollowing needing OpenVDB, a dangling `nlohmann::json` temporary) | Cross-compile patterns and generic fixes (some upstreamable as is, e.g. `OpenCASCADE_DIR` with a list `CMAKE_PREFIX_PATH`) |
| [Muon-3D/muon3d-slicer-engine](https://github.com/Muon-3D/muon3d-slicer-engine), [Hiosdra/OrcaWasm](https://github.com/Hiosdra/OrcaWasm), JoshTheDerf/orcaslicer-wasm | WebAssembly builds of libslic3r; OrcaWasm has a clean C API | Reference for the C ABI and for the web later (D-29) |

**First look at angelo-hub/orcaslicer (2026-12-09, Alex's clone in `~/Development/orcaslicer-(angelo-hub)`):**
- Based on OrcaSlicer `main` at `3880f2c` (2.5.0-alpha), not a release tag; 28 iOS/mobile commits, nearly all by Angelo Girardi, starting 2026-09.
- **Take:** `deps/deps-ios.cmake` (96 lines: CMake's own `CMAKE_SYSTEM_NAME=iOS`, no third-party toolchain; one arch per build; the SDK resolved for the autotools recipes; a `DEPS_MOBILE` switch that leaves out GUI, network, and plugin libraries), the iOS conditions in `deps/CMakeLists.txt` (7) and the main `CMakeLists.txt` (20), the per-recipe iOS fixes, `scripts/build_ios_core.sh` (325 lines) as the driver's starting point, and `build_ios.yml` as the CI starting point. Compact next to our 1,400 lines of step scripts.
- **Leave out:** OpenSSL 1.1.1 (its license conflicts with the GPL family; we map MD5 to CommonCrypto), the embedded Python plugin runtime, their C++ "mobile" facade in `src/mobile/core` (SlicerKit's ABI shim does that job), and their app (`mobile/`, a JavaScript monorepo, with AltStore PAL and App Store Connect workflows: they ship an app).
- **Make ours better:** build from release tags, not a moving `main`; check every output against the script build; CI on every `core/<tag>` branch; documented flags (`orca-build-notes.md`); keep the fork current with Orca releases (theirs is ~1,300 commits behind).

Also: upstream PR [#16068](https://github.com/OrcaSlicer/OrcaSlicer/pull/16068) (merged) added missing includes, so `SLIC3R_PCH=OFF` builds work better on recent Orca. Vendor slicers (Snapmaker, Creality, Elegoo, Flashforge, Anycubic) are AGPL but too divergent to cherry-pick from; no fork found with a retraction cap. Full survey notes: the 2026-12-09 entry of the old session log (`session-log.md` in git history).

## Moving to a new OrcaSlicer release
The release watch opens an issue (`../ci.md`). Then:
1. In the fork: `git fetch upstream --tags`, then `git switch -c core/<new-tag> <new-tag>` and cherry-pick our commits from `core/<old-tag>` (or `git rebase --onto <new-tag> <old-tag> core/<old-tag>` on a copy of the branch); `git rerere` remembers resolutions. Build with `./build_core.sh -P ios -o <build root>` (each platform); fix recipes that changed.
2. In SlicerKit: point `engine.lock.json` at the new tag and the fork commit, `scripts/build-engine.sh --source <fork checkout>`, fix the shim if libslic3r's API changed, run the smoke app and the tests.
3. In the fork: make the new branch the default and push it, and let its Core run finish (it builds and caches the dependencies; tags can only use the default branch's cache). Then tag `core-v<version>-r1` and update the README's version-parity table.
4. Release as in `../ci.md`.

## CI
- **The fork publishes Orca's core** (`.github/workflows/core.yml`): push a tag `core-v<version>-r<n>` on `core/<tag>`; every platform and slice in the workflow's matrix builds (iOS device and simulator so far, on GitHub's macOS runners) and one release gets a relocatable archive for each, `OrcaCore-<version>-<platform>-<slice>.tar.xz`, with its SHA-256, the dependencies' licences inside, and notes listing our commits. A new platform is a case in `build_core.sh` and rows in the matrix. SlicerKit's release watch notices it and opens a PR for `engine.lock.json` (`../ci.md`).
- **Orca's own workflows stay disabled in the fork** (Actions › each workflow › Disable): issue and PR bots that would act on the fork's issues, and desktop builds that need secrets we don't have.

## Working in the fork
Alex's clone is `~/Development/OrcaSlicer(h3ckman)`, with `origin` (the fork) and `upstream` (OrcaSlicer). Keep `main` in sync with GitHub's "Sync fork" button; nothing of ours goes on `main`, only `core/<tag>` branches. Build directories go outside the clone (`build_core.sh -o`), which also keeps the parentheses in its path away from the autotools recipes. Switch branches from a normal terminal: Claude's sandbox can't write the `.claude/` files Orca ships, and a switch from there leaves them behind.

## Upstream
With Alex's OK: a GitHub Discussion on OrcaSlicer offering the core-only build and its platforms, then a PR from a branch rebased on Orca's `main` if they want it. What goes upstream is the recipe (and the release workflow, if they want it); SlicerKit's packaging stays in SlicerKit. If OrcaSlicer publishes cores itself, `engine.lock.json` points at its releases, this fork shrinks to a workshop, and nothing else changes (Forge D-40). The general fixes (patches with an outside build directory, MPFR without makeinfo, NanoSVG in core-only builds, the subproject change) can go as separate small PRs.

## Licensing
The fork is OrcaSlicer, so AGPL-3.0 throughout; our commits there are AGPL-3.0 too (they modify Orca). SlicerKit's MPL-2.0 core never takes code from the fork (Forge D-23).

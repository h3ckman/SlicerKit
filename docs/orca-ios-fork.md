# OrcaSlicer for iOS, in a fork (SK-21)

_Decided 2026-12-09 (Alex). In use since 2026-12-10: `h3ckman/OrcaSlicer`, branch `ios/v2.5.3`, builds OrcaSlicer 2.5.3 for iOS with Orca's own CMake, and SlicerKit's engine builds from it._

## The idea
iOS support belongs in OrcaSlicer's **own** build, as an optional mode next to its macOS, Windows, and Linux builds, so anyone can build an iOS app on it, and so it can be offered upstream. SlicerKit only adds what's SlicerKit-specific.

| Piece | Lives in |
|---|---|
| Building Orca's dependencies and libslic3r for iOS: the core-only options (`DEPS_CORE_ONLY`, `ORCA_CORE_ONLY`), the iOS dependency mode (`deps/deps-ios.cmake`), `build_release_ios.sh`, the iOS source fixes, the build working as a subproject | **The fork** |
| The ABI shim and its CMake project (which includes the fork's build), the dynamic framework, the XCFramework, `engine.lock.json`, releases, tests | **SlicerKit `engines/orca`** |

The fork's commits, one topic each, are listed in `orca-build-notes.md` › *What the fork changes*. Nothing in them is SlicerKit-specific.

## Branches in the fork
- **`ios/<orca-tag>`** (e.g. `ios/v2.5.3`): the upstream tag plus our iOS commits, one per topic. This is what SlicerKit builds; `engine.lock.json` records the fork, the branch, and the exact commit.
- **For an upstream PR:** the same commits rebased onto upstream `main`, on a topic branch (`ios-build-support`), opened as a PR from the fork.
- **New Orca release:** rebase the topic commits onto the new tag as `ios/<new-tag>` (git's own tools; the release watch opens an issue as the reminder).

**Keep the fork targeted.** Only (1) iOS build support and (2) portability fixes iOS needs, each a guarded, one-topic commit (`if(IOS)` / `SLIC3R_IOS`) that leaves desktop builds untouched. Bug fixes found along the way (topics 4 and 5 today) get their own commits and their own upstream PRs. Features never go in the fork: engine-neutral ones belong in SlicerKit (for example the retraction cap in GCodeKit). Every extra commit is rebase work at every Orca release and makes the upstream offer harder.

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
- **Make ours better:** build from release tags, not a moving `main`; check every output against the script build; CI on every `ios/<tag>` branch; documented flags (`orca-build-notes.md`); keep the fork current with Orca releases (theirs is ~1,300 commits behind).

Also: upstream PR [#16068](https://github.com/OrcaSlicer/OrcaSlicer/pull/16068) (merged) added missing includes, so `SLIC3R_PCH=OFF` builds work better on recent Orca. Vendor slicers (Snapmaker, Creality, Elegoo, Flashforge, Anycubic) are AGPL but too divergent to cherry-pick from; no fork found with a retraction cap. Full survey notes: the 2026-12-09 session log.

## Moving to a new OrcaSlicer release
The release watch opens an issue (`ci.md`). Then:
1. In the fork: `git fetch upstream --tags`, then `git switch -c ios/<new-tag> <new-tag>` and cherry-pick the iOS commits from `ios/<old-tag>` (or `git rebase --onto <new-tag> <old-tag> ios/<old-tag>` on a copy of the branch); `git rerere` remembers resolutions. Build with `./build_release_ios.sh -o <build root>`; fix recipes that changed.
2. In SlicerKit: point `engine.lock.json` at the new tag and the fork commit, `scripts/build-engine.sh --source <fork checkout>`, fix the shim if libslic3r's API changed, run the smoke app and the tests.
3. Release as in `ci.md`.

## CI
- **SlicerKit's Engine build** checks the fork out at the locked commit and builds it; that is what proves a fork commit works.
- **The fork's own workflow** (`.github/workflows/ios.yml`, on `ios/**`) is optional and not written yet. GitHub forks start with Actions disabled; before enabling them, **disable Orca's own workflows** in the fork (Actions › each workflow › Disable): they build desktop releases, need secrets we don't have, and would spend runner time on every push.
- **Next idea (issue in the fork):** publish a prebuilt "Orca core for iOS" per fork commit (libslic3r plus dependencies, headers, an installed CMake package), so SlicerKit's engine build only compiles the shim. It needs install and export rules for libslic3r in the fork.

## Working in the fork
Alex's clone is `~/Development/OrcaSlicer(h3ckman)`, with `origin` (the fork) and `upstream` (OrcaSlicer). Keep `main` in sync with GitHub's "Sync fork" button; nothing of ours goes on `main`, only `ios/<tag>` branches. Build directories go outside the clone (`build_release_ios.sh -o`), which also keeps the parentheses in its path away from the autotools recipes. Switch branches from a normal terminal: Claude's sandbox can't write the `.claude/` files Orca ships, and a switch from there leaves them behind.

## Upstream
With Alex's OK: a GitHub Discussion on OrcaSlicer offering the iOS build support, then a PR from a branch rebased on Orca's `main` if they want it. The general fixes (patches with an outside build directory, MPFR without makeinfo, NanoSVG in core-only builds, the subproject change) can go as separate small PRs.

## Licensing
The fork is OrcaSlicer, so AGPL-3.0 throughout; our commits there are AGPL-3.0 too (they modify Orca). SlicerKit's MPL-2.0 core never takes code from the fork (Forge D-23).

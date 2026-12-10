# OrcaSlicer for iOS, in a fork (preferred build, SK-21)

_Decided 2026-12-09 (Alex). The step scripts in `engines/orca/scripts/` stay until this path builds the same engine; they are the reference build._

## The idea
iOS support belongs in OrcaSlicer's **own** build, as an optional mode next to its macOS, Windows, and Linux builds, so anyone can build an iOS app on it, and so it can be offered upstream. SlicerKit then only adds what's SlicerKit-specific.

| Piece | Lives in |
|---|---|
| Building Orca's dependencies and libslic3r for iOS: an opt-in `-DSLIC3R_IOS=ON` (or an iOS preset) in `deps/` and the main `CMakeLists.txt`, an iOS toolchain, a `build_release_ios.sh` shaped like Orca's `build_release_macos.sh`, the iOS source changes (patch topics 1–5) | **The fork `h3ckman/OrcaSlicer`** |
| The ABI shim (`shim/`), one merged library, the dynamic framework, the XCFramework, `engine.lock.json`, releases, golden tests | **SlicerKit `engines/orca`** |

`engines/orca` then shrinks to: check out the fork at a tag → run its iOS build → build the shim → link and package. The 20 step scripts go.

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

## What the script build teaches the fork
Everything in `orca-build-notes.md` carries over; the scripts just encode it as shell. The checklist for the CMake version:
- **Toolchain:** ios-cmake pinned; platforms `OS64` and `SIMULATORARM64`; `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` for old sub-projects under CMake 4. Orca's `deps/` uses `ExternalProject`, so the toolchain and platform must be passed into every sub-build.
- **Dependencies to build for iOS:** zlib (static target only), libpng, Boost (the listed components, b2 with a generated `user-config.jam`, nowide via CMake, no bzip2/zstd), oneTBB (`TBB_DISABLE_IMPLICIT_TASK_ARENA_CREATION`), expat, GMP (`--disable-assembly --enable-cxx`), MPFR, CGAL headers (5.6 for Orca 2.4, 6.2 for 2.5) with a CMake config, cereal, Qhull (static wrapper; upstream `export()` assumes shared), Assimp 5.4.3 (2.5), Eigen, NLopt, libnoise, draco, libjpeg-turbo (`WITH_SIMD=OFF`).
- **Switched off for iOS:** wxWidgets, OpenGL/GLEW/glfw, CURL, OpenSSL (MD5 through CommonCrypto), Freetype, OpenVDB, OpenCV, OpenCASCADE (`SLIC3R_CAD=OFF` on 2.5), the Python stub module, tests, executables (the iOS toolchain treats them as app bundles).
- **Flags that must match everywhere:** the Boost ABI defines (`BOOST_AC_USE_PTHREADS`, `BOOST_SP_USE_PTHREADS`) and the libslic3r defines listed in `orca-build-notes.md`, C++17, libc++; configure fresh after flag changes (re-configuring drops `-fvisibility=hidden`).
- **Source changes:** patch topics 1–5 (`orca-patches.md`); topics 6–7 are dropped.
- **Every fix the first script run needs** is written into `orca-build-notes.md` and the session log, so it lands in the fork too.

## CI
**In the fork:**
- One small workflow, `.github/workflows/ios.yml`, on pushes to `ios/**` and on demand: a GitHub-hosted macOS runner (arm64, standard; free for public repos) runs `build_release_ios.sh` for the simulator and the device, with the dependency build cached (key: the `deps/` tree's hash + Xcode version). It proves each `ios/<tag>` branch builds. If the PR goes upstream, this workflow is the part Orca would adopt.
- Forks start with Actions disabled. When enabling them, **disable Orca's own workflows** in the fork (Actions › each workflow › Disable): they build desktop releases, need secrets we don't have, and would spend runner time on every push.
- Runner limits that matter (`ci.md`): 6 hours per job, 14 GB disk, 10 GB cache per repo. One slice per job; cache the dependency prefix; delete build trees after install.

**In SlicerKit (`orca-engine-build.yml`, changes when we switch):**
- Check out the fork at the commit in `engine.lock.json` instead of upstream + `patches/`; call the fork's iOS build; then the shim, link, and package steps as now.
- The cache key becomes the fork commit's `deps/` hash + Xcode version (`ci/hash-inputs.py` follows).
- The release watch (`orca-release-watch.yml`) keeps polling OrcaSlicer's releases; for a new tag it opens an issue "rebase `ios/<tag>`" instead of trying the old patch series. Automating the rebase would need a token with write access to the fork; not now.
- Xcode on runners can lag a new release; `XCODE_VERSION` (repository variable) selects an installed one.

## Setting up the fork (once)
GitHub's fork copies only `main` by default: **no tags, no releases**. Releases don't matter (we never publish from the fork; SlicerKit publishes the binaries). Tags come from upstream when needed:
```bash
git clone https://github.com/h3ckman/OrcaSlicer.git ~/Development/OrcaSlicer   # large: a few GB of history
cd ~/Development/OrcaSlicer
git remote add upstream https://github.com/OrcaSlicer/OrcaSlicer.git
git fetch upstream --tags                     # v2.5.3 and every other release tag
git switch -c ios/v2.5.3 v2.5.3               # our branch starts at the release
git push -u origin ios/v2.5.3                 # only our branches go to the fork
```
Keep `main` in sync with GitHub's "Sync fork" button (or `git fetch upstream && git push origin upstream/main:main`); nothing of ours goes on `main`. Leave Actions disabled until `ios.yml` exists, then enable them and disable Orca's own workflows.

## Order
1. **Now:** the script build to first light (reference artifacts and timings).
2. Alex forks OrcaSlicer to `h3ckman/OrcaSlicer` (created 2026-12-09) and disables its upstream workflows before enabling Actions.
3. Branch `ios/v2.5.3`: topic commits for the iOS build mode and the source changes, built locally with `build_release_ios.sh`; compare the result with the script build (library list, symbols, a cube slice).
4. The fork's `ios.yml` workflow; then `engines/orca` switches to the fork; the step scripts and `patches/` are deleted (history keeps them).
5. With Alex's OK: a GitHub Discussion on OrcaSlicer offering the iOS build support, then a PR from `ios-build-support` if they want it. Topics 4 and 5 can go as separate small PRs.
6. PrusaSlicer later follows the same model (`h3ckman/PrusaSlicer`, M2).

## Licensing
The fork is OrcaSlicer, so AGPL-3.0 throughout; our commits there are AGPL-3.0 too (they modify Orca). SlicerKit's MPL-2.0 core never takes code from the fork (Forge D-23).

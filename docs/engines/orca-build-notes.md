# Building OrcaSlicer's core for Apple platforms

What we know about building OrcaSlicer's slicing core (libslic3r) for iOS, and about calling it. Keep it current as the build changes.

**Where it came from.** First light (2026-12-10) used OrcaSlicer 2.4.2 with our own step scripts and iOS patch. Since 2.5.3 the build is OrcaSlicer's own CMake, with iOS support added in our fork (SK-21); the scripts and the patch are gone (git history keeps them). Other iOS ports were looked at along the way; the one piece taken from them is the fork's `deps/deps-ios.cmake` with its GMP and TBB changes, adapted from angelo-hub/orcaslicer (AGPL-3.0), as that commit says.

## How the engine is built
`engines/orca/scripts/build-engine.sh` does it all; CI runs the same script (`../ci.md`).

1. **The Orca core**, per slice: libslic3r and every library it needs, installed as the **OrcaCore** CMake package in one relocatable prefix. By default it's downloaded from the fork's release named in `engine.lock.json` (`fork.core`: `core-v<version>-r<n>`, one `OrcaCore-<version>-ios-<device|simulator>.tar.xz` per slice) and checked against its SHA-256. With `--source <fork checkout>`, or before a release is recorded, the fork's own `build_core.sh` builds it: Orca's `deps/` recipes with the iOS mode and `DEPS_CORE_ONLY` (8–11 minutes per slice the first time), then libslic3r with `ORCA_CORE_ONLY`, installed into the same prefix. Everything lands in the git-ignored `engines/orca/build/`.
2. **The framework**, per slice: `engines/orca/shim/CMakeLists.txt` calls `find_package(OrcaCore)` and links the shim to `OrcaCore::libslic3r`, which carries libslic3r's settings (including the directory-level defines Orca sets outside the target) and its whole link set. The result is `build/<slice>/OrcaEngineCore.framework`: one exported symbol (`_sk_orca_engine`), `-dead_strip`, local symbols stripped after linking (`strip -x`, 23 MB → 18 MB for a slice) and kept in `build/<slice>/OrcaEngineCore.framework.dSYM`, which the XCFramework carries for crash symbolication, with the data files and the bundled vendors' profiles (`SK_BUNDLED_VENDORS`, Creality by default, plus OrcaFilamentLibrary) copied from the package into `OrcaResources/`. From a downloaded core, this takes seconds.
3. **The XCFramework**: `scripts/package-xcframework.sh` combines the two frameworks, zips, and records the SwiftPM checksum.

`Package.swift` uses `build/OrcaEngineCore.xcframework` when it exists, otherwise the published release `engine.lock.json` names.

**Sizes (2.5.3, 2026-12-10):** each slice's framework 22 MB (with 13 MB of profiles beside it), the XCFramework 70 MB, the zip 26 MB. A static-library build of the same engine zipped to 129 MB.

**Toolchain:** macOS on Apple silicon with Xcode; Homebrew's `cmake ninja autoconf automake libtool texinfo`. CMake's own iOS support (`CMAKE_SYSTEM_NAME=iOS`), no toolchain file. Slices: `ios` (device, arm64) and `ios-simulator` (arm64 only, so apps build simulator targets for arm64).

## What the fork changes (h3ckman/OrcaCore, `core/v2.5.4`)
One topic per commit, each guarded so desktop builds are unchanged:
1. **Core-only dependency build** (`DEPS_CORE_ONLY`): no wxWidgets, GLFW, CURL, FFmpeg, libdatachannel, Python, or Boost.Python.
2. **iOS dependency mode** (`deps/deps-ios.cmake`): the iOS description for every dependency; Homebrew, MacPorts and `/usr/local` ignored; GMP and MPFR cross-compiled without GMP's macOS assembly; oneTBB's flags cleared (it mangles `-Werror=…`); no OpenSSL.
3. **Core-only main build** (`ORCA_CORE_ONLY`): libslic3r alone.
4. **Patches with the build directory outside the repo:** the deps build checked whether it was in a git tree from the shell's directory.
5. **MPFR without makeinfo:** build and install its `src/` only.
6. **No libproc on iOS:** `get_process_name()` names only the app itself.
7. **The core for iOS:** forces `ORCA_CORE_ONLY` and static libraries, treats iOS as a cross build, and maps libslic3r's MD5 calls onto CommonCrypto (`src/libslic3r/compat/ios/openssl/md5.h`).
8. **The build script**, shaped like `build_release_macos.sh`: now `build_core.sh -P <platform>` (item 15).
9. **NanoSVG in core-only builds:** the GUI normally compiles its parser.
10. **Usable as a subproject:** `PROJECT_SOURCE_DIR` instead of `CMAKE_SOURCE_DIR`.
11. **Relocatable dependency packages:** OpenCV's, assimp's and OCCT's installed CMake files named libraries by absolute path (the prefix, the SDK). `orcaslicer_relocate_package()` rewrites them after install: relative to the file, SDK libraries and frameworks by name. (pkg-config, libtool and helper-script files still hold the build path; nothing here reads them.)
12. **The OrcaCore package** (`cmake/modules/OrcaCorePackage.cmake`, `OrcaCoreConfig.cmake.in`): `cmake --install` of a core-only build installs libslic3r and its deps_src libraries, their headers (under `include/orca`), Orca's find modules, and the data libslic3r reads (profiles as JSON, `info`, `flush`, under `share/OrcaSlicer`). Paths are rewritten for the installed copy only; directory-level includes, defines and options are passed on, except warning flags.
13. **The script installs the core** into the dependency prefix; `-a` packs it with its SHA-256.
14. **The release workflow**: pushing a tag builds the slices on GitHub's macOS runners and publishes the release (now `core.yml`, item 17).
15. **One script for every platform:** `build_release_ios.sh` became `build_core.sh -P <platform>`; a platform is a case in the script plus `deps/deps-<platform>.cmake`.
16. **Licences in the package:** every dependency's licence files, and those of the libraries in `deps_src`, under `share/licenses/<name>`. Libraries whose licence lives only in source headers (libnoise and most of `deps_src`) need the consumer's notice file.
17. **One release for every platform** (`.github/workflows/core.yml`): a tag `core-v<version>-r<n>` builds each platform and slice in the matrix and publishes one release, with notes listing these commits.

**Not carried over from 2.4.2's patch:** the uninitialized `Print` members and the legacy-config robustness fix; check whether 2.5.3 still needs them (the shim sets the plate origin and the Bambu flag itself). PrusaSlicer import extras and colour mixing were features of the archived app.

**What 2.5.3 needs that 2.4.2 didn't:** OCCT (STEP import), OpenCV (texture painting, OBJ import), and OpenVDB (tree supports use it unconditionally) are built for iOS rather than cut out of the source. `-dead_strip` keeps the cost small; `-dead_strip_dylibs` drops the UIKit and IOKit links OpenCV and OCCT's visualization toolkits ask for (IOKit is private on iOS).

## Known friction
| Symptom | Cause | Fix |
|---|---|---|
| A dependency links Homebrew's `liblzma` (or another macOS library) | Host prefixes visible to the iOS build | `deps-ios.cmake` ignores `/opt/homebrew;/usr/local;/opt/local`; the drivers clear `CFLAGS`, `CXXFLAGS`, `CPPFLAGS`, `LDFLAGS` |
| OCCT's patch step fails with a path that leaves the repo | Old deps build asked git about the shell's directory | Fixed in the fork (commit 4) |
| `mpfr.info` and `makeinfo: not found` | autoreconf makes the manual stale | Fixed in the fork (commit 5) |
| `dep_GMP` fails on `gmp.info` with Error 127, on some runs only | Checkout timestamps make GMP's manual look stale and the runner has no `makeinfo` | The Engine build workflow installs Homebrew's `texinfo` ([#34](https://github.com/h3ckman/SlicerKit/issues/34)); the fork should build GMP with `MAKEINFO=true`, as it does MPFR |
| Undefined `nsvgParse…` at link | Core-only build without the GUI | Fixed in the fork (commit 9) |
| `libslic3r/…hpp` not found, or crashes from mismatched headers in the shim | Orca sets includes and defines per directory, not on the target | The OrcaCore package passes libslic3r's directory properties on |
| An installed package names a folder that doesn't exist (`src/libigl`) | Orca's build adds it as an include path | The package drops include folders that don't exist |
| The engine links UIKit or IOKit | OpenCV and OCCT's visualization toolkits | `-dead_strip_dylibs` |
| Generic simulator builds fail to link | The engine has no x86_64 simulator slice | `ARCHS=arm64` |
| Errors after an Xcode update; a stray Mac Catalyst slice | A CMake cache points at an SDK that no longer exists | Delete that build directory |
| A hand-built test app quits at launch on iOS 27 | No `UIApplicationSceneManifest`, or unsigned on the simulator | Add the manifest; `codesign --sign -` (`build-smoke.sh` does both) |
| `simctl` and CoreSimulator unreachable | Claude's sandboxed shell | Run simulator tests in a normal terminal; engine builds work in the sandbox |
| The engine binary contains the build machine's paths in OCCT and Boost.Log error messages | `__FILE__` in those libraries | Harmless; releases are built on CI runners. `-ffile-prefix-map` in the dependency build would strip them (not done) |
| Branch switches leave `.claude/` files behind in the fork | Claude's sandbox can't write `.claude/` | Switch branches in the fork from a normal terminal |

## Using libslic3r
Lessons from calling the engine on iOS; the shim follows them.
- **Sandbox paths:** set libslic3r's temporary directory to the app's `TMPDIR` (its 3MF writer stages files there); point `set_resources_dir` and `set_data_dir` at the bundled profile folder (libslic3r reads `info/` and `flush/` from it while slicing). Never write into the data dir.
- **Profiles:** vendor bundles, `OrcaFilamentLibrary` included (other vendors' filaments inherit from it); one broken vendor file must not take the others down.
- **What the catalog reads out of them:** profiles write a list as an array or as one text (`"0x0,220x0,220x220,0x220"`), so the shim joins an array and gives the text to libslic3r's own readers: `ConfigOptionPoints` for `printable_area`, which `bed_box` places parts by, and `make_and_check_thumbnail_list` for `thumbnails`. A picture without a format is in the profile's `thumbnails_format`, else a PNG, as Orca takes it. What no file in the chain says is `null`, never libslic3r's default ([#140](https://github.com/h3ckman/SlicerKit/issues/140)).
- **Desktop-only output features off:** clear `post_process` (scripts can't run on iOS); leave thumbnails empty unless the app supplies images through the thumbnail callback.
- **Printer quirks:** set the Bambu flag from `printer_model` as the desktop GUI does.
- **Each slice:** set the plate origin, reset the print's cancel state (`restart()`), apply model and config, `validate()` (2.5 returns a list of warnings), `process()` with a status callback.
- **Export:** `Print::export_gcode` fills its result (path conflicts, statistics) without a null check, so always pass a `GCodeProcessorResult`.
- **Cancel** surfaces as `CanceledException`; map it to a distinct error, not a failure.
- **Defaults:** `DynamicPrintConfig::full_print_config()` copies enum-list options without their value tables, so `set_deserialize` into a copy of it crashes (null `keys_map`). Reattach them from each option's definition first (the shim's `reset_to_defaults`). Candidate for an upstream fix.
- **Plate type:** Orca keeps a bed temperature for each kind of plate, and libslic3r's own default is the Cool Plate, which heats too little (35 °C for PLA) or not at all (ABS). The desktop app never slices with that default, so `resolve_profiles` picks the plate the way the app does (`Preset::get_default_bed_type`): the printer's `default_bed_type`, by name or number, else the High Temp Plate. An override of `curr_bed_type` wins ([#144](https://github.com/h3ckman/SlicerKit/issues/144)). The app's exception for some Bambu Lab models is left out, since none of their profiles ship. A `default_bed_type` in a `machine_model` file, which 32 of Creality's have, counts for neither.
- **Worker threads:** once per process, `Print::process` names its worker threads (`name_tbb_thread_pool_threads_set_locale`): it starts a task per core and waits until all of them run at once. Under a thread limit below the number of cores that wait never ends, and cancel can't reach it. So `job_run` names them before it sets the job's limit ([#142](https://github.com/h3ckman/SlicerKit/issues/142)); `scripts/smoke/run-smoke.sh --threads 2` checks it.
- **Process-wide state:** the resources, data and temporary directories, the log level and the brim tables (`Model::setExtruderParams`, `setPrintSpeedTable`) are globals. Two prints at once crash in `setPrintSpeedTable`, so the shim runs one `job_run` at a time per process; a waiting job still honors `job_cancel`.

## Trying the engine without SlicerKit's Swift layer
`scripts/smoke/build-smoke.sh [ios-simulator|ios]` builds `SKOrcaSmoke.app`, a tiny iOS app that embeds `build/<slice>/OrcaEngineCore.framework` and calls the C ABI from Swift. `scripts/smoke/run-smoke.sh` builds it, runs it on a simulator of its own and fails unless every check passed; `--threads 2` limits the first slice of the process, which only a new process can test. No CI job runs it. By hand, on the simulator it signs ad hoc; install and launch it with `xcrun simctl install booted …` and `xcrun simctl launch --console booted io.github.h3ckman.slicerkit.orcasmoke`. It prints its checks and writes them, with the G-code it made, to its Documents folder. The device build links but needs your signing to install.

## Sources
- OrcaSlicer's `deps/` recipes and CMake at v2.5.3 (`40c0512`), and the fork's `core/v2.5.3`
- angelo-hub/orcaslicer at `27e37d7`: `deps/deps-ios.cmake` and the GMP and TBB changes (2ddc479a0f, 8ba3b68d6d, 8c799b02e3)

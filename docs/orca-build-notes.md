# Building libslic3r for Apple platforms

What we know about building OrcaSlicer's slicing core for iOS, and about calling it. This is the reference for `scripts/` and `patches/`; keep it current as the build changes.

**Where it came from.** The first working recipe came from PalmSlice, an open-source iOS slicer by Adam Dickin (AGPL-3.0), which built OrcaSlicer 2.4.2 for the iOS simulator and devices. On 2026-12-09 we archived its full history (commit `8090dbd`, all branches, as a git bundle kept outside this repo), adapted its build scripts into `scripts/`, kept its iOS patch for first light in `patches/v2.4.2/`, and wrote down everything useful here. From now on the build stands on its own; we don't track that project. (Its PrusaSlicer recipe is summarized in SlicerKitPrusa's build notes.)

## Toolchain
- macOS on Apple silicon with full Xcode; Homebrew for cmake, ninja, pkg-config, automake, autoconf, libtool.
- CMake toolchain: [leetal/ios-cmake](https://github.com/leetal/ios-cmake), pinned to a tag in `engine.lock.json`. Platforms: `OS64` (device), `SIMULATORARM64` (simulator); later `MAC_ARM64`, `VISIONOS`, `SIMULATOR_VISIONOS`.
- CMake 4 refuses projects declaring `cmake_minimum_required` below 3.5: pass `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`.
- Dependencies are built static and merged into one library per slice. That library is then linked into a dynamic framework that exports only `sk_orca_engine` (M1, *Packaging* below). iOS apps can embed and sign their own frameworks; what they can't do is download code at runtime. No bitcode.

## Dependencies
| Library | 2.4.2 build | 2.5.x | Notes |
|---|---|---|---|
| zlib | pinned in lock | same | Static target only (`zlibstatic`); the examples can't link on iOS |
| libpng | 1.6.43 | same (Orca uses 1.6.59) | |
| Boost | 1.84.0 | same | Built with b2 and a generated `user-config.jam`; libraries: atomic, chrono, date_time, filesystem, iostreams, locale (ICU off), log, nowide, program_options, regex, system, thread, each with its CMake config. No bzip2 or zstd. **ABI defines below** |
| oneTBB | 2021.9.0 | same | `TBB_DISABLE_IMPLICIT_TASK_ARENA_CREATION=ON`; never link `tbbmalloc_proxy` |
| expat | 2.5.0 | same (Orca uses 2.10.0) | |
| GMP | 6.3.0 | same | `--disable-assembly --enable-cxx` (portable C, C++ bindings) |
| MPFR | 4.2.2 | same | Versioned download URL (`mpfr-current` moves) |
| CGAL | **5.6.2** headers | **6.2.1** | Header-only plus a hand-written CMake config pointing at the sysroot's GMP/MPFR. Orca 2.4 uses the CGAL 5.6 API (6.x renamed `AABB_traits`, changed `property_map()`); Orca 2.5 requires 6.2 |
| cereal | 1.3.2 headers | same | Hand-written CMake config |
| Qhull | 2020.2 (8.0.2) | same | Custom wrapper CMakeLists: upstream's `export()` needs shared libraries |
| Assimp | — | **5.4.3** | New in 2.5 (glTF, OBJ, FBX import); our zlib, not its bundled copy |
| Eigen | 5.0.1 | same | Headers |
| NLopt | 2.5.0 | same | |
| libnoise | Orca's fork 1.0 | same | |
| draco | 1.5.7 | same | |
| libjpeg-turbo | 3.0.1 | same (Orca uses 3.2.0) | `WITH_SIMD=OFF`: the NEON assembly needs extra tooling on iOS, and JPEG only serves thumbnails |

**Not built for iOS:** OpenSSL (MD5 comes from CommonCrypto through a small shim), CURL, Freetype, OpenGL/GLEW/glfw, OpenVDB (only SLA hollowing), OpenCV (only OBJ colour clustering), OpenCASCADE (STEP import, SVG and text shapes, and in 2.5 the Design tab's CAD kernel), wxWidgets, Python.

## Flags that must match
- **Boost ABI:** Boost is built with `-DBOOST_AC_USE_PTHREADS -DBOOST_SP_USE_PTHREADS`. Everything that includes Boost headers (libslic3r and the ABI shim) must use the same defines, or Boost.Log and Boost.Filesystem objects are laid out differently and crash at runtime.
- **Defines for code that includes libslic3r headers:** `SLIC3R_IOS`, `BOOST_AC_USE_PTHREADS`, `BOOST_SP_USE_PTHREADS`, `USE_TBB`, `TBB_USE_CAPTURED_EXCEPTION=0`, `LIBNEST2D_GEOMETRIES_libslic3r`, `LIBNEST2D_OPTIMIZER_nlopt`, `LIBNEST2D_STATIC`, `LIBNEST2D_THREADING_tbb`. C++17, libc++.
- **libslic3r configure:** `SLIC3R_GUI=OFF`, `SLIC3R_IOS=ON`, `SLIC3R_STATIC=ON`, `SLIC3R_PCH=OFF`, `BUILD_TESTS=OFF`; for 2.5 also `SLIC3R_CAD=OFF` and `ORCA_BUILD_PYTHON_STUBGEN_MODULE=OFF`. Compiler flags: `-idirafter` the Orca prefix and the sysroot (so an older libslic3r header tree can never shadow Orca's), `-Wno-missing-template-arg-list-after-template-kw` (Clang 19+ in Boost/CGAL headers), `-Wno-deprecated-declarations`. Configure from scratch each time: re-configuring with new `CMAKE_CXX_FLAGS` drops the toolchain's `-fvisibility=hidden`.
- **System libraries at link time:** libc++, libiconv, Foundation, CoreFoundation (NFC normalization), ModelIO (libslic3r imports PLY and USD through it).
- **The link set for 2.4.2:** 35 static libraries plus libslic3r (`scripts/lib/libs-v2.4.2.txt`). 2.5 adds Assimp and drops the old Clipper.

## The iOS patch (2.4.2) by topic
`patches/v2.4.2/0001-ios-baseline.patch` touches 25 files. What each topic does:
1. **Build:** a `SLIC3R_IOS` CMake option; OpenSSL, CURL, Freetype, OpenGL, glfw, OpenVDB, OpenCV, and OCCT become unnecessary; `Format/STEP.cpp`, `Format/svg.cpp`, `Shape/TextShape.cpp`, and `ObjColorUtils.cpp` are left out (desktop GUI features).
2. **Shims:** `iOS_gui_shims.cpp` provides the nanosvg implementation and `RGB2HSV`, which libslic3r takes from the desktop GUI tree; `openssl/md5.h` maps MD5 onto CommonCrypto.
3. **Platform:** no `libproc` on iOS (`get_process_name` returns empty); UTF-8 NFC normalization through CoreFoundation instead of Boost.Locale (no ICU); SLA hollowing without OpenVDB.
4. **Correctness:** `Print.hpp` initializes `m_isBBLPrinter` and `m_origin`, which the desktop GUI always sets and which are garbage otherwise. Worth sending upstream.
5. **Robustness:** a bad value in a legacy config no longer abandons the rest of the file (`Config.cpp`).
6. **PrusaSlicer import extras** and 7. **colour mixing:** features of the archived app. We don't carry them forward.

Porting to 2.5.3 and the per-topic status: `orca-patches.md`.

## Packaging (M1): one framework, one exported symbol
Why: two libslic3r forks (Orca and PrusaSlicer) define the same C++ symbols, so linking both as static libraries into one app fails. Each engine becomes its own dynamic framework that exports only its entry point (SlicerKit SK-22). Per slice:
1. Link the merged archive into a dylib, keeping only the entry symbol: `clang++ -dynamiclib -target <triple> -isysroot <sdk> -Wl,-all_load build/slices/<slice>/libOrcaEngineCore.a -Wl,-exported_symbol,_sk_orca_engine -install_name @rpath/OrcaEngineCore.framework/OrcaEngineCore -lc++ -liconv -framework Foundation -framework CoreFoundation -framework ModelIO -o OrcaEngineCore`.
2. Wrap it as `OrcaEngineCore.framework` with `Info.plist` (bundle id, version, `MinimumOSVersion`), `Headers/` (from `shim/include/`), and `Modules/module.modulemap` (a framework module).
3. `xcodebuild -create-xcframework -framework …` for each slice, then zip, checksum, and sign as today.
4. Verify: `nm -gU` lists only `_sk_orca_engine`; the framework's `LC_ID_DYLIB` is `@rpath/…`; an app that links it launches on device.
Fallback if a framework ever doesn't fit: a single-object prelink per slice (`ld -r -exported_symbol _sk_orca_engine …`) shipped as a static XCFramework.

## Known friction
| Symptom | Cause | Fix |
|---|---|---|
| Boost takes 20–40 min | It's big | Let it run once; the sentinel skips it afterwards; CI caches the sysroot |
| `Could not find a package configuration file provided by "boost_locale"` at libslic3r configure | Orca finds Boost through BoostConfig (CMP0167), which needs a config for every component; the PalmSlice recipe built neither locale nor nowide through b2 | `--with-locale --with-nowide boost.locale.icu=off` in the Boost step; it checks all 13 configs |
| `cmake_minimum_required < 3.5` error | CMake 4 | `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` |
| CGAL compile errors | Wrong CGAL major for the Orca version | The CGAL step installs the version in `engine.lock.json` and replaces a different one |
| Errors after an Xcode update; a duplicate `ios-arm64-maccatalyst` slice | A CMake cache points at an SDK that no longer exists, and clang silently targets Mac Catalyst | Delete that build directory; libslic3r's step always configures fresh |
| `template argument list is expected after a name prefixed by the template keyword` | Clang 19+ with Boost/CGAL headers | `-Wno-missing-template-arg-list-after-template-kw` |
| Header from the wrong libslic3r | An older libslic3r tree on an include path | Orca's prefix first; the sysroot through `-idirafter` |
| Undefined symbols at link | A library missing from the link set | Add it to `scripts/lib/libs-<tag>.txt` |
| Crash in Boost.Log or Filesystem; empty paths | Boost ABI defines missing somewhere | Same defines everywhere (above) |
| `export()` fails at configure | Upstream CMake assumes shared libraries | A minimal wrapper CMakeLists (see the Qhull step) |
| `sysctl: Operation not permitted` | A sandboxed shell (Claude's) | `common.sh` falls back to `getconf _NPROCESSORS_ONLN` |
| A hand-built test app quits at launch on iOS 27 | No `UIApplicationSceneManifest`, or unsigned on the simulator | Add the manifest; `codesign --sign -` (`build-smoke.sh` does both) |
| An executable target fails with a `MACOSX_BUNDLE` error | The iOS toolchain treats executables as app bundles | Build only the library target |

## Using libslic3r
Lessons from calling the engine on iOS; the shim follows them.
- **Sandbox paths:** set libslic3r's temporary directory to the app's `TMPDIR` (its 3MF writer stages files there); point `set_resources_dir` and `set_data_dir` at the bundled profile folder (libslic3r reads `info/` and `flush/` from it while slicing). Never write into the data dir.
- **Profiles:** load vendor bundles with `OrcaFilamentLibrary` first (other vendors' filaments inherit from it), one bundle per vendor, with forward-compatibility substitutions enabled; one broken vendor file must not take the others down.
- **Desktop-only output features off:** clear `post_process` (scripts can't run on iOS); leave thumbnails empty unless the app supplies images through the thumbnail callback; set `filename_format` explicitly.
- **Printer quirks:** set the Bambu flag from `printer_model` as the desktop GUI does; with variable layer heights, organic tree supports assume constant layers, so switch to slim trees.
- **Each slice:** set the plate origin, reset the print's cancel state (`restart()`), apply model and config, `process()` with a status callback for progress.
- **Export:** `Print::export_gcode` fills its result (path conflicts, statistics) without a null check, so always pass a `GCodeProcessorResult`. Report conflicts by object name and height.
- **Cancel** surfaces as `CanceledException`; map it to a distinct error, not a failure.
- **Memory:** slice identical copies once as instances; free the print and model before reading the G-code back.
- **Defaults:** `DynamicPrintConfig::full_print_config()` copies enum-list options without their value tables, so `set_deserialize` into a copy of it crashes (null `keys_map`). Reattach them from each option's definition first (the shim's `reset_to_defaults`).
- **Plate type:** Orca defaults to the Cool Plate, so bed temperatures come from `cool_plate_temp` (35 °C for PLA) unless `curr_bed_type` is set; most printer profiles don't set it.
- **Process-wide state:** the resources, data and temporary directories, the log level and the brim tables (`Model::setExtruderParams`, `setPrintSpeedTable`) are globals: one set of them per process, whatever the number of `sk_engine`s. Two prints at once crash in `setPrintSpeedTable`, so the shim runs one `job_run` at a time per process (`g_slicing`); a waiting job still honors `job_cancel`.

## Trying the engine without SlicerKit's Swift layer
`scripts/smoke/build-smoke.sh [ios-simulator|ios]` builds `SKOrcaSmoke.app`, a tiny iOS app that calls the C ABI from Swift against `build/slices/<slice>/libOrcaEngineCore.a` and bundles the Creality and OrcaFilamentLibrary profiles. On the simulator it signs ad hoc; install and launch it with `xcrun simctl install booted …` and `xcrun simctl launch --console booted io.github.h3ckman.slicerkit.orcasmoke`. It prints its checks and writes them, with the G-code it made, to its Documents folder. The device build links but needs your signing to install.

## Sources
- The archived iOS port: its `BUILDING.md`, `CLAUDE.md`, `additional_notes.md`, `CHANGELOG.md`, `scripts/`, `app/project.yml`, and `app/PalmSlice/slicer_bridge.cpp` at commit `8090dbd`
- OrcaSlicer's `deps/` recipes and `src/libslic3r/CMakeLists.txt` at tags v2.4.2 (`8500fcd`) and v2.5.3 (`40c0512`)
- CGAL's `version.h` at v5.6.2 and v6.2.1

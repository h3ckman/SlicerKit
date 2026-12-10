# Building PrusaSlicer's libslic3r for Apple platforms

What we know before the first build (SlicerKit milestone M2). Keep it current as the build happens. Shared lessons about libslic3r on iOS (toolchain, Boost ABI defines, sandbox paths, memory) are in `docs/orca-build-notes.md`; this page covers what's different for PrusaSlicer.

**Where it comes from.** PalmSlice (Adam Dickin, AGPL-3.0) built PrusaSlicer **2.9.6** for iOS before switching to OrcaSlicer, and sliced real prints with it from an iPhone 14 Pro. That recipe is preserved on the `PrusaSlicerVersion` branch of our archive (`palmslice-8090dbd-2026-11-25.bundle`, kept outside the repos; branch tip `b114e04`, 2026-11-06). We adapt from it, with AGPL notices in every adapted file, into the same layout as SlicerKitOrca (`scripts/`, `patches/<tag>/`, `shim/`), and don't track that project.

## Target
- **PrusaSlicer 2.9.7**, the latest stable (released 2026-11-02; tag `version_2.9.7`, commit `450d70d`). One patch release after the archived recipe, so the port should be small.
- **3.0** is in alpha (alpha 15 at the time of writing), with a large UI overhaul. Watch its libslic3r changes; adopt it after it's stable.

## The archived recipe (2.9.6)
22 steps (0–21): toolchain, clone at the tag with submodules + patch, then Clipper2, Eigen, zlib, libpng, Boost (+ nowide), oneTBB, expat, GMP, MPFR, CGAL 5.6.2 headers, cereal, Qhull, **heatshrink**, **LibBGCode**, libslic3r, stub headers, XCFramework, vendor profiles.

**The patch is small:** it touches only four CMake files (`CMakeLists.txt`, `src/CMakeLists.txt`, `src/libslic3r/CMakeLists.txt`, `src/sla-time-estimates/CMakeLists.txt`). It adds a `SLIC3R_IOS` option that skips CURL, OpenGL, GLEW, NLopt, and OpenVDB (a stub `libcurl` and an `NLopt::nlopt` interface target keep link targets resolvable). Two stub sources come with it (`ArrangeHelper_ios_stub.cpp`, `Thumbnails_ios_stub.cpp`), plus stub headers installed into the sysroot: `libseqarrange/seq_interface.hpp` (sequential-printing arrange without Z3), `nlopt.h` (header only), and nanosvg. Compare that with OrcaSlicer's 79-hunk patch.

**libslic3r configure:** `SLIC3R_GUI=OFF`, `SLIC3R_IOS=ON`, `SLIC3R_BUILD_TESTS=OFF`, `SLIC3R_OPENEXR=OFF`, `SLIC3R_ENABLE_FORMAT_STEP=OFF`, `SLIC3R_STATIC=ON`, `SLIC3R_PCH=OFF`, C++17, `-Wno-missing-template-arg-list-after-template-kw`; Boost static from the sysroot; `nlohmann_json` found through its CMake config.

**LibBGCode** (Prusa's binary G-code library) has to match the PrusaSlicer tag: take the commit from `deps/+LibBGCode/LibBGCode.cmake` at that tag (2.9.6 → `6f4ad7c`, 2.9.7 → `167c8e1`). Built with its command-line tool, tests, and bundled dependencies off, against our zlib and heatshrink.

## Dependencies
| Library | Archived iOS recipe (2.9.6) | PrusaSlicer 2.9.7's own recipe | `engine.lock.json` |
|---|---|---|---|
| Boost | 1.84.0 | 1.83.0 | 1.84.0 (proven on iOS) |
| oneTBB | 2021.9.0 | 2021.5.0 | 2021.9.0 (known to build for iOS) |
| CGAL | 5.6.2 | 5.6.2 | 5.6.2 |
| GMP / MPFR | 6.3.0 / 4.2.2 | 6.2.1 / 4.2.1 | 6.3.0 / 4.2.2 |
| cereal | 1.3.2 | 1.3.0 | 1.3.2 |
| Qhull | 2020.2 | 8.1-alpha3 | 2020.2 (check in M2) |
| expat | 2.5.0 | 2.4.3 | 2.5.0 |
| libpng / zlib | 1.6.43 / unpinned | 1.6.35 / 1.3.1 | 1.6.43 / 1.3.2 |
| Eigen | 3.4.0 | 3.3.7 | 3.4.0 |
| NLopt | header only (stubbed) | 2.5.0 | 2.5.0 (header) |
| heatshrink | 0.4.1 | 0.4.1 | 0.4.1 |
| LibBGCode | commit `6f4ad7c` | commit `167c8e1` | `167c8e1` |
| nlohmann/json | via CMake config | 3.12.0 | 3.12.0 |
| Clipper2 | cloned unpinned | (bundled in the source tree) | pin in M2 |

**Not built for iOS:** CURL, OpenGL/GLEW, OpenVDB (SLA hollowing), OpenEXR, OCCT (STEP import), Z3 (sequential arrange), wxWidgets, OpenCSG. Several of these are SLA or GUI features; an FDM-only engine doesn't miss them.

## Profiles and output
- **Profiles:** PrusaSlicer's INI vendor bundles, loaded with libslic3r's `PresetBundle`. The archived app shipped them all: 3.2 MB, 32 vendors, about 1,000 printers. SlicerKitPrusa bundles a curated Creality subset, like SlicerKitOrca. SlicerKit's *process* is PrusaSlicer's *print settings*.
- **G-code for Klipper:** plain text, not binary (`binary_gcode = 0`); object labels for Klipper's exclude-object (verify which `gcode_label_objects` mode produces `EXCLUDE_OBJECT_DEFINE` with the Klipper flavor); thumbnails through the shim's callback.
- **Feature comments** use `;TYPE:` (`External perimeter`, `Perimeter`, `Internal infill`, …); GCodeKit maps them onto the same features as Orca's `; FEATURE:` lines.
- **Lesson from the archived app:** Prusa's own printer profiles emit an `M862.3 P "…"` model check that needs `printer_model` set; set it in the shim, as the desktop GUI does.

## M2 plan
1. Fill `engines/prusa/` from the `engines/orca` layout (`shim/` with its CMake project, `scripts/`, `Sources/`, `Tests/`, a copy of the workflows), keeping `engine.lock.json`'s engine block.
2. Fork PrusaSlicer; branch `ios/version_2.9.7`; add iOS support to its own `deps/` and CMake as topic commits, the way the Orca fork does (`orca-build-notes.md` › *What the fork changes*), using the archived recipe as a guide.
3. Handle what differs from Orca: heatshrink, LibBGCode, Clipper2, the stub headers.
4. First light on the simulator, then the device; record sizes and times in SlicerKit's `docs/benchmarks.md`.
5. The shim: schema from PrusaSlicer's option registry with the common-setting mapping, INI catalog and resolution, jobs, cancel, statistics. Export only `sk_prusa_engine`; package the dynamic framework.
6. Conformance kit, then golden tests against the PrusaSlicer CLI of the same version; CI; `engine-prusa-2.9.7-r1`; SlicerKit 0.2.0 with SlicerKitPrusa (gate G2).

## Sources
- The archive's `PrusaSlicerVersion` branch: `BUILDING.md`, `CHANGELOG.md`, `PROGRESS.md`, `build.sh`, `scripts/`, `patches/prusaslicer_ios.patch`, `patches/*_ios_stub.cpp`
- PrusaSlicer's `deps/+*/*.cmake` recipes at tag `version_2.9.7`
- [PrusaSlicer on Wikipedia (current stable release)](https://en.wikipedia.org/wiki/PrusaSlicer)

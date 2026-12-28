# Building PrusaSlicer's libslic3r for Apple platforms

SlicerKitPrusa's engine is **PrusaSlicer 3.0**, 3.0.0-beta1 first (tag `version_3.0.0-beta1`, commit `e45e1e9d08`), built the same way as Orca's: the fork [PrusaCore](https://github.com/h3ckman/PrusaCore) builds the slicing engine without the desktop app and publishes it, and this repo adds the shim, the profiles and the package (SK-21, SK-24).

**The engine slices** on the iPhone simulator and the Mac, and its G-code matches PrusaSlicer's own app ([`engines/prusa/Tests/Golden/README.md`](../../engines/prusa/Tests/Golden/README.md)). Real devices and the first release are next: [the plan](https://github.com/h3ckman/forge/blob/main/docs/plans/prusacore.md), [#132](https://github.com/h3ckman/SlicerKit/issues/132). Lessons about libslic3r on iOS that both engines share (toolchain, Boost ABI defines, sandbox paths) are in [`orca-build-notes.md`](orca-build-notes.md).

## How the engine is built
`engines/prusa/scripts/build-engine.sh` does it all, in about 20 seconds once the core is there. `--slice macos` builds one slice; only the full run makes the XCFramework that `Package.swift` uses.
1. **The core**, per slice (iPhone, simulator, Mac): downloaded from the PrusaCore release that `engine.lock.json` names (`fork.core`) and checked against its SHA-256.
2. **The framework**, per slice: `shim/CMakeLists.txt` calls `find_package(PrusaCore)` and links the shim to it. The result exports one symbol, `_sk_prusa_engine`, and carries the profiles in `PrusaResources/` and every license text in `Licenses/`.
3. **The XCFramework**, zipped, with SwiftPM's checksum.

**Sizes (3.0.0-beta1, 2026-12-27):** 24 MB for a slice's framework, of it 3.6 MB of profiles; 30 MB for the zip. In an app, measured as Forge's app measures itself: 8.3 MB more to download, 20.0 MB in the worst case (code that Apple encrypts doesn't compress), 23.2 MB installed.

**Building against the package:** iOS needs `CMAKE_FIND_ROOT_PATH=<package>` as well as `CMAKE_PREFIX_PATH`. Of its 589 headers, 159 include files that aren't shipped, so check that a new one compiles before counting on it.

**Tests:** `scripts/test-shim.sh` runs the shim's own tests on the Mac, one process for each case; `--sanitize address` and `--sanitize thread` run them under Clang's sanitizers. Neither sees inside the core, which is built without them, and two kinds of false alarm from its edges are turned off there. `swift test --filter SlicerKitPrusaTests` runs the engine through SlicerKit.

## What 3.0 means for the shim
- **Profiles** are YAML, for Prusa's own printers only. A printer is put together from parts (printer, nozzle, feeder, sheet), and each print setting and filament carries a condition that says which of those it fits. Files for PrusaSlicer 2.x don't load as they are.
- **What a printer starts with** is its `default_print`, and that print setting's `default_material`. 17 of the bundled printers name one that isn't there: they start with the only print setting of the same layer height (two of them), or with none, and an app asks. PrusaSlicer's app takes the first that fits instead. The shim reports both in the catalog ([`../engines.md`](../engines.md) › *Documents at the boundary*).
- **Supports** are a three-way choice (`none`, `enforcers_only`, `everywhere`) with a style beside it ([`../engines.md`](../engines.md) › *Common settings*).
- **G-code for Klipper** is plain text, with object labels for exclude-object. Feature comments use `;TYPE:`, which GCodeKit maps onto the same features as Orca's `; FEATURE:` lines.
- **Prusa's own printer profiles** write an `M862.3 P "…"` model check. The MK2 and MK3 profiles fill in the name from `printer_model`, so that has to be set; the others write it out.

## What the core does that the shim works around
| What | What the shim does |
|---|---|
| A failed internal check ends the program, also on one of oneTBB's threads | Turns it into an error, with a handler set before anything reads a profile, for as long as the engine works (`with_threads`). It can't help in functions that are `noexcept`: `Image.hpp` lines 28 and 33, `PrintObject.cpp:2748`, `GCode.cpp:925` |
| A model far off the bed fails a check on the range of coordinates | Compares the sizes in millimeters first, and names the object that's outside |
| Arranging is a library of the app's (`slic3r-biz-arrange`), which PrusaCore's package doesn't have | Sets the objects in rows, 6 mm apart |
| Working out which profiles fit each printer takes 4 to 5 seconds on one thread | Uses every processor SlicerKit offers, and keeps the bundled list for as long as the app runs |
| G-code pictures come from the desktop app's window | Draws them itself, without a GPU (`picture.cpp`) |
| Two profiles of the Ender-3 Pro lose a value in 3.0's reader: ABS's `top_fan_speed = 0`, and `external_fill_pattern = rectilinear` | Nothing; the app has the same |

## Memory
PrusaSlicer 3.0 keeps the whole G-code in memory, with a record of every move beside it. So the number of moves counts more than the number of triangles: round walls, many of them, in thin layers. Three things make far more of them, and `job_estimate` counts each:

- **The infill pattern.** Curves and cells cost the most. At 15%, a 200 mm cube takes 281 MB with grid infill, 3,629 MB with honeycomb and 8,906 MB with gyroid. Honeycomb, 3D honeycomb and the Hilbert curve grow with the square of the density. Gyroid grows a little slower, since its waves have as many points as a tolerance asks for. Line, cubic, triangles, grid, and the other patterns made of straight lines need nothing of their own: a 100 mm cube takes 122 to 133 MB with each of them. Concentric infill follows the outline, so it's cheap in a box and expensive in a round part.
- **Organic supports.** Their branches go down through every layer, so they take memory by the area that they hold up, divided by the layer height. Grid and snug supports take little.
- **A rough surface,** as on a 3D scan. PrusaSlicer smooths the outlines of a smooth part, however fine its triangles are, but it keeps the corners of a rough one. The angle between neighboring triangles tells the two apart.

`job_estimate` is fitted to the slices below, and `PrusaMemoryTests` holds it to every one of them: never below what the slice took, and at most twice as much where that's over 300 MB. Measured in one series on a Mac with six threads (2026-12-28): the footprint at its highest, for a CORE One with its default profiles (0.2 mm layers, 2 walls, 15% grid infill), by way of the C interface. The balls have wide, flat bumps. The scans are the same balls with noise of up to 0.2 mm on every point. A phone still has to confirm the numbers.

| Model | Triangles | Settings | Takes | Estimate |
|---|---|---|---|---|
| Ball, 20 mm | 6,240 |  | 107 MB | 212 MB |
| Ball, 50 mm | 6,240 |  | 218 MB | 333 MB |
| Ball, 50 mm | 159,200 |  | 325 MB | 477 MB |
| Ball, 50 mm | 998,000 |  | 714 MB | 1,181 MB |
| Ball, 100 mm | 528 |  | 260 MB | 280 MB |
| Ball, 100 mm | 6,240 |  | 427 MB | 498 MB |
| Ball, 100 mm | 6,240 | 6 walls | 624 MB | 745 MB |
| Ball, 100 mm | 159,200 |  | 616 MB | 946 MB |
| Ball, 100 mm | 159,200 | 0.1 mm layers | 1,089 MB | 1,582 MB |
| Ball, 150 mm | 159,200 |  | 1,105 MB | 1,729 MB |
| Nine balls, 60 mm | 56,160 |  | 1,150 MB | 1,833 MB |
| Cube, 50 mm | 12 |  | 83 MB | 187 MB |
| Cube, 100 mm | 12 |  | 125 MB | 222 MB |
| Cube, 200 mm | 12 |  | 281 MB | 456 MB |
| Cube, 100 mm | 12 | line | 124 MB | 222 MB |
| Cube, 100 mm | 12 | cubic | 128 MB | 222 MB |
| Cube, 100 mm | 12 | triangles | 128 MB | 222 MB |
| Cube, 100 mm | 12 | concentric | 125 MB | 233 MB |
| Ball, 100 mm | 159,200 | concentric | 873 MB | 1,389 MB |
| Ball, 100 mm | 159,200 | concentric, 60% | 2,050 MB | 2,768 MB |
| Cube, 60 mm | 12 | honeycomb, 5% | 97 MB | 200 MB |
| Cube, 60 mm | 12 | honeycomb, 60% | 1,699 MB | 2,047 MB |
| Cube, 100 mm | 12 | honeycomb | 537 MB | 753 MB |
| Cube, 150 mm | 12 | honeycomb | 1,766 MB | 2,096 MB |
| Cube, 200 mm | 12 | honeycomb | 3,629 MB | 4,705 MB |
| Cube, 60 mm | 12 | gyroid, 5% | 142 MB | 280 MB |
| Cube, 60 mm | 12 | gyroid, 60% | 1,668 MB | 2,772 MB |
| Cube, 60 mm | 12 | gyroid, 0.1 mm layers | 645 MB | 1,013 MB |
| Cube, 100 mm | 12 | gyroid | 1,652 MB | 2,088 MB |
| Cube, 150 mm | 12 | gyroid | 4,687 MB | 6,603 MB |
| Cube, 200 mm | 12 | gyroid | 8,906 MB | 15,387 MB |
| Nine balls, 60 mm | 56,160 | gyroid | 2,055 MB | 3,729 MB |
| Cube, 100 mm | 12 | 3D honeycomb | 897 MB | 1,070 MB |
| Cube, 200 mm | 12 | 3D honeycomb | 5,323 MB | 7,242 MB |
| Cube, 100 mm | 12 | Hilbert curve | 483 MB | 679 MB |
| Cube, 200 mm | 12 | Hilbert curve | 3,186 MB | 4,115 MB |
| Cube, 100 mm | 12 | Archimedean chords | 593 MB | 772 MB |
| Cube, 200 mm | 12 | Archimedean chords | 2,873 MB | 4,862 MB |
| Cube, 100 mm | 12 | octagram spiral | 197 MB | 281 MB |
| Cube, 200 mm | 12 | octagram spiral | 534 MB | 692 MB |
| Scan, 40 mm | 358,800 |  | 612 MB | 821 MB |
| Scan, 60 mm | 159,200 |  | 613 MB | 857 MB |
| Scan, 60 mm | 638,400 |  | 1,068 MB | 1,436 MB |
| Scan, 60 mm | 159,200 | 6 walls | 809 MB | 1,305 MB |
| Scan, 60 mm | 159,200 | gyroid | 750 MB | 1,068 MB |
| Scan, 100 mm | 269,360 |  | 1,449 MB | 1,847 MB |
| Scan, 100 mm | 638,400 |  | 1,847 MB | 2,325 MB |
| Scan, 100 mm | 638,400 | 0.1 mm layers | 3,097 MB | 3,939 MB |
| Ball, 100 mm | 159,200 | organic supports | 749 MB | 1,149 MB |
| Ball, 150 mm | 39,600 | organic supports | 1,262 MB | 1,856 MB |
| Nine balls, 60 mm | 56,160 | organic supports | 1,255 MB | 2,502 MB |
| Table, 40 mm wide, 30 mm high | 24 | organic supports | 211 MB | 322 MB |
| Table, 40 mm wide, 120 mm high | 24 | organic supports | 255 MB | 335 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports | 602 MB | 749 MB |
| Table, 80 mm wide, 120 mm high | 24 | organic supports | 640 MB | 758 MB |
| Table, 120 mm wide, 60 mm high | 24 | organic supports | 1,039 MB | 1,455 MB |
| Table, 180 mm wide, 200 mm high | 24 | organic supports | 2,595 MB | 3,063 MB |
| Six tables, 60 mm wide, 60 mm high | 144 | organic supports | 1,662 MB | 2,135 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.1 mm layers | 1,168 MB | 1,323 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.3 mm layers | 416 MB | 558 MB |
| Table, 80 mm wide, 60 mm high | 24 | snug supports | 93 MB | 278 MB |

A table is a square top, 2.5 mm thick, on a leg of 6 × 6 mm: a small part that needs large supports.

Twelve more slices that the fit wasn't made from, with other textures, nozzles of 0.25 and 0.8 mm and mixed settings, took between a half and nine tenths of their estimate. The same slice can take up to about a tenth more or less from one run to the next. One run of the 200 mm gyroid cube took 11,036 MB instead of 8,906, still well under its estimate.

[`../on-device.md`](../on-device.md) has some of these slices as kinds of plate.

Working out the list of printers takes 60 MB on 6 threads and 98 MB on 14, once per app.

## History: the 2.9.6 recipe
Everything from here on describes an older iOS port of PrusaSlicer 2.9.6 and our first plan for 2.9.7. **It isn't how this engine is built.** Its dependency problems are still worth reading; its patches and stubs don't apply to 3.0. That port did show PrusaSlicer slicing real prints on an iPhone 14 Pro.

### The archived recipe (2.9.6)
22 steps (0–21): toolchain, clone at the tag with submodules + patch, then Clipper2, Eigen, zlib, libpng, Boost (+ nowide), oneTBB, expat, GMP, MPFR, CGAL 5.6.2 headers, cereal, Qhull, **heatshrink**, **LibBGCode**, libslic3r, stub headers, XCFramework, vendor profiles.

**The patch is small:** it touches only four CMake files (`CMakeLists.txt`, `src/CMakeLists.txt`, `src/libslic3r/CMakeLists.txt`, `src/sla-time-estimates/CMakeLists.txt`). It adds a `SLIC3R_IOS` option that skips CURL, OpenGL, GLEW, NLopt, and OpenVDB (a stub `libcurl` and an `NLopt::nlopt` interface target keep link targets resolvable). Two stub sources come with it (`ArrangeHelper_ios_stub.cpp`, `Thumbnails_ios_stub.cpp`), plus stub headers installed into the sysroot: `libseqarrange/seq_interface.hpp` (sequential-printing arrange without Z3), `nlopt.h` (header only), and nanosvg. Compare that with OrcaSlicer's 79-hunk patch.

**libslic3r configure:** `SLIC3R_GUI=OFF`, `SLIC3R_IOS=ON`, `SLIC3R_BUILD_TESTS=OFF`, `SLIC3R_OPENEXR=OFF`, `SLIC3R_ENABLE_FORMAT_STEP=OFF`, `SLIC3R_STATIC=ON`, `SLIC3R_PCH=OFF`, C++17, `-Wno-missing-template-arg-list-after-template-kw`; Boost static from the sysroot; `nlohmann_json` found through its CMake config.

**LibBGCode** (Prusa's binary G-code library) has to match the PrusaSlicer tag: take the commit from `deps/+LibBGCode/LibBGCode.cmake` at that tag (2.9.6 → `6f4ad7c`, 2.9.7 → `167c8e1`). Built with its command-line tool, tests, and bundled dependencies off, against our zlib and heatshrink.

### Dependencies (2.9.6 and 2.9.7)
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

### Sources
- PrusaSlicer's `deps/+*/*.cmake` recipes at tag `version_2.9.7`
- [PrusaSlicer on Wikipedia (current stable release)](https://en.wikipedia.org/wiki/PrusaSlicer)

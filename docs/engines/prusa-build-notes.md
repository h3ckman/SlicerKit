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
| A failed internal check ends the program, also on one of oneTBB's threads | Turns it into an error, with a handler set before anything reads a profile, for as long as the engine works (`with_threads`). What works out the profiles (`PresetEvaluator`) sets a handler of its own, so the shim sets its again after each one that's made or destroyed. It can't help in functions that are `noexcept`: `Image.hpp` lines 28 and 33, `PrintObject.cpp:2748`, `GCode.cpp:925` |
| Fuzzy skin with a point distance of 0 never gets to the end of a wall | Refuses a distance under 0.01 mm when fuzzy skin is on, before the slice starts (`check_together`) |
| A model far off the bed fails a check on the range of coordinates | Compares the sizes in millimeters first, and names the object that's outside |
| Arranging is a library of the app's (`slic3r-biz-arrange`), which PrusaCore's package doesn't have | Sets the objects in rows, 6 mm apart |
| Working out which profiles fit each printer takes 4 to 5 seconds on one thread | Uses every processor SlicerKit offers, and keeps the bundled list for as long as the app runs |
| G-code pictures come from the desktop app's window | Draws them itself, without a GPU (`picture.cpp`) |
| Two profiles of the Ender-3 Pro lose a value in 3.0's reader: ABS's `top_fan_speed = 0`, and `external_fill_pattern = rectilinear` | Nothing; the app has the same |

## Memory
PrusaSlicer 3.0 keeps the whole G-code in memory, with a record of every move beside it. So the number of moves counts more than the number of triangles: round walls, many of them, in thin layers.

**What the estimate is for:** refusing a plate that clearly won't fit. It isn't a promise. While a slice runs, critical memory pressure cancels it with `insufficientMemory`; that's the second line ([`../on-device.md`](../on-device.md)). So `job_estimate` counts most of what makes far more moves, and has room for the difference between runs. What it leaves out or gets wrong is listed below the table. It counts:

- **The infill pattern.** Curves and cells cost the most. At 15%, a 200 mm cube takes 308 MB with grid infill, 3,629 MB with honeycomb and 11,036 MB with gyroid. Honeycomb, 3D honeycomb and the Hilbert curve grow with the square of the density. Gyroid grows more slowly, by the power 4/3, since its waves have as many points as a tolerance asks for: from 5% to 60% the estimate counts about 27 times as much for it, and 144 times for honeycomb. Archimedean chords take more in many small parts than in one large part. The patterns made of straight lines are counted by the space that they fill. Many short lines, in thin walls or small parts, take more than that. Concentric infill follows the outline, so it's cheap in a box and expensive in a round part.
- **Fuzzy skin,** outside or on all walls: a point at each step along the outside wall. It takes a 200 mm cube from 308 MB to 1,167 MB, and at half the point distance twice as much comes on top.
- **Scarf seams along whole walls,** which cut them into pieces of 1 mm: 1,409 MB for the same cube.
- **Ironing all solid surfaces,** on slopes only, as on a round part: its lines are only 0.1 mm apart. It takes a 100 mm ball from 668 MB to 1,217 MB.
- **Hilbert curves on tops and bottoms,** and a solid layer every so many layers.
- **Organic supports.** Their branches go down through every layer, so they take memory by the area that they hold up, divided by the layer height.
- **Grid and snug supports,** by the space that they fill. Lines take little. The honeycomb pattern has cells there as in infill: 2,701 MB under a top of 180 mm, 200 mm up, instead of 202 MB.
- **A rough surface,** as on a 3D scan. PrusaSlicer smooths the outlines of a smooth part, however fine its triangles are, but it keeps the corners of a rough one. The angle between neighboring triangles tells the two apart. With `gcode_resolution` at 0 it smooths nothing, so round and rough parts have more corners. A cube has no more than before.

`job_estimate` is fitted to the slices below, and `PrusaMemoryTests` holds it to every one of them: at least the highest of the runs measured here, and at most 2.25 times that where it's over 300 MB. Measured on a Mac with six threads (2026-12-28): the footprint at its highest, for a CORE One with its default profiles (0.2 mm layers, 2 walls, 15% grid infill), by way of the C interface. The balls have wide, flat bumps. The scans are the same balls with noise of up to 0.2 mm on every point. A phone still has to confirm the numbers.

| Model | Triangles | Settings | Takes | Estimate |
|---|---|---|---|---|
| Ball, 20 mm | 6,240 | | 107 MB | 216 MB |
| Ball, 50 mm | 6,240 | | 219 MB | 351 MB |
| Ball, 50 mm | 159,200 | | 331 MB | 496 MB |
| Ball, 50 mm | 998,000 | | 714 MB | 1,200 MB |
| Ball, 100 mm | 528 | | 260 MB | 290 MB |
| Ball, 100 mm | 6,240 | | 435 MB | 533 MB |
| Ball, 100 mm | 6,240 | 6 walls | 624 MB | 815 MB |
| Ball, 100 mm | 159,200 | | 668 MB | 1,019 MB |
| Ball, 100 mm | 159,200 | 10 walls | 1,336 MB | 2,185 MB |
| Ball, 100 mm | 159,200 | 0.1 mm layers | 1,089 MB | 1,728 MB |
| Ball, 100 mm | 159,200 | 0.07 mm layers | 1,506 MB | 2,335 MB |
| Ball, 150 mm | 159,200 | | 1,151 MB | 1,890 MB |
| Nine balls, 60 mm | 56,160 | | 1,192 MB | 2,023 MB |
| Cube, 50 mm | 12 | | 121 MB | 188 MB |
| Cube, 100 mm | 12 | | 161 MB | 223 MB |
| Cube, 200 mm | 12 | | 308 MB | 460 MB |
| Cube, 100 mm | 12 | line | 124 MB | 223 MB |
| Cube, 100 mm | 12 | cubic | 133 MB | 223 MB |
| Cube, 100 mm | 12 | triangles | 132 MB | 223 MB |
| Cube, 100 mm | 12 | concentric | 127 MB | 235 MB |
| Ball, 100 mm | 159,200 | concentric | 911 MB | 1,462 MB |
| Ball, 100 mm | 159,200 | concentric, 60% | 2,270 MB | 2,841 MB |
| Cube, 60 mm | 12 | honeycomb, 5% | 99 MB | 202 MB |
| Cube, 60 mm | 12 | honeycomb, 60% | 1,710 MB | 2,201 MB |
| Cube, 100 mm | 12 | honeycomb | 537 MB | 799 MB |
| Cube, 150 mm | 12 | honeycomb | 1,769 MB | 2,248 MB |
| Cube, 200 mm | 12 | honeycomb | 3,629 MB | 5,062 MB |
| Cube, 60 mm | 12 | gyroid, 5% | 142 MB | 281 MB |
| Cube, 60 mm | 12 | gyroid, 60% | 1,703 MB | 2,773 MB |
| Cube, 60 mm | 12 | gyroid, 0.1 mm layers | 655 MB | 1,015 MB |
| Cube, 100 mm | 12 | gyroid | 1,698 MB | 2,090 MB |
| Cube, 150 mm | 12 | gyroid | 4,687 MB | 6,605 MB |
| Cube, 200 mm | 12 | gyroid | 11,036 MB | 15,391 MB |
| Nine balls, 60 mm | 56,160 | gyroid | 2,066 MB | 3,919 MB |
| Cube, 100 mm | 12 | 3D honeycomb | 897 MB | 1,145 MB |
| Cube, 100 mm | 12 | Hilbert curve | 505 MB | 681 MB |
| Cube, 100 mm | 12 | Archimedean chords | 600 MB | 743 MB |
| 40 cubes, 20 mm | 480 | Archimedean chords | 493 MB | 641 MB |
| 100 cubes, 10 mm | 1,200 | Archimedean chords, 30% | 349 MB | 672 MB |
| Cube, 100 mm | 12 | octagram spiral | 197 MB | 282 MB |
| Cube, 200 mm | 12 | 3D honeycomb | 5,323 MB | 7,836 MB |
| Cube, 200 mm | 12 | Hilbert curve | 3,186 MB | 4,118 MB |
| Cube, 200 mm | 12 | Archimedean chords | 2,873 MB | 4,110 MB |
| Cube, 200 mm | 12 | octagram spiral | 534 MB | 696 MB |
| Cube, 200 mm | 12 | rectilinear, 100% | 969 MB | 1,886 MB |
| Cube, 200 mm | 12 | every second layer solid | 552 MB | 1,173 MB |
| Ball, 100 mm | 159,200 | 12 solid layers | 855 MB | 1,019 MB |
| Ball, 150 mm | 159,200 | 12 solid layers | 1,654 MB | 1,890 MB |
| Cube, 100 mm | 12 | Hilbert curve on top and bottom | 219 MB | 318 MB |
| Cube, 200 mm | 12 | Hilbert curve on top and bottom | 575 MB | 837 MB |
| Nine cubes, 50 mm | 108 | Hilbert curve on top and bottom | 335 MB | 496 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces | 1,217 MB | 1,749 MB |
| Ball, 150 mm | 159,200 | ironing all solid surfaces | 2,164 MB | 3,532 MB |
| Nine balls, 60 mm | 56,160 | ironing all solid surfaces | 2,788 MB | 4,410 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.1 mm layers | 1,881 MB | 2,510 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.2 mm apart | 887 MB | 1,384 MB |
| Cube, 100 mm | 12 | fuzzy skin | 354 MB | 512 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.4 mm apart | 588 MB | 800 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.2 mm apart | 1,034 MB | 1,377 MB |
| Cube, 200 mm | 12 | fuzzy skin | 1,167 MB | 1,614 MB |
| Four cubes, 60 mm | 48 | fuzzy skin, 0.1 mm layers | 892 MB | 1,138 MB |
| Ball, 100 mm | 159,200 | fuzzy skin, points 0.3 mm apart | 936 MB | 1,520 MB |
| Scan, 60 mm | 159,200 | fuzzy skin | 564 MB | 1,004 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls | 348 MB | 601 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, outside only | 234 MB | 412 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, pieces of 0.5 mm | 631 MB | 979 MB |
| Cube, 200 mm | 12 | scarf seams along whole walls | 1,409 MB | 1,970 MB |
| 16 cubes, 40 mm | 192 | scarf seams | 256 MB | 431 MB |
| Ball, 100 mm | 6,240 | scarf seams along whole walls | 600 MB | 778 MB |
| Scan, 40 mm | 358,800 | | 612 MB | 861 MB |
| Scan, 60 mm | 159,200 | | 613 MB | 921 MB |
| Scan, 60 mm | 638,400 | | 1,093 MB | 1,521 MB |
| Scan, 60 mm | 159,200 | 6 walls | 851 MB | 1,433 MB |
| Scan, 60 mm | 159,200 | gyroid | 751 MB | 1,132 MB |
| Scan, 100 mm | 269,360 | | 1,539 MB | 2,015 MB |
| Scan, 100 mm | 638,400 | | 1,847 MB | 2,513 MB |
| Scan, 100 mm | 638,400 | 0.1 mm layers | 3,186 MB | 4,315 MB |
| Ball, 100 mm | 6,240 | `gcode_resolution` 0 | 520 MB | 667 MB |
| Ball, 100 mm | 998,000 | `gcode_resolution` 0 | 1,355 MB | 2,291 MB |
| Ball, 150 mm | 159,200 | `gcode_resolution` 0 | 1,473 MB | 3,140 MB |
| Scan, 60 mm | 159,200 | `gcode_resolution` 0 | 909 MB | 1,419 MB |
| Scan, 100 mm | 638,400 | `gcode_resolution` 0 | 3,023 MB | 3,977 MB |
| Ball, 100 mm | 159,200 | organic supports | 845 MB | 1,284 MB |
| Ball, 150 mm | 39,600 | organic supports | 1,264 MB | 2,131 MB |
| Nine balls, 60 mm | 56,160 | organic supports | 1,358 MB | 2,899 MB |
| Table, 40 mm wide, 30 mm high | 24 | organic supports | 211 MB | 366 MB |
| Table, 40 mm wide, 120 mm high | 24 | organic supports | 255 MB | 380 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports | 617 MB | 925 MB |
| Table, 80 mm wide, 120 mm high | 24 | organic supports | 640 MB | 935 MB |
| Table, 120 mm wide, 60 mm high | 24 | organic supports | 1,180 MB | 1,849 MB |
| Table, 180 mm wide, 200 mm high | 24 | organic supports | 2,629 MB | 3,950 MB |
| Six tables, 60 mm wide, 60 mm high | 144 | organic supports | 1,662 MB | 2,730 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.1 mm layers | 1,168 MB | 1,674 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.3 mm layers | 416 MB | 675 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches of at most 20° | 1,203 MB | 1,341 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches with double walls | 1,116 MB | 1,341 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, dense branches (0.5 mm apart, top rate 60%) | 1,085 MB | 1,341 MB |
| Table, 80 mm wide, 60 mm high | 24 | snug supports | 98 MB | 193 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports | 202 MB | 324 MB |
| Table, 180 mm wide, 200 mm high | 24 | grid supports, 0.5 mm apart | 273 MB | 512 MB |
| Ball, 100 mm | 39,600 | snug supports | 568 MB | 918 MB |
| Ball, 150 mm | 159,200 | snug supports | 1,116 MB | 1,891 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern | 280 MB | 495 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 0.1 mm layers | 295 MB | 506 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 1 mm apart | 773 MB | 1,080 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports, honeycomb pattern | 2,701 MB | 3,561 MB |

A table is a square top, 2.5 mm thick, on a leg of 6 × 6 mm: a small part that needs large supports.

**How far runs are apart:** the same slice mostly takes up to about a tenth more or less from one run to the next, and sometimes a good deal more. The widest seen: 83 to 121 MB for the 50 mm cube, 113 to 161 MB for the 100 mm cube, 1,327 to 1,662 MB for the six tables with organic supports, 8,876 to 11,036 MB for the 200 mm gyroid cube, 1,039 to 1,180 MB for the 120 mm table with organic supports, and 749 to 845 MB for the 100 mm ball with organic supports. Every slice whose estimate is less than a quarter above its highest run was measured at least three more times.

Twelve more slices that an earlier fit wasn't made from, with other textures, nozzles of 0.25 and 0.8 mm and mixed settings, took between a half and nine tenths of its estimate.

**What the estimate doesn't count, or gets wrong.** [SlicerKit#158](https://github.com/h3ckman/SlicerKit/issues/158) is about the first three:

- **Many short infill lines: too low.** Thin walls, and many small parts, can take far more than the estimate at high infill. It counts straight lines by the space that they fill, but each one is about two moves, however short it is.
- **Ironing all solid surfaces where whole layers are ironed: too low.** PrusaSlicer irons a layer's whole area when the layer has no sparse infill, as in walls that leave no room for it, or when infill is over 95%. The estimate counts this ironing on slopes only, so such a part can take far more.
- **Hollow parts: too high.** The space of a closed cavity is added to the infill instead of taken away, so a plate that fits can look too big.
- **Settings that add few moves.** One slice of a 100 mm cube and of a 100 mm ball (159,200 triangles) for each, which take 113 MB and 651 MB without it. The estimate for the two is 223 MB and 1,019 MB:

  | Setting | Cube | Ball |
  |---|---|---|
  | Raft of 5 layers | 119 MB | 686 MB |
  | Brim, 20 mm | 116 MB | 709 MB |
  | 10 skirts of 100 layers | 124 MB | 718 MB |
  | Draft shield | 120 MB | 638 MB |
  | Classic walls | 115 MB | 693 MB |
  | Classic walls with thin walls | 115 MB | 701 MB |
  | Extra perimeters | 113 MB | 637 MB |
  | Staggered inner seams at random places | 116 MB | 644 MB |
  | All widths at 0.3 mm | 136 MB | 753 MB |
  | 12 solid layers at top and bottom | 120 MB | 855 MB |
  | Interface shells | 116 MB | 597 MB |
  | Tops and bottoms: concentric | 112 MB | 708 MB |
  | Tops and bottoms: Archimedean chords | 133 MB | 638 MB |
  | Tops and bottoms: octagram spiral | 118 MB | 656 MB |
  | Ironing the top surfaces | 117 MB | 668 MB |
  | No infill anchors | 151 MB | 631 MB |
  | Infill every 2 layers | 91 MB | 642 MB |
  | No arcs | 116 MB | 642 MB |
  | Wiping at each retraction | 117 MB | 710 MB |
  | Avoiding walls on travel moves | 114 MB | 643 MB |
  | The pressure equalizer | 123 MB | 655 MB |
  | Comments in the G-code | 116 MB | 732 MB |
  | Spiral vase | 65 MB | 436 MB |

- **What grid and snug supports have beside their pattern.** Under a 100 mm top, 60 mm up, they take 86 to 98 MB with a sheath, contact loops, a concentric interface or 10 interface layers, against 96 MB without.
- **Two or more organic branch settings at once.** Under a 100 mm top, 60 mm up, one alone takes up to 28% more (1,203 MB with branches of at most 20°, instead of 941 MB), and the estimate has room for that.
- **A mesh with parts of a surface turned the wrong way.** The infill is counted from the space inside, which comes out too small. It's rare: a mesh that's wholly inside out or mirrored is counted right, and so is a shell turned by itself.
- **Scarf seams that aren't along whole walls,** when a layer has many holes or islands: one seam for each layer is counted. Their seams are 20 mm long, so it takes a lot of them.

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

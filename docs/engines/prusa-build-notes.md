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

**What the estimate is for:** refusing a plate that clearly won't fit. It isn't a promise. While a slice runs, critical memory pressure cancels it with `insufficientMemory`; that's the second line ([`../on-device.md`](../on-device.md)). So `job_estimate` counts most of what makes far more moves, and has room for the difference between runs. What it leaves out or gets wrong is listed below the tables. It counts:

- **Straight infill lines, by the outline that they end at.** A line is about two moves, however long it is. So thin walls and many small parts take as much as a large part with the same outline: at 100% infill, an open box of 200 mm with 3 mm walls takes 1,690 MB, and a solid cube of 200 mm 969 MB. Triangles, stars and cubic have lines in three directions that cross each other, and take more: 3,263 MB for the solid cube with triangles. For triangles and cubic it grows faster than the number of lines, up to a limit: the same box takes 5,459 MB with triangles at 100%. Copies of a part add only their own lines, so four boxes of 100 mm take 2,283 MB.
- **Solid layers,** near the top and the bottom and every so many layers, and small areas that `solid_infill_below_area` makes solid, as straight lines at 100%.
- **Infill in curves and cells.** It costs the most. At 15%, a 200 mm cube takes 308 MB with grid infill, 3,629 MB with honeycomb and 11,036 MB with gyroid. The cells of honeycomb, 3D honeycomb and the Hilbert curve grow with the square of the density. Gyroid grows more slowly, by the power 4/3, since its waves have as many points as a tolerance asks for. From 5% to 60%, that's 144 times as much for honeycomb's cells and about 27 times for gyroid's waves, without the lines beside them. Both count only where the walls leave room. Archimedean chords take more in many small parts than in one large part. Concentric infill follows the outline, so it's cheap in a box and expensive in a round part.
- **Cavities.** The space inside a closed cavity is empty, so it's taken away. A shell beside the others that's turned the wrong way by mistake is solid in the slice, and counts like any other.
- **What a filament, the printer or a tool sets for itself.** The core goes through a print's values, then the tool's, the printer's and the filament's, and the last one wins. The estimate reads them in the same way. In the bundled profiles it matters for the XL: with a 0.6 mm nozzle its print profile says 15% infill, and its tool profile 20%.
- **Fuzzy skin,** outside or on all walls: a point at each step along the outside wall. It takes a 200 mm cube from 308 MB to 1,167 MB, and at half the point distance twice as much comes on top.
- **Scarf seams along whole walls,** which cut them into pieces of 1 mm: 1,409 MB for the same cube.
- **Ironing all solid surfaces,** with lines that are only 0.1 mm apart. On slopes it takes a 100 mm ball from 668 MB to 1,217 MB. PrusaSlicer irons a layer whole, walls too, when the layer has no sparse infill: where walls leave no room for it, where a small area is made solid, or with infill over 95%. An open box of 100 mm with 1.2 mm walls takes 1,626 MB that way, and a solid cube of 200 mm 4,927 MB.
- **Hilbert curves on tops and bottoms.**
- **Organic supports.** Their branches go down through every layer, so they take memory by the area that they hold up, divided by the layer height.
- **Grid and snug supports,** by the space that they fill. Lines take little. The honeycomb pattern has cells there as in infill: 2,701 MB under a top of 180 mm, 200 mm up, instead of 202 MB.
- **A rough surface,** as on a 3D scan. PrusaSlicer smooths the outlines of a smooth part, however fine its triangles are, but it keeps the corners of a rough one. The angle between neighboring triangles tells the two apart. With `gcode_resolution` at 0 it smooths nothing, so round and rough parts have more corners. A cube has no more than before.

`job_estimate` is fitted to the slices in the tables below, and `PrusaMemoryTests` holds it to every one of them: at least the highest of the runs measured here, and at most 2.25 times that where it's over 300 MB. Measured on a Mac with six threads (2026-12-28): the footprint at its highest, for a CORE One with its default profiles (0.2 mm layers, 2 walls, 15% grid infill), by way of the C interface for the first table and in the Swift tests for the others. A known plate of 969 MB came to 989 MB there. The balls have wide, flat bumps. The scans are the same balls with noise of up to 0.2 mm on every point. A phone still has to confirm the numbers.

| Model | Triangles | Settings | Takes | Estimate |
|---|---|---|---|---|
| Ball, 20 mm | 6,240 | | 107 MB | 217 MB |
| Ball, 50 mm | 6,240 | | 219 MB | 359 MB |
| Ball, 50 mm | 159,200 | | 331 MB | 504 MB |
| Ball, 50 mm | 998,000 | | 714 MB | 1,208 MB |
| Ball, 100 mm | 528 | | 260 MB | 312 MB |
| Ball, 100 mm | 6,240 | | 435 MB | 555 MB |
| Ball, 100 mm | 6,240 | 6 walls | 624 MB | 837 MB |
| Ball, 100 mm | 159,200 | | 668 MB | 1,041 MB |
| Ball, 100 mm | 159,200 | 10 walls | 1,336 MB | 2,207 MB |
| Ball, 100 mm | 159,200 | 0.1 mm layers | 1,089 MB | 1,771 MB |
| Ball, 100 mm | 159,200 | 0.07 mm layers | 1,506 MB | 2,397 MB |
| Ball, 150 mm | 159,200 | | 1,151 MB | 1,919 MB |
| Nine balls, 60 mm | 56,160 | | 1,192 MB | 2,124 MB |
| Cube, 50 mm | 12 | | 121 MB | 200 MB |
| Cube, 100 mm | 12 | | 161 MB | 252 MB |
| Cube, 200 mm | 12 | | 308 MB | 438 MB |
| Cube, 100 mm | 12 | line | 124 MB | 252 MB |
| Cube, 100 mm | 12 | cubic | 133 MB | 259 MB |
| Cube, 100 mm | 12 | triangles | 132 MB | 259 MB |
| Cube, 100 mm | 12 | concentric | 127 MB | 208 MB |
| Ball, 100 mm | 159,200 | concentric | 911 MB | 1,448 MB |
| Ball, 100 mm | 159,200 | concentric, 60% | 2,270 MB | 2,776 MB |
| Cube, 60 mm | 12 | honeycomb, 5% | 99 MB | 213 MB |
| Cube, 60 mm | 12 | honeycomb, 60% | 1,710 MB | 2,197 MB |
| Cube, 100 mm | 12 | honeycomb | 537 MB | 849 MB |
| Cube, 150 mm | 12 | honeycomb | 1,769 MB | 2,323 MB |
| Cube, 200 mm | 12 | honeycomb | 3,629 MB | 5,131 MB |
| Cube, 60 mm | 12 | gyroid, 5% | 142 MB | 283 MB |
| Cube, 60 mm | 12 | gyroid, 60% | 1,703 MB | 2,672 MB |
| Cube, 60 mm | 12 | gyroid, 0.1 mm layers | 655 MB | 997 MB |
| Cube, 100 mm | 12 | gyroid | 1,698 MB | 2,051 MB |
| Cube, 150 mm | 12 | gyroid | 4,687 MB | 6,479 MB |
| Cube, 200 mm | 12 | gyroid | 11,036 MB | 15,100 MB |
| Nine balls, 60 mm | 56,160 | gyroid | 2,066 MB | 3,879 MB |
| Cube, 100 mm | 12 | 3D honeycomb | 897 MB | 1,140 MB |
| Cube, 100 mm | 12 | Hilbert curve | 505 MB | 736 MB |
| Cube, 100 mm | 12 | Archimedean chords | 600 MB | 716 MB |
| 40 cubes, 20 mm | 480 | Archimedean chords | 493 MB | 670 MB |
| 100 cubes, 10 mm | 1,200 | Archimedean chords, 30% | 349 MB | 707 MB |
| Cube, 100 mm | 12 | octagram spiral | 197 MB | 354 MB |
| Cube, 200 mm | 12 | 3D honeycomb | 5,323 MB | 7,681 MB |
| Cube, 200 mm | 12 | Hilbert curve | 3,186 MB | 4,203 MB |
| Cube, 200 mm | 12 | Archimedean chords | 2,873 MB | 3,868 MB |
| Cube, 200 mm | 12 | octagram spiral | 534 MB | 847 MB |
| Cube, 200 mm | 12 | rectilinear, 100% | 969 MB | 1,676 MB |
| Cube, 200 mm | 12 | every second layer solid | 552 MB | 1,062 MB |
| Ball, 100 mm | 159,200 | 12 solid layers | 855 MB | 1,047 MB |
| Ball, 150 mm | 159,200 | 12 solid layers | 1,654 MB | 1,929 MB |
| Cube, 100 mm | 12 | Hilbert curve on top and bottom | 219 MB | 346 MB |
| Cube, 200 mm | 12 | Hilbert curve on top and bottom | 575 MB | 815 MB |
| Nine cubes, 50 mm | 108 | Hilbert curve on top and bottom | 335 MB | 606 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces | 1,217 MB | 1,777 MB |
| Ball, 150 mm | 159,200 | ironing all solid surfaces | 2,164 MB | 3,566 MB |
| Nine balls, 60 mm | 56,160 | ironing all solid surfaces | 2,788 MB | 4,538 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.1 mm layers | 1,881 MB | 2,568 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.2 mm apart | 887 MB | 1,409 MB |
| Cube, 100 mm | 12 | fuzzy skin | 354 MB | 540 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.4 mm apart | 588 MB | 828 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.2 mm apart | 1,034 MB | 1,405 MB |
| Cube, 200 mm | 12 | fuzzy skin | 1,167 MB | 1,592 MB |
| Four cubes, 60 mm | 48 | fuzzy skin, 0.1 mm layers | 892 MB | 1,259 MB |
| Ball, 100 mm | 159,200 | fuzzy skin, points 0.3 mm apart | 936 MB | 1,542 MB |
| Scan, 60 mm | 159,200 | fuzzy skin | 564 MB | 1,018 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls | 348 MB | 629 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, outside only | 234 MB | 440 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, pieces of 0.5 mm | 631 MB | 1,007 MB |
| Cube, 200 mm | 12 | scarf seams along whole walls | 1,409 MB | 1,948 MB |
| 16 cubes, 40 mm | 192 | scarf seams | 256 MB | 571 MB |
| Ball, 100 mm | 6,240 | scarf seams along whole walls | 600 MB | 800 MB |
| Scan, 40 mm | 358,800 | | 612 MB | 872 MB |
| Scan, 60 mm | 159,200 | | 613 MB | 935 MB |
| Scan, 60 mm | 638,400 | | 1,093 MB | 1,541 MB |
| Scan, 60 mm | 159,200 | 6 walls | 851 MB | 1,447 MB |
| Scan, 60 mm | 159,200 | gyroid | 751 MB | 1,127 MB |
| Scan, 100 mm | 269,360 | | 1,539 MB | 2,043 MB |
| Scan, 100 mm | 638,400 | | 1,847 MB | 2,547 MB |
| Scan, 100 mm | 638,400 | 0.1 mm layers | 3,186 MB | 4,381 MB |
| Ball, 100 mm | 6,240 | `gcode_resolution` 0 | 520 MB | 689 MB |
| Ball, 100 mm | 998,000 | `gcode_resolution` 0 | 1,355 MB | 2,313 MB |
| Ball, 150 mm | 159,200 | `gcode_resolution` 0 | 1,473 MB | 3,170 MB |
| Scan, 60 mm | 159,200 | `gcode_resolution` 0 | 909 MB | 1,434 MB |
| Scan, 100 mm | 638,400 | `gcode_resolution` 0 | 3,023 MB | 4,011 MB |
| Ball, 100 mm | 159,200 | organic supports | 845 MB | 1,306 MB |
| Ball, 150 mm | 39,600 | organic supports | 1,264 MB | 2,161 MB |
| Nine balls, 60 mm | 56,160 | organic supports | 1,358 MB | 3,000 MB |
| Table, 40 mm wide, 30 mm high | 24 | organic supports | 211 MB | 367 MB |
| Table, 40 mm wide, 120 mm high | 24 | organic supports | 255 MB | 385 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports | 617 MB | 928 MB |
| Table, 80 mm wide, 120 mm high | 24 | organic supports | 640 MB | 939 MB |
| Table, 120 mm wide, 60 mm high | 24 | organic supports | 1,180 MB | 1,851 MB |
| Table, 180 mm wide, 200 mm high | 24 | organic supports | 2,629 MB | 3,956 MB |
| Six tables, 60 mm wide, 60 mm high | 144 | organic supports | 1,662 MB | 2,747 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.1 mm layers | 1,168 MB | 1,679 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.3 mm layers | 416 MB | 677 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches of at most 20° | 1,203 MB | 1,343 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches with double walls | 1,116 MB | 1,343 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, dense branches (0.5 mm apart, top rate 60%) | 1,085 MB | 1,343 MB |
| Table, 80 mm wide, 60 mm high | 24 | snug supports | 98 MB | 196 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports | 202 MB | 330 MB |
| Table, 180 mm wide, 200 mm high | 24 | grid supports, 0.5 mm apart | 273 MB | 519 MB |
| Ball, 100 mm | 39,600 | snug supports | 568 MB | 940 MB |
| Ball, 150 mm | 159,200 | snug supports | 1,116 MB | 1,920 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern | 280 MB | 498 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 0.1 mm layers | 295 MB | 511 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 1 mm apart | 773 MB | 1,083 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports, honeycomb pattern | 2,701 MB | 3,568 MB |

A table is a square top, 2.5 mm thick, on a leg of 6 × 6 mm: a small part that needs large supports.

**Thin walls, small parts, whole layers and cavities.** The open boxes are as high as they're wide, with a floor as thick as the walls.

| Model | Settings | Takes | Estimate |
|---|---|---|---|
| Open box, 200 mm, 3 mm walls |  | 434 MB | 689 MB |
| Open box, 200 mm, 3 mm walls | 100% | 1,690 MB | 3,111 MB |
| Open box, 100 mm, 3 mm walls | 100% | 552 MB | 909 MB |
| Open box, 200 mm, 3 mm walls | honeycomb | 678 MB | 1,203 MB |
| Open box, 200 mm, 3 mm walls | gyroid | 780 MB | 1,257 MB |
| 64 cubes, 20 mm | 100% | 868 MB | 1,320 MB |
| Ball, 100 mm, 6,240 triangles | 100% | 660 MB | 754 MB |
| Cube, 100 mm | 500 solid layers at the top | 373 MB | 559 MB |
| 64 cubes, 20 mm | areas under 500 mm² solid | 826 MB | 1,320 MB |
| 100 cubes, 8 mm | areas under 70 mm² solid | 358 MB | 538 MB |
| Open box, 100 mm, 1.2 mm walls | ironing all solid surfaces | 1,626 MB | 2,583 MB |
| Cube, 200 mm | ironing all solid surfaces, 100% | 4,927 MB | 6,292 MB |
| Ball, 100 mm, 6,240 triangles | ironing all solid surfaces, 100% | 1,140 MB | 1,504 MB |
| Cube, 100 mm | ironing all solid surfaces, every layer solid | 1,029 MB | 1,713 MB |
| Cube, 100 mm | ironing all solid surfaces, 500 solid layers at the top | 1,056 MB | 1,713 MB |
| 100 cubes, 8 mm | ironing all solid surfaces, areas under 70 mm² solid | 852 MB | 1,277 MB |
| Hollow ball, 100 mm, 3 mm wall |  | 698 MB | 910 MB |
| Hollow ball, 100 mm, 3 mm wall | gyroid | 733 MB | 993 MB |
| Hollow ball, 100 mm, 3 mm wall | ironing all solid surfaces | 1,846 MB | 2,309 MB |
| Hollow ball, 100 mm, 1.2 mm wall | ironing all solid surfaces | 1,581 MB | 2,709 MB |
| Two cubes in one mesh, 60 mm | gyroid | 732 MB | 998 MB |
| The same, one of them inside out | gyroid | 733 MB | 998 MB |

Every pattern in thin walls, and the straight ones in solid and round parts: what it takes, and the estimate in brackets. The solid cube with rectilinear infill is in the first table.

| Pattern | Open box, 100 mm, 3 mm walls, 100% | Open box, 200 mm, 3 mm walls, 40% | Cube, 200 mm, 15% | Cube, 200 mm, 100% | Ball, 100 mm, 40% |
|---|---|---|---|---|---|
| Rectilinear | 525 MB (909 MB) | 861 MB (1,401 MB) |  |  |  |
| Aligned rectilinear | 530 MB (909 MB) | 868 MB (1,401 MB) |  |  |  |
| Zigzag | 537 MB (909 MB) | 859 MB (1,401 MB) |  |  |  |
| Line | 456 MB (909 MB) | 778 MB (1,401 MB) | 334 MB (438 MB) | 942 MB (1,676 MB) | 437 MB (614 MB) |
| Triangles | 846 MB (1,488 MB) | 1,401 MB (1,771 MB) | 385 MB (470 MB) | 3,263 MB (3,669 MB) | 540 MB (629 MB) |
| Stars | 675 MB (1,109 MB) | 1,576 MB (1,730 MB) | 388 MB (501 MB) | 1,825 MB (2,096 MB) | 473 MB (641 MB) |
| Cubic | 773 MB (1,488 MB) |  | 369 MB (470 MB) | 2,525 MB (3,669 MB) | 503 MB (629 MB) |
| Adaptive cubic | 572 MB (923 MB) | 698 MB (1,411 MB) | 379 MB (472 MB) | 2,294 MB (3,221 MB) | 466 MB (629 MB) |
| Support cubic | 272 MB (458 MB) | 350 MB (663 MB) | 254 MB (296 MB) | 417 MB (732 MB) | 438 MB (552 MB) |
| Lightning | 275 MB (327 MB) | 356 MB (449 MB) | 429 MB (558 MB) | 1,631 MB (2,478 MB) | 496 MB (584 MB) |
| Concentric | 204 MB (220 MB) | 209 MB (263 MB) |  |  |  |
| Honeycomb | 1,567 MB (3,355 MB) | 2,333 MB (3,548 MB) |  |  |  |
| 3D honeycomb | 2,189 MB (3,945 MB) | 1,927 MB (3,395 MB) |  |  |  |
| Gyroid | 1,399 MB (2,644 MB) | 2,042 MB (3,500 MB) |  |  |  |
| Hilbert curve | 1,656 MB (2,966 MB) | 1,907 MB (3,293 MB) |  |  |  |
| Octagram spiral | 873 MB (1,568 MB) | 1,205 MB (2,414 MB) |  |  |  |
| Archimedean chords | 596 MB (2,186 MB) | 1,141 MB (3,493 MB) |  |  |  |

**Large parts with crossing lines, copies, and other nozzles.** The CORE One's profiles have layers of 0.12 mm and 3 walls for the 0.25 mm nozzle, and layers of 0.4 mm for the 0.8 mm one.

| Model | Nozzle | Settings | Takes | Estimate |
|---|---|---|---|---|
| Open box, 150 mm, 3 mm walls | 0.4 mm | triangles, 100% | 2,103 MB | 4,002 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | adaptive cubic, 100% | 2,114 MB | 3,171 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | cubic, 100% | 4,142 MB | 7,008 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | stars, 100% | 3,376 MB | 3,931 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | triangles, 100% | 5,459 MB | 7,008 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | triangles, 70% | 2,981 MB | 3,739 MB |
| Four open boxes, 100 mm, 3 mm walls | 0.4 mm | triangles, 100% | 2,283 MB | 3,989 MB |
| 64 cubes, 20 mm | 0.4 mm | triangles, 100% | 969 MB | 1,454 MB |
| Ball, 60 mm | 0.25 mm |  | 679 MB | 874 MB |
| Open box, 100 mm, 0.75 mm walls | 0.25 mm | ironing all solid surfaces | 2,645 MB | 4,358 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm |  | 405 MB | 548 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | 100% | 1,220 MB | 2,111 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | 3D honeycomb, 40% | 1,982 MB | 3,201 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | Hilbert curve, 40% | 2,030 MB | 2,684 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | gyroid | 721 MB | 1,173 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | honeycomb, 40% | 2,172 MB | 2,964 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | octagram spiral, 40% | 1,034 MB | 1,711 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | triangles, 100% | 4,108 MB | 4,651 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | triangles, 70% | 1,895 MB | 2,526 MB |
| Cube, 100 mm | 0.25 mm | 100% | 925 MB | 1,187 MB |
| Cube, 100 mm | 0.25 mm | gyroid | 4,608 MB | 8,064 MB |
| Cube, 100 mm | 0.25 mm | triangles, 100% | 2,062 MB | 2,259 MB |
| Cube, 60 mm | 0.25 mm | honeycomb, 40% | 3,303 MB | 4,011 MB |
| Four cubes, 100 mm | 0.25 mm | triangles, 100% | 4,347 MB | 5,713 MB |
| Two cubes, 100 mm | 0.25 mm | triangles, 100% | 2,873 MB | 3,410 MB |
| Ball, 150 mm | 0.8 mm |  | 573 MB | 1,094 MB |
| Open box, 150 mm, 2.4 mm walls | 0.8 mm | ironing all solid surfaces | 1,749 MB | 2,783 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | 100% | 586 MB | 909 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | Hilbert curve, 40% | 854 MB | 955 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | gyroid | 363 MB | 540 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | honeycomb, 40% | 832 MB | 1,017 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | octagram spiral, 40% | 588 MB | 757 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | triangles, 100% | 1,084 MB | 1,488 MB |
| Cube, 200 mm | 0.8 mm | 100% | 445 MB | 559 MB |
| Cube, 200 mm | 0.8 mm | gyroid | 1,956 MB | 3,107 MB |

**To measure a slice again,** build the tests (`swift build --build-tests`) and run "What a slice takes" with the slice's description in `PRUSA_MEMORY`, or a part of it for each slice that has it. It prints what the slice takes and the estimate, and is skipped otherwise. Measure one slice at a time, each in a process of its own, with nothing else running: the footprint is the whole process's. The largest, the solid cube of 200 mm with ironing, takes about 5 GB and 3 minutes.

```bash
PRUSA_MEMORY="1 × box(walls: 1.2), 100.0 mm ironing=1 ironing_type=solid" swift test --skip-build --filter PrusaMemoryTests.takes
```

**How far runs are apart:** the same slice mostly takes up to about a tenth more or less from one run to the next, and sometimes a good deal more. The widest seen: 83 to 121 MB for the 50 mm cube, 113 to 161 MB for the 100 mm cube, 1,327 to 1,662 MB for the six tables with organic supports, 8,876 to 11,036 MB for the 200 mm gyroid cube, 1,039 to 1,180 MB for the 120 mm table with organic supports, and 749 to 845 MB for the 100 mm ball with organic supports. In the first table, every slice whose estimate was less than a quarter above its highest run when it was fitted was measured at least three more times. In the others, every slice was measured at least three times.

Twelve more slices that an earlier fit wasn't made from, with other textures, nozzles of 0.25 and 0.8 mm and mixed settings, took between a half and nine tenths of its estimate. Thirteen that this fit wasn't made from, measured once each with nozzles from 0.25 to 0.8 mm, took between two fifths and nine tenths of it.

**What the estimate doesn't count, or gets wrong:**

- **Too high: walls that leave no room for infill, at a high density.** The estimate counts lines along the whole outline, and there are none: an open box of 100 mm with 1.2 mm walls takes 249 MB at 100% (one run), and its estimate is 928 MB.
- **Too high: Archimedean chords in thin walls,** by 3.1 and 3.7 times in the two boxes above.
- **Too high: thin walls beside small areas made solid.** With `solid_infill_below_area` set, layers of thin walls count as solid too. The bundled profiles set it to 0.
- **Too high: a mesh whose cavities are many.** Only the eight largest are taken away.
- **Too high or too low: ironing where only a part of a layer has room for sparse infill.** The estimate takes a layer for whole or not by its area and its outline together.
- **Settings that add few moves.** One slice of a 100 mm cube and of a 100 mm ball (159,200 triangles) for each, which take 113 MB and 651 MB without it. The estimate for the two is 252 MB and 1,041 MB without it:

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

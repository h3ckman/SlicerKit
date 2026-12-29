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
| Arranging is a library of the app's (`slic3r-biz-arrange`), which PrusaCore's package doesn't have | Sets the objects in rows, 6 mm apart. Supports, a raft or a brim get more room (`room_for`), and so does the print head when objects are printed one at a time. If the plate has no such room, they're 6 mm apart after all, and the slice warns if paths cross. Organic supports can lean out further than the room for them, which nobody can know before the slice |
| Working out which profiles fit each printer takes 4 to 5 seconds on one thread | Uses every processor SlicerKit offers, and keeps the bundled list for as long as the app runs |
| G-code pictures come from the desktop app's window | Draws them itself, without a GPU (`picture.cpp`) |
| Two profiles of the Ender-3 Pro lose a value in 3.0's reader: ABS's `top_fan_speed = 0`, and `external_fill_pattern = rectilinear` | Nothing; the app has the same |

## Memory
PrusaSlicer 3.0 keeps the whole G-code in memory, with a record of every move beside it. So the number of moves counts more than the number of triangles: round walls, many of them, in thin layers.

**What the estimate is for:** warning people about a plate that may not fit, and letting them slice it anyway. It isn't a promise, in either direction: it can be about twice too high, and a rare plate takes more. While a slice runs, SlicerKit watches the memory and cancels with `insufficientMemory` before it runs out; that's the second line, and no guarantee either ([`../on-device.md`](../on-device.md)). So `job_estimate` counts most of what makes far more moves, and has room for the difference between runs. What it leaves out or gets wrong is listed below the tables.

It cuts the part at up to 200 heights with the function that PrusaSlicer's own slice uses (`slice_mesh_ex`, called there from `PrintObjectSlice.cpp`), in the part's own slicing mode. So holes and cavities are empty or solid as in the slice. From each cut it takes the area and the outline, takes off what the walls need, and finds out which places are solid. It counts what's listed below.

**What the estimate itself takes.** SlicerKit's watch doesn't run during an estimate, so the estimate has to stay small. It cuts only as many layers at once as have a million corners. The most it adds to the process, in three runs each on a Mac with four threads (2026-12-28), and the time:

| Mesh | Triangles | Memory | Time |
|---|---|---|---|
| Block, 200 × 200 × 100 mm, with 1,600 round holes from top to bottom | 232,320 | 211 MB (2,747 MB with all layers at once) | 15 s |
| Smooth ball, 100 mm | 998,000 | 153 MB | 0.6 s |

Two of the shim's tests hold both under 300 MB (`estimate-of-many-holes`, `estimate-of-a-million-triangles`). The block's three runs took 180 to 211 MB, so 300 leaves room for the difference between runs, and is still about a ninth of what all layers at once take.

The estimate counts:

- **Straight infill lines, by the outline that they end at.** A line is about two moves, however long it is. So thin walls and many small parts take as much as a large part with the same outline: at 100% infill, an open box of 200 mm with 3 mm walls takes 1,690 MB, and a solid cube of 200 mm 1,008 MB. Triangles, stars and cubic have lines in three directions that cross each other, and take more: 3,263 MB for the solid cube with triangles. For triangles and cubic it grows faster than the number of lines, up to a limit: the same box takes 5,459 MB with triangles at 100%. Copies of a part add only their own lines, so four boxes of 100 mm take 2,283 MB.
- **Solid layers,** as straight lines at 100%: near the top and the bottom, every so many layers, and small areas that `solid_infill_below_area` makes solid. Under a slope every layer has a solid ring, so on round parts they count much more than on a box: 12 solid layers take a 150 mm ball of 528 triangles from 466 MB to 734 MB.
- **The width of the lines.** Lines lie side by side at their width less about a fifth of the layer height (`Flow.cpp`), so narrower lines are more lines. At 0.3 mm instead of the profile's 0.45 mm, a 200 mm cube with honeycomb takes 7,767 MB instead of 3,698. Infill, solid layers, tops and supports each have a width of their own.
- **Infill in curves and cells.** It costs the most. At 15%, a 200 mm cube takes 357 MB with grid infill, 3,698 MB with honeycomb and 11,978 MB with gyroid. The cells of honeycomb, 3D honeycomb and the Hilbert curve grow with the square of the density. Gyroid grows more slowly, by the power 4/3, since its waves have as many points as a tolerance asks for (`FillGyroid.cpp`: 0.2 mm, or half the distance between lines). From 5% to 60%, that's 144 times as much for honeycomb's cells and about 27 times for gyroid's waves, without the lines beside them. All of them count only where the walls leave room for a line. Archimedean chords take more in many small parts than in one large part. Concentric infill follows the outline, so it's cheap in a box and expensive in a round part.
- **Holes and cavities, as the slicing mode has them** (`slicing_mode`, `TriangleMeshSlicer.cpp`). Normally the space inside a closed cavity is empty, and a shell beside the others that's turned the wrong way by mistake is solid. With `close_holes` every outline is filled, so an open box and a hollow cube of 100 mm slice like the solid cube: with gyroid the hollow one takes 1,759 MB instead of 312.
- **What a filament, the printer or a tool sets for itself.** The core goes through a print's values, then the tool's, the printer's and the filament's (`FullConfigFDM.cpp`, `as_boxes`), and the last one wins. The estimate reads them in the same way. In the bundled profiles it matters for the XL: with a 0.6 mm nozzle its print profile says 15% infill, and its tool profile 20%.
- **Small holes.** PrusaSlicer smooths outlines to within `gcode_resolution` (`PerimeterGenerator.cpp` for the walls, `SmoothPath.cpp` for the paths), so a large round outline has about one corner per millimeter and a hole of 2 mm more than three. Every hole has walls of its own around it, and cuts the infill lines and the solid layers. A panel of 200 mm, 4 mm thick, takes 742 MB with 400 holes of 2 mm and 3,408 MB with 1,600; at 20 mm thick, the one with 1,600 takes 12,803 MB. Pins of the same size take much less, since their walls get shorter toward the middle.
- **Copies of a part,** for less than the part itself: PrusaSlicer keeps its walls once and the G-code of each copy. The estimate counts a copy's walls for 60%.
- **Fuzzy skin,** outside or on all walls: a point at each step along the outside wall. It takes a 200 mm cube from 357 MB to 1,229 MB, and at half the point distance twice as much comes on top.
- **Scarf seams along whole walls,** which cut them into pieces of 1 mm: 1,498 MB for the same cube.
- **Ironing,** with lines that are only 0.1 mm apart (`Fill.cpp`). Of all solid surfaces, it takes a 100 mm ball from 756 MB to 1,306 MB, because of the solid rings under its slopes. PrusaSlicer irons a layer whole, walls too, when the layer has no sparse infill: where walls leave no room for it, where a small area is made solid, or with infill over 95%. An open box of 100 mm with 1.2 mm walls takes 1,626 MB that way, and a solid cube of 200 mm 4,927 MB. Ironing only the top surfaces costs little on most parts, but on a broad, gentle slope every layer has a ring of top surface: a dome of 150 mm, 30 mm high, takes 605 MB instead of 466.
- **Hilbert curves on tops and bottoms.**
- **Organic supports.** Their branches go down through every layer, so they take memory by the area that they hold up, divided by the layer height. Less than 12 mm above the bed they count for less.
- **Grid and snug supports,** by the space that they fill. Lines take little. The honeycomb pattern has cells there as in infill: 2,867 MB under a top of 180 mm, 200 mm up, instead of 283 MB.
- **A rough surface,** as on a 3D scan. PrusaSlicer smooths the outlines of a smooth part, however fine its triangles are, but it keeps the corners of a rough one. The angle between neighboring triangles tells the two apart. With `gcode_resolution` at 0 it smooths nothing, so round and rough parts have more corners. A cube has no more than before.

`job_estimate` is fitted to the slices in the tables below, and `PrusaMemoryTests` holds it to every one of them: at least the highest of the runs measured here, and at most 2.25 times that where it's over 300 MB. The exceptions are marked with a star: two with Archimedean chords in thin walls and two signs with small letters, where the test allows up to 4 times.

**How they were measured** (2026-12-28): on a Mac with six threads, for a CORE One with its default profiles (0.2 mm layers, 2 walls, 15% grid infill), in the Swift tests, at least three runs for each slice, one process per run. "Takes" is the highest of them: the process's footprint at its highest while it slices, the list of printers that it holds included. A megabyte (MB) is 1,048,576 bytes throughout, and a gigabyte in the text 1,000 of those. The balls have wide, flat bumps. The scans are the same balls with noise of up to 0.2 mm on every point. A phone still has to confirm the numbers.

The first table's slices were measured through the C interface at first, without SlicerKit around the engine. That reads lower, since the Swift process also holds the list of printers. Measured again in the Swift tests, 67 of that table's 106 slices took more than in any run before: 63 MB or 12% more in the middle of those 67, and at most 75% more (the 60 mm cube with 5% gyroid, 248 MB instead of 142). The table has the highest of all runs, whichever way they were made, and no slice in these tables is measured through the C interface alone. The table of settings that add few moves, further down, is.

| Model | Triangles | Settings | Takes | Estimate |
|---|---|---|---|---|
| Ball, 20 mm | 6,240 | | 182 MB | 245 MB |
| Ball, 50 mm | 6,240 | | 257 MB | 387 MB |
| Ball, 50 mm | 159,200 | | 439 MB | 529 MB |
| Ball, 50 mm | 998,000 | | 817 MB | 1,265 MB |
| Ball, 100 mm | 528 | | 323 MB | 412 MB |
| Ball, 100 mm | 6,240 | | 466 MB | 666 MB |
| Ball, 100 mm | 6,240 | 6 walls | 703 MB | 895 MB |
| Ball, 100 mm | 159,200 | | 756 MB | 1,036 MB |
| Ball, 100 mm | 159,200 | 10 walls | 1,434 MB | 1,950 MB |
| Ball, 100 mm | 159,200 | 0.1 mm layers | 1,185 MB | 1,618 MB |
| Ball, 100 mm | 159,200 | 0.07 mm layers | 1,649 MB | 2,158 MB |
| Ball, 150 mm | 159,200 | | 1,223 MB | 1,869 MB |
| Nine balls, 60 mm | 56,160 | | 1,221 MB | 1,669 MB |
| Cube, 50 mm | 12 | | 148 MB | 227 MB |
| Cube, 100 mm | 12 | | 214 MB | 276 MB |
| Cube, 200 mm | 12 | | 357 MB | 462 MB |
| Cube, 100 mm | 12 | line | 169 MB | 276 MB |
| Cube, 100 mm | 12 | cubic | 210 MB | 284 MB |
| Cube, 100 mm | 12 | triangles | 193 MB | 284 MB |
| Cube, 100 mm | 12 | concentric | 179 MB | 228 MB |
| Ball, 100 mm | 159,200 | concentric | 1,029 MB | 1,455 MB |
| Ball, 100 mm | 159,200 | concentric, 60% | 2,307 MB | 2,782 MB |
| Cube, 60 mm | 12 | honeycomb, 5% | 150 MB | 240 MB |
| Cube, 60 mm | 12 | honeycomb, 60% | 1,751 MB | 2,210 MB |
| Cube, 100 mm | 12 | honeycomb | 629 MB | 874 MB |
| Cube, 150 mm | 12 | honeycomb | 1,845 MB | 2,352 MB |
| Cube, 200 mm | 12 | honeycomb | 3,698 MB | 5,165 MB |
| Cube, 60 mm | 12 | gyroid, 5% | 248 MB | 309 MB |
| Cube, 60 mm | 12 | gyroid, 60% | 1,739 MB | 2,707 MB |
| Cube, 60 mm | 12 | gyroid, 0.1 mm layers | 748 MB | 971 MB |
| Cube, 100 mm | 12 | gyroid | 1,709 MB | 2,093 MB |
| Cube, 150 mm | 12 | gyroid | 4,799 MB | 6,585 MB |
| Cube, 200 mm | 12 | gyroid | 11,978 MB | 15,314 MB |
| Nine balls, 60 mm | 56,160 | gyroid | 2,236 MB | 3,464 MB |
| Cube, 100 mm | 12 | 3D honeycomb | 933 MB | 1,163 MB |
| Cube, 100 mm | 12 | Hilbert curve | 553 MB | 761 MB |
| Cube, 100 mm | 12 | Archimedean chords | 651 MB | 753 MB |
| 40 cubes, 20 mm | 480 | Archimedean chords | 562 MB | 624 MB |
| 100 cubes, 10 mm | 1,200 | Archimedean chords, 30% | 461 MB | 639 MB |
| Cube, 100 mm | 12 | octagram spiral | 283 MB | 381 MB |
| Cube, 200 mm | 12 | 3D honeycomb | 6,525 MB | 7,714 MB |
| Cube, 200 mm | 12 | Hilbert curve | 3,282 MB | 4,237 MB |
| Cube, 200 mm | 12 | Archimedean chords | 2,980 MB | 3,986 MB |
| Cube, 200 mm | 12 | octagram spiral | 636 MB | 883 MB |
| Cube, 200 mm | 12 | rectilinear, 100% | 1,008 MB | 1,732 MB |
| Cube, 200 mm | 12 | every second layer solid | 625 MB | 1,097 MB |
| Ball, 100 mm | 159,200 | 12 solid layers | 938 MB | 1,373 MB |
| Ball, 150 mm | 159,200 | 12 solid layers | 1,654 MB | 2,643 MB |
| Cube, 100 mm | 12 | Hilbert curve on top and bottom | 306 MB | 379 MB |
| Cube, 200 mm | 12 | Hilbert curve on top and bottom | 641 MB | 875 MB |
| Nine cubes, 50 mm | 108 | Hilbert curve on top and bottom | 404 MB | 612 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces | 1,306 MB | 1,646 MB |
| Ball, 150 mm | 159,200 | ironing all solid surfaces | 2,380 MB | 3,255 MB |
| Nine balls, 60 mm | 56,160 | ironing all solid surfaces | 3,013 MB | 3,775 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.1 mm layers | 2,077 MB | 2,205 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.2 mm apart | 994 MB | 1,341 MB |
| Cube, 100 mm | 12 | fuzzy skin | 456 MB | 578 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.4 mm apart | 630 MB | 879 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.2 mm apart | 1,166 MB | 1,483 MB |
| Cube, 200 mm | 12 | fuzzy skin | 1,229 MB | 1,669 MB |
| Four cubes, 60 mm | 48 | fuzzy skin, 0.1 mm layers | 1,052 MB | 1,275 MB |
| Ball, 100 mm | 159,200 | fuzzy skin, points 0.3 mm apart | 1,023 MB | 1,561 MB |
| Scan, 60 mm | 159,200 | fuzzy skin | 713 MB | 1,005 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls | 433 MB | 671 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, outside only | 303 MB | 474 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, pieces of 0.5 mm | 711 MB | 1,066 MB |
| Cube, 200 mm | 12 | scarf seams along whole walls | 1,498 MB | 2,042 MB |
| 16 cubes, 40 mm | 192 | scarf seams | 309 MB | 544 MB |
| Ball, 100 mm | 6,240 | scarf seams along whole walls | 706 MB | 923 MB |
| Scan, 40 mm | 358,800 | | 704 MB | 934 MB |
| Nine scans, 40 mm | 356,400 | | 1,330 MB | 1,643 MB |
| Scan, 60 mm | 159,200 | | 706 MB | 918 MB |
| Scan, 60 mm | 638,400 | | 1,211 MB | 1,608 MB |
| Scan, 60 mm | 159,200 | 6 walls | 989 MB | 1,361 MB |
| Scan, 60 mm | 159,200 | gyroid | 838 MB | 1,117 MB |
| Scan, 100 mm | 269,360 | | 1,642 MB | 1,923 MB |
| Scan, 100 mm | 638,400 | | 1,930 MB | 2,461 MB |
| Scan, 100 mm | 638,400 | 0.1 mm layers | 3,412 MB | 4,098 MB |
| Ball, 100 mm | 6,240 | `gcode_resolution` 0 | 642 MB | 808 MB |
| Ball, 100 mm | 998,000 | `gcode_resolution` 0 | 1,520 MB | 2,249 MB |
| Ball, 150 mm | 159,200 | `gcode_resolution` 0 | 1,692 MB | 2,918 MB |
| Scan, 60 mm | 159,200 | `gcode_resolution` 0 | 1,063 MB | 1,354 MB |
| Scan, 100 mm | 638,400 | `gcode_resolution` 0 | 3,390 MB | 3,756 MB |
| Ball, 100 mm | 159,200 | organic supports | 907 MB | 1,211 MB |
| Ball, 150 mm | 39,600 | organic supports | 1,384 MB | 2,242 MB |
| Nine balls, 60 mm | 56,160 | organic supports | 1,443 MB | 2,015 MB |
| Table, 40 mm wide, 30 mm high | 24 | organic supports | 260 MB | 420 MB |
| Table, 40 mm wide, 120 mm high | 24 | organic supports | 311 MB | 431 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports | 703 MB | 1,046 MB |
| Table, 80 mm wide, 120 mm high | 24 | organic supports | 725 MB | 1,054 MB |
| Table, 120 mm wide, 60 mm high | 24 | organic supports | 1,281 MB | 2,080 MB |
| Table, 180 mm wide, 200 mm high | 24 | organic supports | 2,684 MB | 4,413 MB |
| Six tables, 60 mm wide, 60 mm high | 144 | organic supports | 1,778 MB | 3,057 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.1 mm layers | 1,270 MB | 1,883 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.3 mm layers | 480 MB | 769 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches of at most 20° | 1,330 MB | 1,512 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches with double walls | 1,232 MB | 1,512 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, dense branches (0.5 mm apart, top rate 60%) | 1,228 MB | 1,512 MB |
| Table, 80 mm wide, 60 mm high | 24 | snug supports | 161 MB | 228 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports | 283 MB | 359 MB |
| Table, 180 mm wide, 200 mm high | 24 | grid supports, 0.5 mm apart | 372 MB | 569 MB |
| Ball, 100 mm | 39,600 | snug supports | 656 MB | 931 MB |
| Ball, 150 mm | 159,200 | snug supports | 1,303 MB | 1,870 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern | 341 MB | 557 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 0.1 mm layers | 379 MB | 565 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 1 mm apart | 831 MB | 1,217 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports, honeycomb pattern | 2,867 MB | 3,867 MB |

A table is a square top, 2.5 mm thick, on a leg of 6 × 6 mm: a small part that needs large supports.

**Thin walls, small parts, whole layers and cavities.** The open boxes are as high as they're wide, with a floor as thick as the walls.

| Model | Settings | Takes | Estimate |
|---|---|---|---|
| Open box, 200 mm, 3 mm walls |  | 434 MB | 715 MB |
| Open box, 200 mm, 3 mm walls | 100% | 1,690 MB | 3,190 MB |
| Open box, 100 mm, 3 mm walls | 100% | 552 MB | 944 MB |
| Open box, 200 mm, 3 mm walls | honeycomb | 678 MB | 1,210 MB |
| Open box, 200 mm, 3 mm walls | gyroid | 780 MB | 1,198 MB |
| Open box, 100 mm, 1.2 mm walls, no room for infill | 100% | 190 MB | 227 MB |
| Open box, 150 mm, 2 mm walls, no room for infill | 100% | 228 MB | 244 MB |
| 64 cubes, 20 mm | 100% | 868 MB | 1,237 MB |
| Ball, 100 mm, 6,240 triangles | 100% | 660 MB | 802 MB |
| Cube, 100 mm | 500 solid layers at the top | 373 MB | 592 MB |
| 64 cubes, 20 mm | areas under 500 mm² solid | 838 MB | 1,237 MB |
| 100 cubes, 8 mm | areas under 70 mm² solid | 358 MB | 488 MB |
| Open box, 100 mm, 1.2 mm walls | ironing all solid surfaces | 1,626 MB | 2,609 MB |
| Cube, 200 mm | ironing all solid surfaces, 100% | 4,927 MB | 6,557 MB |
| Ball, 100 mm, 6,240 triangles | ironing all solid surfaces, 100% | 1,203 MB | 1,586 MB |
| Cube, 100 mm | ironing all solid surfaces, every layer solid | 1,053 MB | 1,798 MB |
| Cube, 100 mm | ironing all solid surfaces, 500 solid layers at the top | 1,059 MB | 1,798 MB |
| 100 cubes, 8 mm | ironing all solid surfaces, areas under 70 mm² solid | 852 MB | 1,260 MB |
| Hollow ball, 100 mm, 3 mm wall |  | 698 MB | 1,095 MB |
| Hollow ball, 100 mm, 3 mm wall | gyroid | 733 MB | 1,180 MB |
| Hollow ball, 100 mm, 3 mm wall | ironing all solid surfaces | 1,846 MB | 2,331 MB |
| Hollow ball, 100 mm, 1.2 mm wall | ironing all solid surfaces | 1,596 MB | 2,531 MB |
| Hollow cube, 100 mm, 3 mm walls | gyroid | 312 MB | 498 MB |
| Two cubes in one mesh, 60 mm | gyroid | 732 MB | 1,023 MB |
| The same, one of them inside out | gyroid | 733 MB | 1,023 MB |

**Closed holes, gentle slopes, and other line widths.** A dome is the ball with 6,240 triangles, pressed flat. "Narrow lines" are 0.3 mm wide in infill, solid layers and supports, where the profile has 0.45 mm for infill.

| Model | Settings | Takes | Estimate |
|---|---|---|---|
| Hollow cube, 100 mm, 3 mm walls | gyroid, holes closed | 1,759 MB | 2,093 MB |
| Open box, 100 mm, 3 mm walls | gyroid, holes closed | 1,748 MB | 2,093 MB |
| Hollow ball, 100 mm, 3 mm wall | gyroid, holes closed | 1,212 MB | 1,623 MB |
| Hollow ball, 90 mm, 2 mm wall | ironing all solid surfaces, holes closed | 961 MB | 1,135 MB |
| Ball, 100 mm, 528 triangles | 12 solid layers | 444 MB | 724 MB |
| Ball, 150 mm, 528 triangles |  | 466 MB | 591 MB |
| Ball, 150 mm, 528 triangles | 12 solid layers | 734 MB | 1,297 MB |
| Ball, 100 mm, 6,240 triangles | 12 solid layers | 575 MB | 1,002 MB |
| Ball, 120 mm, 6,240 triangles | every third layer solid | 594 MB | 883 MB |
| Dome, 150 mm, 30 mm high |  | 466 MB | 599 MB |
| Dome, 150 mm, 30 mm high | 12 solid layers | 523 MB | 672 MB |
| Dome, 150 mm, 30 mm high | ironing the top surfaces | 605 MB | 797 MB |
| Dome, 150 mm, 30 mm high | ironing all solid surfaces | 1,056 MB | 1,753 MB |
| Dome, 200 mm, 60 mm high | 12 solid layers | 889 MB | 1,368 MB |
| Dome, 200 mm, 10 mm high | organic supports | 732 MB | 1,011 MB |
| Dome, 120 mm, 15 mm high | 0.25 mm nozzle | 499 MB | 711 MB |
| Dome, 120 mm, 15 mm high | 0.25 mm nozzle, ironing all solid surfaces | 1,019 MB | 1,540 MB |
| Cube, 200 mm | honeycomb, narrow lines | 7,767 MB | 12,229 MB |
| Cube, 200 mm | honeycomb, lines 0.7 mm wide | 1,786 MB | 2,223 MB |
| Cube, 100 mm | gyroid, narrow lines | 3,575 MB | 4,815 MB |
| Cube, 100 mm | gyroid, lines 0.7 mm wide | 934 MB | 1,214 MB |
| Open box, 200 mm, 3 mm walls | 100%, narrow lines | 3,085 MB | 4,911 MB |
| Cube, 100 mm | 500 solid layers at the top, narrow lines | 490 MB | 812 MB |
| Cube, 100 mm | Hilbert curve on top and bottom, narrow lines | 362 MB | 551 MB |
| Table, 100 mm wide, 60 mm high | snug supports, honeycomb pattern, narrow lines | 396 MB | 593 MB |

**Panels with small holes, pins and letters.** Each has as many along one side as along the other, but the slots are 40 by 4. Holes, slots and pins are 2 mm wide. Pins and letters stand on the lower half of the panel; the letters have six arms and are as wide as there's room for.

| Model | Nozzle | Settings | Takes | Estimate |
|---|---|---|---|---|
| Panel, 200 mm, 4 mm thick, 400 holes | 0.4 mm |  | 742 MB | 1,141 MB |
| Panel, 200 mm, 4 mm thick, 400 holes | 0.4 mm | `gcode_resolution` 0 | 903 MB | 1,863 MB |
| Panel, 200 mm, 5 mm thick, 400 holes | 0.4 mm | ironing all solid surfaces | 976 MB | 1,514 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm |  | 3,408 MB | 3,898 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm | 100% | 3,366 MB | 4,106 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm | 4 walls | 3,851 MB | 5,282 MB |
| Panel, 200 mm, 20 mm thick, 1,600 holes | 0.4 mm |  | 12,803 MB | 17,338 MB |
| Panel, 100 mm, 4 mm thick, 400 holes | 0.25 mm |  | 1,426 MB | 2,088 MB |
| Panel, 100 mm, 10 mm thick, 400 holes | 0.4 mm | gyroid | 1,498 MB | 2,482 MB |
| Panel, 50 mm, 100 mm thick, 100 holes | 0.4 mm |  | 3,044 MB | 5,527 MB |
| 64 panels, 20 mm, 4 mm thick, 16 holes | 0.4 mm |  | 1,100 MB | 1,713 MB |
| Panel, 200 mm, 4 mm thick, 160 slots of 2 × 46 mm | 0.4 mm |  | 451 MB | 562 MB |
| Panel, 200 mm, 8 mm thick, 1,600 pins | 0.4 mm |  | 1,369 MB | 1,892 MB |
| Panel, 100 mm, 20 mm thick, 400 pins | 0.4 mm | 0.1 mm layers | 1,544 MB | 1,808 MB |
| Panel, 200 mm, 4 mm thick, 400 letters | 0.4 mm |  | 752 MB | 1,434 MB |
| Panel, 200 mm, 4 mm thick, 1,600 letters | 0.4 mm |  | 2,693 MB | 3,130 MB |
| Panel, 100 mm, 3 mm thick, 400 letters | 0.25 mm |  | 674 MB | 1,643 MB * |
| Nine panels, 60 mm, 6 mm thick, 100 letters | 0.4 mm |  | 857 MB | 2,188 MB * |

Every pattern in thin walls, and the straight ones in solid and round parts: what it takes, and the estimate in brackets. The solid cube with rectilinear infill is in the first table.

| Pattern | Open box, 100 mm, 3 mm walls, 100% | Open box, 200 mm, 3 mm walls, 40% | Cube, 200 mm, 15% | Cube, 200 mm, 100% | Ball, 100 mm, 40% |
|---|---|---|---|---|---|
| Rectilinear | 525 MB (944 MB) | 861 MB (1,443 MB) |  |  |  |
| Aligned rectilinear | 530 MB (944 MB) | 885 MB (1,443 MB) |  |  |  |
| Zigzag | 537 MB (944 MB) | 881 MB (1,443 MB) |  |  |  |
| Line | 538 MB (944 MB) | 850 MB (1,443 MB) | 334 MB (462 MB) | 976 MB (1,732 MB) | 485 MB (706 MB) |
| Triangles | 851 MB (1,531 MB) | 1,414 MB (1,819 MB) | 385 MB (496 MB) | 3,263 MB (3,779 MB) | 540 MB (721 MB) |
| Stars | 675 MB (1,150 MB) | 1,576 MB (1,780 MB) | 388 MB (527 MB) | 1,833 MB (2,163 MB) | 498 MB (734 MB) |
| Cubic | 773 MB (1,531 MB) | 1,409 MB (1,819 MB) | 369 MB (496 MB) | 2,526 MB (3,779 MB) | 511 MB (721 MB) |
| Adaptive cubic | 572 MB (957 MB) | 711 MB (1,451 MB) | 379 MB (497 MB) | 2,299 MB (3,279 MB) | 571 MB (722 MB) |
| Support cubic | 272 MB (480 MB) | 350 MB (685 MB) | 254 MB (317 MB) | 417 MB (762 MB) | 521 MB (643 MB) |
| Lightning | 275 MB (344 MB) | 394 MB (459 MB) | 429 MB (583 MB) | 1,718 MB (2,538 MB) | 550 MB (676 MB) |
| Concentric | 204 MB (231 MB) | 209 MB (270 MB) |  |  |  |
| Honeycomb | 1,567 MB (3,226 MB) | 2,361 MB (3,415 MB) |  |  |  |
| 3D honeycomb | 2,189 MB (3,693 MB) | 1,929 MB (3,117 MB) |  |  |  |
| Gyroid | 1,399 MB (2,533 MB) | 2,042 MB (3,226 MB) |  |  |  |
| Hilbert curve | 1,772 MB (2,874 MB) | 1,907 MB (3,201 MB) |  |  |  |
| Octagram spiral | 927 MB (1,621 MB) | 1,221 MB (2,484 MB) |  |  |  |
| Archimedean chords | 596 MB (2,256 MB) * | 1,163 MB (3,592 MB) * |  |  |  |

**Large parts with crossing lines, copies, and other nozzles.** The CORE One's profiles have layers of 0.12 mm and 3 walls for the 0.25 mm nozzle, and layers of 0.4 mm for the 0.8 mm one.

| Model | Nozzle | Settings | Takes | Estimate |
|---|---|---|---|---|
| Open box, 150 mm, 3 mm walls | 0.4 mm | triangles, 100% | 2,103 MB | 4,114 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | adaptive cubic, 100% | 2,114 MB | 3,240 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | cubic, 100% | 4,142 MB | 7,194 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | stars, 100% | 3,376 MB | 4,033 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | triangles, 100% | 5,459 MB | 7,194 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | triangles, 70% | 2,981 MB | 3,840 MB |
| Four open boxes, 100 mm, 3 mm walls | 0.4 mm | triangles, 100% | 2,283 MB | 4,033 MB |
| 64 cubes, 20 mm | 0.4 mm | triangles, 100% | 969 MB | 1,375 MB |
| Ball, 60 mm | 0.25 mm |  | 686 MB | 972 MB |
| Open box, 100 mm, 0.75 mm walls | 0.25 mm | ironing all solid surfaces | 2,683 MB | 4,243 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm |  | 405 MB | 581 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | 100% | 1,220 MB | 2,243 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | 3D honeycomb, 40% | 1,982 MB | 3,294 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | Hilbert curve, 40% | 2,030 MB | 2,803 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | gyroid | 757 MB | 1,214 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | honeycomb, 40% | 2,172 MB | 3,087 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | octagram spiral, 40% | 1,034 MB | 1,822 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | triangles, 100% | 4,113 MB | 4,961 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | triangles, 70% | 1,895 MB | 2,691 MB |
| Cube, 100 mm | 0.25 mm | 100% | 925 MB | 1,271 MB |
| Cube, 100 mm | 0.25 mm | gyroid | 4,990 MB | 8,735 MB |
| Cube, 100 mm | 0.25 mm | triangles, 100% | 2,062 MB | 2,442 MB |
| Cube, 60 mm | 0.25 mm | honeycomb, 40% | 3,303 MB | 4,305 MB |
| Four cubes, 100 mm | 0.25 mm | triangles, 100% | 4,347 MB | 6,064 MB |
| Two cubes, 100 mm | 0.25 mm | triangles, 100% | 2,873 MB | 3,650 MB |
| Ball, 150 mm | 0.8 mm |  | 573 MB | 1,031 MB |
| Open box, 150 mm, 2.4 mm walls | 0.8 mm | ironing all solid surfaces | 1,749 MB | 2,883 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | 100% | 588 MB | 944 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | Hilbert curve, 40% | 854 MB | 967 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | gyroid | 363 MB | 547 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | honeycomb, 40% | 832 MB | 1,023 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | octagram spiral, 40% | 588 MB | 793 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | triangles, 100% | 1,084 MB | 1,531 MB |
| Cube, 200 mm | 0.8 mm | 100% | 445 MB | 592 MB |
| Cube, 200 mm | 0.8 mm | gyroid | 1,956 MB | 3,160 MB |

**To measure a slice again,** build the engine (`engines/prusa/scripts/build-engine.sh`) and the tests (`swift build --build-tests`), and run "What a slice takes" with the slice's whole description in `PRUSA_MEMORY`. With only a part of one it fails, and lists the slices that have it. It prints what the slice takes and the estimate, and is skipped otherwise. Measure one slice at a time, each in a process of its own, with nothing else running: the footprint is the whole process's. The largest, the panel that's 20 mm thick with 1,600 holes, takes 12,803 MB. Ironing the solid cube of 200 mm takes about 5 GB and 3 minutes.

```bash
PRUSA_MEMORY="1 × box(walls: 1.2), 100.0 mm ironing=1 ironing_type=solid" swift test --skip-build --filter PrusaMemoryTests.takes
```

**How far runs are apart.** In the Swift tests, half of the slices have runs that are within 5% of each other, and nine in ten within 19%. The widest: 100 to 190 MB for the open box of 100 mm with 1.2 mm walls at 100%, which is 90% more. Where a slice takes more than 300 MB, the widest is 291 to 394 MB, for the open box of 200 mm with 40% lightning infill, 35% more. Small slices differ the most, since what the process holds before the slice differs too, from 81 to 394 MB in the last 295 runs. So the estimate has 15% on top, and it's compared with the highest run, not with the middle one.

**A number that was wrong.** An earlier version of these notes gave 249 MB for the open box of 100 mm with 1.2 mm walls at 100%. That wasn't the slice. The process had reached 249 MB before it, while it worked out the list of printers, and the test printed the process's highest. In that run the slice came later and took less. Since then the test takes a slice's own readings when the process had been higher before. In 9 runs since, the slice took 100 to 190 MB. Of all runs, 22 were left out for this reason, two of them for this box.

**Slices that the fit wasn't made from.** Fourteen, with domes, closed holes, narrow lines and nozzles of 0.25 and 0.8 mm: none took more than its estimate. Two were far below theirs, and the fit was changed for those. Nine more, after small holes were added, with other panels, nozzles, layer heights and copies: none took more either. Seven took between 48% and 85% of it, and two signs with small letters 39% and 41%; the fit wasn't changed for those. The nine are in the tables, and seven of the fourteen. Then six more panels: four with small square holes, a thin one with round holes, and one with slots. Five of the six took more than their estimate, up to about five times as much, and only the one with slots held. The fit wasn't changed for them; they're in the list below.

**What the estimate doesn't count, or gets wrong:**

- **Far too low: many small square holes,** as in a ventilation grille. A panel of 200 mm, 4 mm thick, with 1,600 square holes of 2 mm takes up to 3,655 MB, and its estimate is 1,026 MB; with 900 holes it takes 1,257 MB, against 674, and with 400 it takes 585 MB, against 423. The worst is the panel that's only 1 mm thick, with 1,600 square holes: 2,572 MB in one run, against 502. The estimate counts a hole's own four corners, but the slice has as many moves as with round holes. The monotonic pattern on tops and bottoms adds a table that grows with the square of the number of pieces (`AntPathMatrix` in `FillRectilinear.cpp`). [SlicerKit#165](https://github.com/h3ckman/SlicerKit/issues/165) is about both kinds of panels.
- **A little too low: a thin panel with many round holes.** At 1 mm thick, with 1,600 holes, it takes 1,432 MB in one run, against 1,334.
- **Too high: Archimedean chords in thin walls,** by 3.1 and 3.8 times in the two boxes above.
- **Too high: signs with many small letters,** by up to 2.6 times above. Their walls get shorter toward the middle of a letter, and the estimate doesn't follow them.
- **Too high, by up to about twice: much infill in thin walls,** and solid layers in large parts. So an estimate over an app's limit doesn't say for certain that the plate won't fit.
- **Too high: supports inside holes that the slicing mode closes.** They're counted, though nothing is there to hold up.
- **Settings that add few moves.** One slice of a 100 mm cube and of a 100 mm ball (159,200 triangles) for each, measured only through the C interface, where the two took 113 MB and 651 MB without it. In the Swift tests they take up to 214 MB and 756 MB, so these numbers show what a setting adds, not what a slice takes. The estimate for the two is 276 MB and 1,036 MB without it:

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
  | Interface shells | 116 MB | 597 MB |
  | Tops and bottoms: concentric | 112 MB | 708 MB |
  | Tops and bottoms: Archimedean chords | 133 MB | 638 MB |
  | Tops and bottoms: octagram spiral | 118 MB | 656 MB |
  | No infill anchors | 151 MB | 631 MB |
  | Infill every 2 layers | 91 MB | 642 MB |
  | No arcs | 116 MB | 642 MB |
  | Wiping at each retraction | 117 MB | 710 MB |
  | Avoiding walls on travel moves | 114 MB | 643 MB |
  | The pressure equalizer | 123 MB | 655 MB |
  | Comments in the G-code | 116 MB | 732 MB |
  | Spiral vase | 65 MB | 436 MB |

- **What grid and snug supports have beside their pattern.** Under a 100 mm top, 60 mm up, they take 86 to 98 MB with a sheath, contact loops, a concentric interface or 10 interface layers, against 96 MB without. These were measured only through the C interface, which reads lower than the Swift tests, so they too show what a setting adds, not what a slice takes.
- **Two or more organic branch settings at once.** Under a 100 mm top, 60 mm up, one alone takes up to 1,330 MB, with branches of at most 20°, and the estimate has room for that. Two at once weren't measured.
- **Supports for a mesh with parts of a surface turned the wrong way.** Those parts count as facing the other way, so what they need is missing or counted for nothing. It's rare: a mesh that's wholly inside out or mirrored is counted right, and so is a shell turned by itself.
- **A line width that PrusaSlicer refuses,** at or below the layer height. It gets a high estimate, and the slice then ends with PrusaSlicer's error.
- **Cancelling.** An estimate can't be cancelled. The longest seen is the 15 seconds above.
- **A part more than 2 m long, wide or high** gets the largest number there is, and a note that says so. PrusaSlicer's coordinates end there, and no printer in its profiles is that large.
- **Scarf seams that aren't along whole walls,** when a layer has many holes or islands: one seam for each layer is counted. Their seams are 20 mm long, so it takes a lot of them.

[`../on-device.md`](../on-device.md) has some of these slices as kinds of plate.

**The list of printers.** Working it out adds 60 MB on 6 threads and 98 MB on 14 to an app, once, measured through the C interface. In the Swift tests, which hold every printer with its settings too, the process held 81 to 394 MB before the slice in the last 295 runs, 132 MB in the middle, and had reached 201 to 411 MB on the way there.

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

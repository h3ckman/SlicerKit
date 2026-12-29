# Building PrusaSlicer's libslic3r for Apple platforms

SlicerKitPrusa's engine is **PrusaSlicer 3.0**, 3.0.0-beta1 first (tag `version_3.0.0-beta1`, commit `e45e1e9d08`), built the same way as Orca's: the fork [PrusaCore](https://github.com/h3ckman/PrusaCore) builds the slicing engine without the desktop app and publishes it, and this repo adds the shim, the profiles and the package (SK-21, SK-24).

**The engine slices** on the iPhone simulator and the Mac, and its G-code matches PrusaSlicer's own app ([`engines/prusa/Tests/Golden/README.md`](../../engines/prusa/Tests/Golden/README.md)). It's released as a beta, since SlicerKit 0.8.0 (2026-12-29). Nobody has sliced with it on an iPhone or an iPad yet, or printed from it; that's next: [the plan](https://github.com/h3ckman/forge/blob/main/docs/plans/prusacore.md), [#132](https://github.com/h3ckman/SlicerKit/issues/132). Lessons about libslic3r on iOS that both engines share (toolchain, Boost ABI defines, sandbox paths) are in [`orca-build-notes.md`](orca-build-notes.md).

## How the engine is built
`engines/prusa/scripts/build-engine.sh` does it all, in about 20 seconds once the core is there. `--slice macos` builds one slice; only the full run makes the XCFramework that `Package.swift` uses.
1. **The core**, per slice (iPhone, simulator, Mac): downloaded from the PrusaCore release that `engine.lock.json` names (`fork.core`) and checked against its SHA-256.
2. **The framework**, per slice: `shim/CMakeLists.txt` calls `find_package(PrusaCore)` and links the shim to it. The result exports one symbol, `_sk_prusa_engine`, and carries the profiles in `PrusaResources/` and every license text in `Licenses/`.
3. **The XCFramework**, zipped, with SwiftPM's checksum. `scripts/package-xcframework.sh` stops when a file in it names a folder of the Mac that built it, or when the zip has side files with macOS attributes (`._name`): SwiftPM leaves those in the framework, and its signature is broken then.

**Sizes (3.0.0-beta1, 2026-12-27):** 24 MB for a slice's framework, of it 3.6 MB of profiles; 29.2 MB for the zip (2026-12-29). In an app, measured as Forge's app measures itself: 8.3 MB more to download, 20.0 MB in the worst case (code that Apple encrypts doesn't compress), 23.2 MB installed.

**Building against the package:** iOS needs `CMAKE_FIND_ROOT_PATH=<package>` as well as `CMAKE_PREFIX_PATH`. Of its 589 headers, 159 include files that aren't shipped, so check that a new one compiles before counting on it.

**Tests:** `scripts/test-shim.sh` runs the shim's own tests on the Mac, one process for each case; `--sanitize address` and `--sanitize thread` run them under Clang's sanitizers. Neither sees inside the core, which is built without them, and two kinds of false alarm from its edges are turned off there. A third is turned off in `shim/tests/shim_tests.cpp`: oneTBB's list of thread limits, which looks unguarded because the sanitizer doesn't see oneTBB's lock. It shows up when the core and the shim are built with the same Xcode, since the two then share the C++ library's functions. `swift test --filter SlicerKitPrusaTests` runs the engine through SlicerKit.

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
| Arranging is a library of the app's (`slic3r-biz-arrange`), which PrusaCore's package doesn't have | Sets the objects in rows, 6 mm apart. Supports, a raft or a brim get more room (`room_for`), and so does the print head when objects are printed one at a time. The plate has that room when all of it stays on the bed, the skirt included, and clear of objects with a position (`has_room`). Otherwise they're 6 mm apart after all, and the slice warns if paths cross. Three things aren't counted in full: organic supports, which lean out further than anyone can know before the slice; the tips of rafts or snug supports around objects that aren't convex, such as stars, since PrusaSlicer widens their real outline and the room is for their convex hull; and the skirt's extra lines when `min_skirt_length` is high and objects lean, since PrusaSlicer lays the skirt around the first layers and the room is for the whole object from above. The first two can still meet a neighbor, and on an almost full bed they, and the skirt around them, can pass its edge. So can those extra lines. PrusaSlicer then warns about it (`toolpath_outside`). It doesn't tell organic supports where the bed ends (`fff_tree_support_generate` in `TreeSupport.cpp` gives them one of 600 × 600 mm around each object) |
| Before it writes the G-code, it builds the desktop app's preview of all toolpaths, with a second list of every move | Turns it off (`preview_before_gcode`, a setting that PrusaCore adds). On four plates that saved 9% to 37% of the memory. The G-code is the same |
| An infill line that's hooked onto the outline clockwise keeps room for all the points of the outline, since the count goes around the wrong way (`take_limited` in `FillBase.cpp`) | Nothing: it can only be mended in PrusaCore. The estimate counts the room |
| Working out which profiles fit each printer takes 4 to 5 seconds on one thread | Uses every processor SlicerKit offers, and keeps the bundled list for as long as the app runs |
| G-code pictures come from the desktop app's window | Draws them itself, without a GPU (`picture.cpp`) |
| Two profiles of the Ender-3 Pro lose a value in 3.0's reader: ABS's `top_fan_speed = 0`, and `external_fill_pattern = rectilinear` | Nothing; the app has the same |

## Memory
PrusaSlicer 3.0 keeps the whole G-code in memory, with a record of every move beside it. So the number of moves counts more than the number of triangles: round walls, many of them, in thin layers.

**What the estimate is for:** warning people about a plate that may not fit, and letting them slice it anyway. It isn't a promise, in either direction: it can be about twice too high, and a rare plate takes more. While a slice runs, SlicerKit watches the memory and cancels with `insufficientMemory` when it's about to run out; that's the second line, and no guarantee either ([`../on-device.md`](../on-device.md)). So `job_estimate` counts most of what makes far more moves, and has room for the difference between runs. What it leaves out or gets wrong is listed below the tables.

It cuts the part at up to 200 heights with the function that PrusaSlicer's own slice uses (`slice_mesh_ex`, called there from `PrintObjectSlice.cpp`), in the part's own slicing mode. So holes and cavities are empty or solid as in the slice. From each cut it takes the area and the outline, takes off what the walls need, and finds out which places are solid. It counts what's listed below.

**What the estimate itself takes.** SlicerKit's watch doesn't run during an estimate, so the estimate has to stay small. It cuts only as many layers at once as have a million corners. The most it adds to the process, in three runs each on a Mac with four threads (2026-12-29), and the time:

| Mesh | Triangles | Memory | Time |
|---|---|---|---|
| Block, 200 × 200 × 100 mm, with 1,600 round holes from top to bottom | 232,320 | 203 MB (2,747 MB with all layers at once, on 2026-12-28) | 19 s |
| Smooth ball, 100 mm | 998,000 | 158 MB | 1 s |

Two of the shim's tests hold both under 300 MB (`estimate-of-many-holes`, `estimate-of-a-million-triangles`). The block's three runs took 199 to 203 MB, so 300 leaves room for the difference between runs, and is still about a ninth of what all layers at once take.

The estimate counts:

- **Straight infill lines, by the outline that they end at.** A line is about two moves, however long it is. So thin walls and many small parts take as much as a large part with the same outline: at 100% infill, an open box of 200 mm with 3 mm walls takes 1,169 MB, and a solid cube of 200 mm 736 MB.
- **Infill lines that are hooked onto the outline.** Where a line ends too far from the next one, PrusaSlicer adds a short hook along the outline. If the hook goes clockwise, the line keeps room in memory for every point on that outline where a line ends, 8 bytes each, until the slice ends. The estimate counts 16, which is part of the fit, together with the share of the lines that are hooked (`hooked_part`). So what this takes grows with the square of the lines along one connected outline, until the room is larger than a page of memory (16 KB): the rest of the room is never used, so it doesn't count. Triangles, cubic, stars and the Hilbert curve have the most of these lines, and grid and rectilinear infill hardly any. A solid cube of 200 mm takes 2,931 MB with triangles and 736 MB with plain lines, and the open box 4,827 MB with triangles. Twelve fins that a back joins into one outline take 1,193 MB with 40% triangles, and the same fins apart 500 MB, with as many moves (measured through the C interface). Copies of a part share their infill, so they add only the G-code of their lines: four boxes of 100 mm take 1,748 MB, and one 721 MB.
- **Solid layers,** as straight lines at 100%: near the top and the bottom, every so many layers, and small areas that `solid_infill_below_area` makes solid. Under a slope every layer has a solid ring, so on round parts they count much more than on a box: 12 solid layers take a 150 mm ball of 528 triangles from 350 MB to 578 MB.
- **The width of the lines.** Lines lie side by side at their width less about a fifth of the layer height (`Flow.cpp`), so narrower lines are more lines. At 0.3 mm instead of the profile's 0.45 mm, a 200 mm cube with honeycomb takes 5,482 MB instead of 2,549. Infill, solid layers, tops and supports each have a width of their own.
- **Infill in curves and cells.** It costs the most. At 15%, a 200 mm cube takes 260 MB with grid infill, 2,549 MB with honeycomb and 8,805 MB with gyroid. The cells of honeycomb, 3D honeycomb and the Hilbert curve grow with the square of the density. Gyroid grows more slowly, by the power 4/3, since its waves have as many points as a tolerance asks for (`FillGyroid.cpp`: 0.2 mm, or half the distance between lines). From 5% to 60%, that's 144 times as much for honeycomb's cells and about 27 times for gyroid's waves, without the lines beside them. All of them count only where the walls leave room for a line. Archimedean chords take more in many small parts than in one large part. Concentric infill follows the outline, so it's cheap in a box and expensive in a round part.
- **Holes and cavities, as the slicing mode has them** (`slicing_mode`, `TriangleMeshSlicer.cpp`). Normally the space inside a closed cavity is empty, and a shell beside the others that's turned the wrong way by mistake is solid. With `close_holes` every outline is filled, so an open box and a hollow cube of 100 mm slice like the solid cube: with gyroid the hollow one takes 1,219 MB instead of 248.
- **What a filament, the printer or a tool sets for itself.** The core goes through a print's values, then the tool's, the printer's and the filament's (`FullConfigFDM.cpp`, `as_boxes`), and the last one wins. The estimate reads them in the same way. In the bundled profiles it matters for the XL: with a 0.6 mm nozzle its print profile says 15% infill, and its tool profile 20%.
- **Small holes.** PrusaSlicer smooths outlines to within `gcode_resolution` (`PerimeterGenerator.cpp` for the walls, `SmoothPath.cpp` for the paths), so a large round outline has about one corner per millimeter and a hole of 2 mm more than three. Every hole has walls of its own around it, and cuts the infill lines and the solid layers. A wall goes around a hole's sharp corner in an arc, so a square hole has about as many moves as a round one: 13 for the outer wall and 20 for the inner one, for its own four corners. A panel of 200 mm, 4 mm thick, takes 691 MB with 400 round holes of 2 mm and 2,984 MB with 1,600; at 20 mm thick, the one with 1,600 takes 9,683 MB. Pins of the same size take much less, since their walls get shorter toward the middle.
- **As many walls as fit.** People set 99 walls to make a part solid. The walls fill a place at most: the estimate divides its area by the length of its outline and by the width of a line. That's an average: in a compact part they get shorter toward the middle, and twice as many go around there. Each keeps the corners of a round part with few sides, so those are counted down to the middle, but never more than a smooth outline has on the walls' whole length. Around a hole they end where they meet the next hole's walls, at about half the way. Without that limit, the panel of 100 mm with 100 square holes and 99 walls got 146 GB, and it takes 2.7. The arcs at a hole's corners are worked out once for each wall, so an estimate with 10,000 walls takes no longer than one with 99.
- **Tables for places that holes cut into pieces.** The monotonic patterns, which the profiles have on tops and bottoms, print every line in the same direction. To find a good order, PrusaSlicer has a table with the way from each piece of a place to each other one (`AntPathMatrix` in `FillRectilinear.cpp`): 48 bytes times the square of the number of pieces. A piece is as many lines side by side as have nothing between them, so each hole adds up to three.
  - *Where:* tops, bottoms, bridges, the first solid layer over the infill, and everything that's ironed, whatever its pattern. Other solid layers inside a part have a pattern without a table (`Fill.cpp`, `ipEnsuring`).
  - *How many at once:* one for each thread, since each works on one layer. The estimate counts the largest ones, for as many threads as the slice may use (`maximumThreadCount`, or else all that the device has). So on a phone it's the phone's own number, not this Mac's. It counts one table more than that, since the memory of one that's gone seems to count for a while longer: with one thread, the panel below takes up to 1,824 MB, and with a single table of 986 MB its estimate would be about 1,720 MB. The panel has only two layers with a large table, so its estimate is the same with one thread, two and six.
  - *When:* while PrusaSlicer fills the layers, before it writes the G-code. So the estimate has the higher of the two: all the moves, or half of them and the tables.
  - *How much:* a panel of 200 mm, 1 mm thick, with 1,600 square holes takes 2,549 MB, and 806 MB with plain lines on its top and bottom.
- **Copies of a part,** for less than the part itself: PrusaSlicer keeps its walls once and the G-code of each copy. The estimate counts a copy's walls for 60%.
- **Fuzzy skin,** outside or on all walls: a point at each step along the outside wall. It takes a 200 mm cube from 260 MB to 825 MB, and at half the point distance twice as much comes on top.
- **Scarf seams along whole walls,** which cut them into pieces of 1 mm: 1,414 MB for the same cube.
- **Ironing,** with lines that are only 0.1 mm apart (`Fill.cpp`). Of all solid surfaces, it takes a 100 mm ball from 637 MB to 1,054 MB, because of the solid rings under its slopes. PrusaSlicer irons a layer whole, walls too, when the layer has no sparse infill: where walls leave no room for it, where a small area is made solid, or with infill over 95%. An open box of 100 mm with 1.2 mm walls takes 1,236 MB that way, and a solid cube of 200 mm 4,082 MB. Ironing only the top surfaces costs little on most parts, but on a broad, gentle slope every layer has a ring of top surface: a dome of 150 mm, 30 mm high, takes 507 MB instead of 365.
- **Hilbert curves on tops and bottoms.**
- **Organic supports.** Their branches go down through every layer, so they take memory by the area that they hold up, divided by the layer height. Less than 12 mm above the bed they count for less.
- **Grid and snug supports,** by the space that they fill. They have layers of their own, as high as the printer's highest (0.3 mm on the CORE One), whatever the print's are. Lines take little. The honeycomb pattern has cells there as in infill: 2,173 MB under a top of 180 mm, 200 mm up, instead of 211 MB.
- **A rough surface,** as on a 3D scan. PrusaSlicer smooths the outlines of a smooth part, however fine its triangles are, but it keeps the corners of a rough one. The angle between neighboring triangles tells the two apart. With `gcode_resolution` at 0 it smooths nothing, so round and rough parts have more corners. A cube has no more than before.

`job_estimate` is fitted to the slices in the tables below, and `PrusaMemoryTests` holds it to every one of them: at least the highest of the runs measured here, and at most 2.25 times that where it's over 300 MB. The exceptions are marked with a star: a cylinder with 20 or 99 walls, three panels with square holes and more walls than fit, two panels with 900 holes, a sign with small letters, a heat sink with 40 thin fins, and two of the patterns in thin walls, honeycomb at 100% and adaptive cubic. There the test allows up to 4 times.

**How they were measured** (2026-12-29): on a Mac with six threads unless a row says otherwise, for a CORE One with its default profiles (0.2 mm layers, 2 walls, 15% grid infill), with PrusaCore `core-v3.0.0-beta1-r2` and without the desktop app's preview, in the Swift tests, one slice at a time and one process per run. 84 of the 368 slices ran three times, 61 twice and 223 once. "Takes" is the highest of the runs: the process's footprint at its highest while it slices, the list of printers that it holds included. A megabyte (MB) is 1,048,576 bytes throughout, and a gigabyte in the text 1,000 of those. The balls have wide, flat bumps. The scans are the same balls with noise of up to 0.2 mm on every point. A phone still has to confirm the numbers.

| Model | Triangles | Settings | Takes | Estimate |
|---|---|---|---|---|
| Ball, 20 mm | 6,240 | | 170 MB | 238 MB |
| Ball, 50 mm | 6,240 | | 221 MB | 349 MB |
| Ball, 50 mm | 159,200 | | 368 MB | 489 MB |
| Ball, 50 mm | 998,000 | | 822 MB | 1,225 MB |
| Ball, 100 mm | 528 | | 280 MB | 365 MB |
| Ball, 100 mm | 6,240 | | 385 MB | 566 MB |
| Ball, 100 mm | 6,240 | 6 walls | 444 MB | 701 MB |
| Ball, 100 mm | 2,400 | 99 walls | 2,048 MB | 2,754 MB |
| Ball, 100 mm | 6,240 | 20 walls | 887 MB | 1,319 MB |
| Ball, 100 mm | 6,240 | 99 walls | 1,919 MB | 3,616 MB |
| Ball, 60 mm | 6,240 | 99 walls | 810 MB | 1,184 MB |
| Ball, 100 mm | 14,160 | 99 walls | 2,011 MB | 4,485 MB |
| Ball, 100 mm | 159,200 | | 637 MB | 886 MB |
| Ball, 100 mm | 159,200 | 10 walls | 949 MB | 1,451 MB |
| Ball, 100 mm | 159,200 | 99 walls | 2,508 MB | 4,672 MB |
| Cube, 100 mm | 12 | 99 walls | 278 MB | 365 MB |
| Cylinder, 100 mm, 100 sides | 400 | | 274 MB | 566 MB |
| Cylinder, 100 mm, 100 sides | 400 | 20 walls | 560 MB | 1,586 MB * |
| Cylinder, 100 mm, 100 sides | 400 | 99 walls | 1,470 MB | 3,968 MB * |
| Ball, 100 mm | 159,200 | 0.1 mm layers | 1,013 MB | 1,339 MB |
| Ball, 100 mm | 159,200 | 0.07 mm layers | 1,214 MB | 1,761 MB |
| Ball, 150 mm | 159,200 | | 1,023 MB | 1,537 MB |
| Nine balls, 60 mm | 56,160 | | 847 MB | 1,347 MB |
| Cube, 50 mm | 12 | | 162 MB | 221 MB |
| Cube, 100 mm | 12 | | 144 MB | 255 MB |
| Cube, 200 mm | 12 | | 260 MB | 382 MB |
| Cube, 100 mm | 12 | line | 165 MB | 255 MB |
| Cube, 100 mm | 12 | cubic | 182 MB | 267 MB |
| Cube, 100 mm | 12 | triangles | 204 MB | 267 MB |
| Cube, 100 mm | 12 | concentric | 171 MB | 222 MB |
| Ball, 100 mm | 159,200 | concentric | 827 MB | 1,136 MB |
| Ball, 100 mm | 159,200 | concentric, 60% | 1,240 MB | 1,931 MB |
| Cube, 60 mm | 12 | honeycomb, 5% | 160 MB | 230 MB |
| Cube, 60 mm | 12 | honeycomb, 60% | 1,307 MB | 1,588 MB |
| Cube, 100 mm | 12 | honeycomb | 488 MB | 671 MB |
| Cube, 150 mm | 12 | honeycomb | 1,343 MB | 1,696 MB |
| Cube, 200 mm | 12 | honeycomb | 2,549 MB | 3,647 MB |
| Cube, 60 mm | 12 | gyroid, 5% | 192 MB | 278 MB |
| Cube, 60 mm | 12 | gyroid, 60% | 1,244 MB | 1,933 MB |
| Cube, 60 mm | 12 | gyroid, 0.1 mm layers | 510 MB | 734 MB |
| Cube, 100 mm | 12 | gyroid | 1,223 MB | 1,508 MB |
| Cube, 150 mm | 12 | gyroid | 3,051 MB | 4,607 MB |
| Cube, 200 mm | 12 | gyroid | 8,805 MB | 10,629 MB |
| Nine balls, 60 mm | 56,160 | gyroid | 1,603 MB | 2,584 MB |
| Cube, 100 mm | 12 | 3D honeycomb | 677 MB | 853 MB |
| Cube, 100 mm | 12 | Hilbert curve | 418 MB | 617 MB |
| Cube, 100 mm | 12 | Archimedean chords | 428 MB | 591 MB |
| 40 cubes, 20 mm | 480 | Archimedean chords | 445 MB | 523 MB |
| 100 cubes, 10 mm | 1,200 | Archimedean chords, 30% | 313 MB | 435 MB |
| Cube, 100 mm | 12 | octagram spiral | 229 MB | 309 MB |
| Cube, 200 mm | 12 | 3D honeycomb | 4,340 MB | 5,272 MB |
| Cube, 200 mm | 12 | Hilbert curve | 2,303 MB | 3,207 MB |
| Cube, 200 mm | 12 | Archimedean chords | 1,561 MB | 2,794 MB |
| Cube, 200 mm | 12 | octagram spiral | 478 MB | 617 MB |
| Cube, 200 mm | 12 | rectilinear, 100% | 736 MB | 1,243 MB |
| Cube, 200 mm | 12 | every second layer solid | 437 MB | 813 MB |
| Ball, 100 mm | 159,200 | 12 solid layers | 768 MB | 1,153 MB |
| Ball, 150 mm | 159,200 | 12 solid layers | 1,335 MB | 2,153 MB |
| Cube, 100 mm | 12 | Hilbert curve on top and bottom | 304 MB | 391 MB |
| Cube, 200 mm | 12 | Hilbert curve on top and bottom | 463 MB | 926 MB |
| Nine cubes, 50 mm | 108 | Hilbert curve on top and bottom | 329 MB | 633 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces | 1,054 MB | 1,391 MB |
| Ball, 150 mm | 159,200 | ironing all solid surfaces | 1,816 MB | 2,686 MB |
| Nine balls, 60 mm | 56,160 | ironing all solid surfaces | 2,393 MB | 3,094 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.1 mm layers | 1,714 MB | 2,028 MB |
| Ball, 100 mm | 159,200 | ironing all solid surfaces, 0.2 mm apart | 769 MB | 1,139 MB |
| Cube, 100 mm | 12 | fuzzy skin | 298 MB | 488 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.4 mm apart | 492 MB | 721 MB |
| Cube, 100 mm | 12 | fuzzy skin, points 0.2 mm apart | 831 MB | 1,187 MB |
| Cube, 200 mm | 12 | fuzzy skin | 825 MB | 1,314 MB |
| Four cubes, 60 mm | 48 | fuzzy skin, 0.1 mm layers | 831 MB | 1,017 MB |
| Ball, 100 mm | 159,200 | fuzzy skin, points 0.3 mm apart | 908 MB | 1,291 MB |
| Scan, 60 mm | 159,200 | fuzzy skin | 635 MB | 898 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls | 421 MB | 579 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, outside only | 268 MB | 417 MB |
| Cube, 100 mm | 12 | scarf seams along whole walls, pieces of 0.5 mm | 780 MB | 904 MB |
| Cube, 200 mm | 12 | scarf seams along whole walls | 1,414 MB | 1,680 MB |
| 16 cubes, 40 mm | 192 | scarf seams | 281 MB | 457 MB |
| Ball, 100 mm | 6,240 | scarf seams along whole walls | 571 MB | 777 MB |
| Scan, 40 mm | 358,800 | | 618 MB | 1,027 MB |
| Nine scans, 40 mm | 356,400 | | 934 MB | 1,362 MB |
| Scan, 60 mm | 159,200 | | 563 MB | 831 MB |
| Scan, 60 mm | 638,400 | | 1,069 MB | 1,728 MB |
| Scan, 60 mm | 159,200 | 6 walls | 722 MB | 1,098 MB |
| Scan, 60 mm | 159,200 | 99 walls | 1,175 MB | 2,469 MB |
| Scan, 60 mm | 159,200 | gyroid | 692 MB | 968 MB |
| Scan, 100 mm | 269,360 | | 1,236 MB | 1,648 MB |
| Scan, 100 mm | 638,400 | | 1,503 MB | 2,269 MB |
| Scan, 100 mm | 638,400 | 0.1 mm layers | 2,831 MB | 3,736 MB |
| Ball, 100 mm | 6,240 | `gcode_resolution` 0 | 447 MB | 705 MB |
| Ball, 100 mm | 998,000 | `gcode_resolution` 0 | 1,284 MB | 2,056 MB |
| Ball, 150 mm | 159,200 | `gcode_resolution` 0 | 1,214 MB | 2,493 MB |
| Scan, 60 mm | 159,200 | `gcode_resolution` 0 | 870 MB | 1,269 MB |
| Scan, 100 mm | 638,400 | `gcode_resolution` 0 | 2,898 MB | 3,643 MB |
| Ball, 100 mm | 159,200 | organic supports | 745 MB | 1,017 MB |
| Ball, 150 mm | 39,600 | organic supports | 951 MB | 1,786 MB |
| Nine balls, 60 mm | 56,160 | organic supports | 950 MB | 1,606 MB |
| Table, 40 mm wide, 30 mm high | 24 | organic supports | 231 MB | 367 MB |
| Table, 40 mm wide, 120 mm high | 24 | organic supports | 262 MB | 375 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports | 525 MB | 835 MB |
| Table, 80 mm wide, 120 mm high | 24 | organic supports | 540 MB | 841 MB |
| Table, 120 mm wide, 60 mm high | 24 | organic supports | 980 MB | 1,610 MB |
| Table, 180 mm wide, 200 mm high | 24 | organic supports | 1,907 MB | 3,357 MB |
| Six tables, 60 mm wide, 60 mm high | 144 | organic supports | 1,468 MB | 2,341 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.1 mm layers | 994 MB | 1,462 MB |
| Table, 80 mm wide, 60 mm high | 24 | organic supports, 0.3 mm layers | 381 MB | 628 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches of at most 20° | 990 MB | 1,184 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, branches with double walls | 831 MB | 1,184 MB |
| Table, 100 mm wide, 60 mm high | 24 | organic supports, dense branches (0.5 mm apart, top rate 60%) | 925 MB | 1,184 MB |
| Table, 80 mm wide, 60 mm high | 24 | snug supports | 154 MB | 223 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports | 211 MB | 320 MB |
| Table, 180 mm wide, 200 mm high | 24 | grid supports, 0.5 mm apart | 265 MB | 478 MB |
| Ball, 100 mm | 39,600 | snug supports | 504 MB | 781 MB |
| Ball, 150 mm | 159,200 | snug supports | 1,016 MB | 1,538 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern | 280 MB | 482 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 0.1 mm layers | 312 MB | 487 MB |
| Table, 100 mm wide, 60 mm high | 24 | snug supports, honeycomb pattern, 1 mm apart | 680 MB | 1,001 MB |
| Table, 180 mm wide, 200 mm high | 24 | snug supports, honeycomb pattern | 2,173 MB | 3,085 MB |

A table is a square top, 2.5 mm thick, on a leg of 6 × 6 mm: a small part that needs large supports.

**Thin walls, small parts, whole layers and cavities.** The open boxes are as high as they're wide, with a floor as thick as the walls.

| Model | Settings | Takes | Estimate |
|---|---|---|---|
| Open box, 200 mm, 3 mm walls |  | 315 MB | 618 MB |
| Open box, 200 mm, 3 mm walls | 100% | 1,169 MB | 2,295 MB |
| Open box, 100 mm, 3 mm walls | 100% | 421 MB | 739 MB |
| Open box, 200 mm, 3 mm walls | honeycomb | 572 MB | 1,092 MB |
| Open box, 200 mm, 3 mm walls | gyroid | 548 MB | 983 MB |
| Open box, 100 mm, 1.2 mm walls, no room for infill | 100% | 186 MB | 253 MB |
| Open box, 150 mm, 2 mm walls, no room for infill | 100% | 204 MB | 280 MB |
| 64 cubes, 20 mm | 100% | 680 MB | 913 MB |
| Ball, 100 mm, 6,240 triangles | 100% | 562 MB | 650 MB |
| Cube, 100 mm | 500 solid layers at the top | 300 MB | 469 MB |
| 64 cubes, 20 mm | areas under 500 mm² solid | 668 MB | 913 MB |
| 100 cubes, 8 mm | areas under 70 mm² solid | 277 MB | 402 MB |
| Open box, 100 mm, 1.2 mm walls | ironing all solid surfaces | 1,236 MB | 2,238 MB |
| Cube, 200 mm | ironing all solid surfaces, 100% | 4,082 MB | 5,265 MB |
| Ball, 100 mm, 6,240 triangles | ironing all solid surfaces, 100% | 900 MB | 1,303 MB |
| Cube, 100 mm | ironing all solid surfaces, every layer solid | 783 MB | 1,474 MB |
| Cube, 100 mm | ironing all solid surfaces, 500 solid layers at the top | 843 MB | 1,474 MB |
| 100 cubes, 8 mm | ironing all solid surfaces, areas under 70 mm² solid | 677 MB | 1,046 MB |
| Hollow ball, 100 mm, 3 mm wall |  | 611 MB | 931 MB |
| Hollow ball, 100 mm, 3 mm wall | gyroid | 562 MB | 991 MB |
| Hollow ball, 100 mm, 3 mm wall | ironing all solid surfaces | 1,280 MB | 1,956 MB |
| Hollow ball, 100 mm, 1.2 mm wall | ironing all solid surfaces | 1,288 MB | 2,130 MB |
| Hollow cube, 100 mm, 3 mm walls | gyroid | 248 MB | 442 MB |
| Two cubes in one mesh, 60 mm | gyroid | 487 MB | 770 MB |
| The same, one of them inside out | gyroid | 552 MB | 770 MB |

**Closed holes, gentle slopes, and other line widths.** A dome is the ball with 6,240 triangles, pressed flat. "Narrow lines" are 0.3 mm wide in infill, solid layers and supports, where the profile has 0.45 mm for infill.

| Model | Settings | Takes | Estimate |
|---|---|---|---|
| Hollow cube, 100 mm, 3 mm walls | gyroid, holes closed | 1,219 MB | 1,508 MB |
| Open box, 100 mm, 3 mm walls | gyroid, holes closed | 1,208 MB | 1,508 MB |
| Hollow ball, 100 mm, 3 mm wall | gyroid, holes closed | 880 MB | 1,228 MB |
| Hollow ball, 90 mm, 2 mm wall | ironing all solid surfaces, holes closed | 731 MB | 959 MB |
| Ball, 100 mm, 528 triangles | 12 solid layers | 356 MB | 613 MB |
| Ball, 150 mm, 528 triangles |  | 350 MB | 502 MB |
| Ball, 150 mm, 528 triangles | 12 solid layers | 578 MB | 1,063 MB |
| Ball, 100 mm, 6,240 triangles | 12 solid layers | 446 MB | 833 MB |
| Ball, 120 mm, 6,240 triangles | every third layer solid | 449 MB | 724 MB |
| Dome, 150 mm, 30 mm high |  | 365 MB | 517 MB |
| Dome, 150 mm, 30 mm high | 12 solid layers | 386 MB | 575 MB |
| Dome, 150 mm, 30 mm high | ironing the top surfaces | 507 MB | 682 MB |
| Dome, 150 mm, 30 mm high | ironing all solid surfaces | 816 MB | 1,474 MB |
| Dome, 200 mm, 60 mm high | 12 solid layers | 613 MB | 1,124 MB |
| Dome, 200 mm, 10 mm high | organic supports | 613 MB | 818 MB |
| Dome, 120 mm, 15 mm high | 0.25 mm nozzle | 400 MB | 603 MB |
| Dome, 120 mm, 15 mm high | 0.25 mm nozzle, ironing all solid surfaces | 771 MB | 1,490 MB |
| Cube, 200 mm | honeycomb, narrow lines | 5,482 MB | 8,544 MB |
| Cube, 200 mm | honeycomb, lines 0.7 mm wide | 1,256 MB | 1,608 MB |
| Cube, 100 mm | gyroid, narrow lines | 2,335 MB | 3,386 MB |
| Cube, 100 mm | gyroid, lines 0.7 mm wide | 659 MB | 902 MB |
| Open box, 200 mm, 3 mm walls | 100%, narrow lines | 2,225 MB | 3,464 MB |
| Cube, 100 mm | 500 solid layers at the top, narrow lines | 416 MB | 618 MB |
| Cube, 100 mm | Hilbert curve on top and bottom, narrow lines | 298 MB | 594 MB |
| Table, 100 mm wide, 60 mm high | snug supports, honeycomb pattern, narrow lines | 324 MB | 510 MB |

**Panels with small holes, slots, pins and letters.** Each has as many along one side as along the other, but the slots are 40 by 4. Holes, slots, pins and posts are 2 mm wide, square holes and posts on both sides, and hexagons 6.4 mm from side to side. Pins, posts and letters stand on the lower half of the panel; the letters have six arms and are as wide as there's room for. "Holes" are round unless it says otherwise. A tray is a panel of 3 mm with a wall of 2 mm around it, 30 mm high in all, and a lid is a tray upside down, with its panel on top. A heat sink has a back 10 mm thick with upright fins, 90 mm deep, and gaps as wide as the fins: 1.3 mm with 40 fins and 2.6 mm with 20, at 100 mm.

| Model | Nozzle | Settings | Takes | Estimate |
|---|---|---|---|---|
| Panel, 200 mm, 4 mm thick, 400 holes | 0.4 mm |  | 691 MB | 1,047 MB |
| Panel, 200 mm, 4 mm thick, 400 holes | 0.4 mm | `gcode_resolution` 0 | 724 MB | 1,421 MB |
| Panel, 200 mm, 5 mm thick, 400 holes | 0.4 mm | ironing all solid surfaces | 898 MB | 1,370 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm |  | 2,984 MB | 5,381 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm | 100% | 2,816 MB | 4,316 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm | 4 walls | 2,599 MB | 4,884 MB |
| Panel, 200 mm, 20 mm thick, 1,600 holes | 0.4 mm |  | 9,683 MB | 15,670 MB |
| Panel, 100 mm, 4 mm thick, 400 holes | 0.25 mm |  | 1,255 MB | 1,896 MB |
| Panel, 100 mm, 10 mm thick, 400 holes | 0.4 mm | gyroid | 1,089 MB | 2,243 MB |
| Panel, 50 mm, 100 mm thick, 100 holes | 0.4 mm |  | 2,689 MB | 4,989 MB |
| 64 panels, 20 mm, 4 mm thick, 16 holes | 0.4 mm |  | 734 MB | 1,524 MB |
| Panel, 200 mm, 4 mm thick, 160 slots of 2 × 46 mm | 0.4 mm |  | 462 MB | 653 MB |
| Panel, 200 mm, 3 mm thick, 160 slots of 2 × 46 mm with round ends | 0.4 mm |  | 499 MB | 644 MB |
| Panel, 200 mm, 1 mm thick, 1,600 holes | 0.4 mm |  | 1,495 MB | 3,090 MB |
| Panel, 200 mm, 4 mm thick, 1,600 holes | 0.4 mm | ironing all solid surfaces | 3,436 MB | 5,599 MB |
| Panel, 200 mm, 4 mm thick, 400 square holes | 0.4 mm |  | 520 MB | 866 MB |
| Panel, 200 mm, 4 mm thick, 900 square holes | 0.4 mm |  | 1,004 MB | 2,104 MB |
| Panel, 200 mm, 5 mm thick, 900 square holes | 0.4 mm | every second layer solid | 1,453 MB | 3,850 MB * |
| Panel, 200 mm, 4 mm thick, 1,600 square holes | 0.4 mm |  | 3,265 MB | 4,928 MB |
| Panel, 200 mm, 4 mm thick, 1,600 square holes | 0.4 mm | plain lines on top and bottom | 2,154 MB | 2,813 MB |
| Panel, 200 mm, 4 mm thick, 1,600 square holes | 0.4 mm | ironing tops | 3,371 MB | 5,053 MB |
| Panel, 200 mm, 1 mm thick, 1,600 square holes | 0.4 mm |  | 2,549 MB | 2,852 MB |
| Panel, 200 mm, 1 mm thick, 1,600 square holes | 0.4 mm | plain lines on top and bottom | 806 MB | 928 MB |
| Panel, 200 mm, 1 mm thick, 1,600 square holes | 0.4 mm | two threads | 1,378 MB | 2,852 MB |
| Panel, 200 mm, 1 mm thick, 1,600 square holes | 0.4 mm | one thread | 1,824 MB | 2,852 MB |
| Panel, 100 mm, 30 mm thick, 16 square holes | 0.4 mm |  | 220 MB | 409 MB |
| Panel, 100 mm, 30 mm thick, 16 square holes | 0.4 mm | 20 walls | 943 MB | 2,659 MB * |
| Panel, 100 mm, 30 mm thick, 16 square holes | 0.4 mm | 99 walls | 1,557 MB | 4,866 MB * |
| Panel, 100 mm, 30 mm thick, 100 square holes | 0.4 mm | 99 walls | 2,699 MB | 7,951 MB * |
| Panel, 100 mm, 30 mm thick, 16 holes | 0.4 mm | 20 walls | 869 MB | 1,384 MB |
| Panel, 100 mm, 30 mm thick, 16 holes | 0.4 mm | 99 walls | 1,466 MB | 2,065 MB |
| Panel, 100 mm, 30 mm thick, 100 holes | 0.4 mm | 99 walls | 2,857 MB | 4,840 MB |
| Heat sink, 100 mm, 100 mm high, 20 fins | 0.4 mm |  | 612 MB | 736 MB |
| Heat sink, 100 mm, 100 mm high, 40 fins | 0.4 mm |  | 390 MB | 1,242 MB * |
| Heat sink, 100 mm, 100 mm high, 40 fins | 0.4 mm | no infill | 394 MB | 540 MB |
| Panel, 200 mm, 4 mm thick, 625 hexagons | 0.4 mm |  | 928 MB | 1,886 MB |
| Panel, 125 mm, 3 mm thick, 625 square holes, standing on an edge | 0.4 mm |  | 301 MB | 462 MB |
| Tray, 125 mm, 625 square holes | 0.4 mm |  | 836 MB | 1,231 MB |
| Lid, 125 mm, 625 square holes | 0.4 mm | organic supports | 1,323 MB | 2,346 MB |
| Lid, 125 mm, 625 holes | 0.4 mm | snug supports | 1,179 MB | 1,347 MB |
| Panel, 150 mm, 20 mm thick, 900 posts | 0.4 mm |  | 746 MB | 997 MB |
| Two plates of 80 mm at a right angle, 6 mm thick | 0.4 mm |  | 161 MB | 232 MB |
| Panel, 200 mm, 8 mm thick, 1,600 pins | 0.4 mm |  | 994 MB | 1,589 MB |
| Panel, 100 mm, 20 mm thick, 400 pins | 0.4 mm | 0.1 mm layers | 1,119 MB | 1,477 MB |
| Panel, 200 mm, 4 mm thick, 400 letters | 0.4 mm |  | 675 MB | 1,171 MB |
| Panel, 200 mm, 4 mm thick, 1,600 letters | 0.4 mm |  | 2,076 MB | 2,569 MB |
| Panel, 100 mm, 3 mm thick, 400 letters | 0.25 mm |  | 577 MB | 1,225 MB |
| Nine panels, 60 mm, 6 mm thick, 100 letters | 0.4 mm |  | 654 MB | 1,743 MB * |

Every pattern in thin walls, and the straight ones in solid and round parts: what it takes, and the estimate in brackets. The solid cube with rectilinear infill is in the first table.

| Pattern | Open box, 100 mm, 3 mm walls, 100% | Open box, 200 mm, 3 mm walls, 40% | Cube, 200 mm, 15% | Cube, 200 mm, 100% | Ball, 100 mm, 40% |
|---|---|---|---|---|---|
| Rectilinear | 388 MB (739 MB) | 673 MB (1,111 MB) |  |  |  |
| Aligned rectilinear | 376 MB (739 MB) | 706 MB (1,111 MB) |  |  |  |
| Zigzag | 398 MB (739 MB) | 687 MB (1,111 MB) |  |  |  |
| Line | 421 MB (739 MB) | 637 MB (1,111 MB) | 302 MB (382 MB) | 689 MB (1,243 MB) | 391 MB (590 MB) |
| Triangles | 721 MB (1,334 MB) | 1,134 MB (2,156 MB) | 320 MB (482 MB) | 2,931 MB (3,320 MB) | 435 MB (618 MB) |
| Stars | 564 MB (1,096 MB) | 1,339 MB (1,738 MB) | 287 MB (442 MB) | 1,537 MB (2,489 MB) | 401 MB (607 MB) |
| Cubic | 626 MB (1,334 MB) | 1,154 MB (2,156 MB) | 308 MB (482 MB) | 2,194 MB (3,320 MB) | 438 MB (618 MB) |
| Adaptive cubic | 462 MB (858 MB) | 547 MB (1,309 MB) * | 322 MB (426 MB) | 1,895 MB (2,784 MB) | 440 MB (607 MB) |
| Support cubic | 215 MB (476 MB) | 314 MB (682 MB) | 214 MB (299 MB) | 366 MB (694 MB) | 397 MB (555 MB) |
| Lightning | 302 MB (375 MB) | 368 MB (515 MB) | 371 MB (484 MB) | 1,225 MB (1,926 MB) | 448 MB (577 MB) |
| Concentric | 177 MB (264 MB) | 206 MB (323 MB) |  |  |  |
| Honeycomb | 763 MB (2,679 MB) * | 1,848 MB (3,131 MB) |  |  |  |
| 3D honeycomb | 1,461 MB (2,685 MB) | 1,441 MB (2,410 MB) |  |  |  |
| Gyroid | 964 MB (1,933 MB) | 1,487 MB (2,514 MB) |  |  |  |
| Hilbert curve | 1,409 MB (2,642 MB) | 1,549 MB (3,267 MB) |  |  |  |
| Octagram spiral | 718 MB (1,184 MB) | 902 MB (1,823 MB) |  |  |  |
| Archimedean chords | 417 MB (904 MB) | 907 MB (1,912 MB) |  |  |  |

**Large parts with crossing lines, copies, and other nozzles.** The CORE One's profiles have layers of 0.12 mm and 3 walls for the 0.25 mm nozzle, and layers of 0.4 mm for the 0.8 mm one.

| Model | Nozzle | Settings | Takes | Estimate |
|---|---|---|---|---|
| Open box, 150 mm, 3 mm walls | 0.4 mm | triangles, 100% | 1,754 MB | 3,455 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | adaptive cubic, 100% | 1,695 MB | 3,089 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | cubic, 100% | 3,634 MB | 6,417 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | stars, 100% | 2,829 MB | 4,769 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | triangles, 100% | 4,827 MB | 6,417 MB |
| Open box, 200 mm, 3 mm walls | 0.4 mm | triangles, 70% | 2,621 MB | 4,409 MB |
| Four open boxes, 100 mm, 3 mm walls | 0.4 mm | triangles, 100% | 1,748 MB | 2,879 MB |
| 64 cubes, 20 mm | 0.4 mm | triangles, 100% | 725 MB | 915 MB |
| Ball, 60 mm | 0.25 mm |  | 715 MB | 825 MB |
| Open box, 100 mm, 0.75 mm walls | 0.25 mm | ironing all solid surfaces | 2,169 MB | 4,571 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm |  | 326 MB | 524 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | 100% | 854 MB | 1,649 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | 3D honeycomb, 40% | 1,403 MB | 2,446 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | Hilbert curve, 40% | 1,580 MB | 2,603 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | gyroid | 509 MB | 978 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | honeycomb, 40% | 1,727 MB | 2,610 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | octagram spiral, 40% | 826 MB | 1,322 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | triangles, 100% | 3,665 MB | 4,404 MB |
| Open box, 100 mm, 3 mm walls | 0.25 mm | triangles, 70% | 1,600 MB | 2,755 MB |
| Cube, 100 mm | 0.25 mm | 100% | 718 MB | 930 MB |
| Cube, 100 mm | 0.25 mm | gyroid | 4,521 MB | 6,091 MB |
| Cube, 100 mm | 0.25 mm | triangles, 100% | 1,843 MB | 2,355 MB |
| Cube, 60 mm | 0.25 mm | honeycomb, 40% | 2,324 MB | 3,037 MB |
| Four cubes, 100 mm | 0.25 mm | triangles, 100% | 3,450 MB | 4,511 MB |
| Two cubes, 100 mm | 0.25 mm | triangles, 100% | 2,527 MB | 3,073 MB |
| Ball, 150 mm | 0.8 mm |  | 509 MB | 883 MB |
| Open box, 150 mm, 2.4 mm walls | 0.8 mm | ironing all solid surfaces | 1,274 MB | 1,813 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | 100% | 511 MB | 743 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | Hilbert curve, 40% | 767 MB | 886 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | gyroid | 272 MB | 480 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | honeycomb, 40% | 762 MB | 885 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | octagram spiral, 40% | 528 MB | 597 MB |
| Open box, 200 mm, 6 mm walls | 0.8 mm | triangles, 100% | 961 MB | 1,338 MB |
| Cube, 200 mm | 0.8 mm | 100% | 356 MB | 469 MB |
| Cube, 200 mm | 0.8 mm | gyroid | 1,268 MB | 2,244 MB |

**Slices chosen to check the fit.** 62, in five rounds, each chosen before its reading was known. In the first four rounds, 7 of 48 slices took more than the estimate they had then: a heat sink with cubic infill 38% more (1,072 MB, and 776 estimated), and the others up to 23% more. The fit was changed for them. The heat sinks showed what hooked lines take. In the last round none of 14 took more: their estimates are 1.18 to 1.97 times what they take, and nothing was changed after it. So a part of a kind that isn't in these tables may still take more than its estimate.

| Model | Settings | Takes | Estimate |
|---|---|---|---|
| Ball, 80 mm, 14,160 triangles | gyroid, 25%, 3 walls | 946 MB | 1,234 MB |
| Cube, 120 mm | honeycomb, 25% | 1,594 MB | 2,235 MB |
| Open box, 150 mm, 5 mm walls | stars, 60% | 971 MB | 1,441 MB |
| Panel, 150 mm, 6 mm thick, 900 holes | 3 walls | 2,343 MB | 6,558 MB * |
| Tray, 120 mm, 25 mm high, 400 hexagonal holes |  | 559 MB | 969 MB |
| Scan, 80 mm, 89,400 triangles | organic supports | 815 MB | 934 MB |
| Dome, 100 mm, 20 mm high | ironing the top surfaces, 0.1 mm layers | 439 MB | 509 MB |
| Two plates at a right angle, 120 mm, 10 mm thick | 100% | 372 MB | 428 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | Hilbert curve, 20% | 879 MB | 1,221 MB |
| Hollow ball, 120 mm, 4 mm wall | cubic, 30% | 727 MB | 1,203 MB |
| 25 cubes, 30 mm | gyroid, fuzzy skin | 1,305 MB | 1,624 MB |
| Table, 90 mm wide, 80 mm high | grid supports, 1 mm apart | 183 MB | 234 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | honeycomb, 20% | 868 MB | 1,126 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | gyroid, 20% | 628 MB | 1,078 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | 3D honeycomb, 20% | 602 MB | 851 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | octagram spiral, 20% | 538 MB | 726 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | Archimedean chords, 20% | 629 MB | 978 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | stars, 20% | 537 MB | 773 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | grid, 20% | 335 MB | 454 MB |
| Open box, 150 mm, 5 mm walls | Hilbert curve | 537 MB | 778 MB |
| Ball, 80 mm, 6,240 triangles | concentric, 100% | 1,005 MB | 1,152 MB |
| Cube, 150 mm | Archimedean chords, 8% | 626 MB | 942 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | support cubic, 40% | 384 MB | 435 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | lightning, 40% | 331 MB | 370 MB |
| Table, 120 mm wide, 60 mm high | snug supports, honeycomb pattern, 0.3 mm layers | 539 MB | 604 MB |
| Table, 60 mm wide, 150 mm high | organic supports, 0.15 mm layers | 521 MB | 690 MB |
| Dome, 150 mm, 15 mm high | organic supports | 548 MB | 755 MB |
| Scan, 80 mm, 89,400 triangles | 12 walls | 1,137 MB | 1,676 MB |
| Ball, 80 mm, 6,240 triangles | ironing all solid surfaces, 0.3 mm layers | 549 MB | 769 MB |
| Open box, 120 mm, 2 mm walls | ironing all solid surfaces, 0.1 mm layers | 305 MB | 435 MB |
| Cube, 80 mm | scarf seams along whole walls, 0.1 mm layers | 492 MB | 683 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | fuzzy skin | 790 MB | 1,254 MB |
| Cylinder, 60 mm, 60 sides | concentric, 50% | 373 MB | 510 MB |
| Panel, 150 mm, 10 mm thick, 40 slots with round ends | 20 walls | 435 MB | 611 MB |
| Open box, 100 mm, 4 mm walls | concentric, 40% | 231 MB | 264 MB |
| Dome, 120 mm, 25 mm high | support cubic, 40% | 353 MB | 387 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | cubic, 40% | 1,072 MB | 1,612 MB |
| Heat sink, 120 mm, 50 mm high, 12 fins | adaptive cubic, 40% | 692 MB | 820 MB |
| Tray, 100 mm, 30 mm high, 225 hexagonal holes | triangles, 40% | 457 MB | 677 MB |
| Table, 100 mm wide, 100 mm high | grid supports, 0.3 mm layers | 183 MB | 234 MB |
| Table, 150 mm wide, 40 mm high | snug supports, honeycomb pattern, 1.5 mm apart | 566 MB | 849 MB |
| Four balls, 60 mm, 24,960 triangles | honeycomb | 659 MB | 946 MB |
| Cylinder, 80 mm, 24 sides | gyroid, 30%, 0.1 mm layers | 2,170 MB | 2,728 MB |
| Two plates at a right angle, 150 mm, 6 mm thick | Hilbert curve, 40% | 569 MB | 965 MB |
| Hollow ball, 100 mm, 3 mm wall | lightning | 622 MB | 896 MB |
| Dome, 100 mm, 12 mm high | Hilbert curve on top and bottom | 384 MB | 425 MB |
| Open box, 80 mm, 2 mm walls | fuzzy skin on all walls | 371 MB | 536 MB |
| Panel, 120 mm, 12 mm thick, 144 holes | stars, 40% | 699 MB | 1,102 MB |
| Heat sink, 150 mm, 80 mm high, 6 fins | triangles, 40% | 1,388 MB | 1,749 MB |
| Heat sink, 200 mm, 40 mm high, 16 fins | cubic, 25% | 997 MB | 1,965 MB |
| Heat sink, 100 mm, 60 mm high, 8 fins | honeycomb, 40% | 1,286 MB | 1,857 MB |
| Tray, 180 mm, 40 mm high, 10 slots | Hilbert curve, 40% | 344 MB | 484 MB |
| Panel, 150 mm, 40 mm thick, 36 square holes | triangles, 100% | 706 MB | 1,257 MB |
| Open box, 120 mm, 10 mm walls | cubic, 40% | 464 MB | 716 MB |
| Hollow ball, 120 mm, 8 mm wall | triangles, 40% | 758 MB | 1,217 MB |
| Cylinder, 150 mm, 60 sides | stars, 50% | 500 MB | 850 MB |
| Cube, 80 mm | cubic, 40%, 0.25 mm nozzle | 409 MB | 556 MB |
| Dome, 150 mm, 40 mm high | adaptive cubic, 30% | 446 MB | 561 MB |
| Heat sink, 150 mm, 60 mm high, 10 fins | adaptive cubic, 40%, 0.8 mm nozzle | 313 MB | 411 MB |
| Two plates at a right angle, 150 mm, 15 mm thick | gyroid, 0.15 mm layers | 840 MB | 1,256 MB |
| Dome, 120 mm, 15 mm high | 8 solid layers at the top | 306 MB | 362 MB |
| Scan, 90 mm, 39,600 triangles | octagram spiral, 30% | 662 MB | 841 MB |

**To measure a slice again,** build the engine (`engines/prusa/scripts/build-engine.sh`) and the tests (`swift build --build-tests`), and run "What a slice takes" with the slice's whole description in `PRUSA_MEMORY`. With only a part of one it fails, and lists the slices that have it. It prints what the slice takes and the estimate, and is skipped otherwise. Measure one slice at a time, each in a process of its own, with nothing else running: the footprint is the whole process's. The largest, the panel that's 20 mm thick with 1,600 holes, takes 9,683 MB. Ironing the solid cube of 200 mm takes about 4 GB and 3 minutes.

```bash
PRUSA_MEMORY="1 × box(walls: 1.2), 100.0 mm ironing=1 ironing_type=solid" swift test --skip-build --filter PrusaMemoryTests.takes
```

**Under a limit.** While the G-code is written, SlicerKit stops a slice when there isn't room for 0.6 of what the G-code has taken so far once more, and 128 MB. Three heavy plates ran under 16 made-up limits each, from 0.25 to 2.3 times what they take (2026-12-29, on a Mac). Here, "takes" leaves out what the process held before the slice, so it's lower than in the tables above.

| Plate | Takes | Over its limit | Fits, and is stopped | Goes through |
|---|---|---|---|---|
| Cube, 150 mm, gyroid | 2,913 MB | never | at 1.05, 1.15, 1.3 and 1.5 times what it takes | from 1.65 times |
| Cube, 200 mm, 3D honeycomb | 4,192 MB | never | at 1.05, 1.15, 1.3 and 1.5 times | from 1.65 times |
| Rough ball, 100 mm, 0.1 mm layers | 2,666 MB | at 666 and 1,333 MB | at 1.05, 1.15 and 1.3 times | from 1.5 times |

- **Every slice that couldn't fit was stopped.**
- **The price:** 11 of the 24 runs that would have fitted were stopped too.
- **Two steps can go over the limit,** since PrusaSlicer doesn't look for a cancel inside them ([PrusaCore#9](https://github.com/h3ckman/PrusaCore/issues/9)). iOS can end the app there. Only the ball did, in five runs at each of the two limits:
  - **Overhanging walls** (`PrintObject::calculate_overhanging_perimeters`), before the G-code: at 666 MB in 4 of 5 runs, by up to 321 MB and for up to 0.57 s.
  - **Seams** (`Seams::Placer::init`), at the start of the G-code: at 1,333 MB in 5 of 5 runs, by up to 105 MB and for up to 0.33 s. They take 200 to 400 MB within about 50 ms.

- **Straight lines and arcs didn't go over.** Three more plates ran under 44 limits, some of them right where a jump would have gone over, and none did. A solid cube of 200 mm (triangles, 2,805 MB) is stopped at 1.05 and 1.15 times what it takes, and goes through from 1.3 times. A smooth cylinder of 150 mm with 99 walls (3,090 to 3,224 MB, 360 sides, made only for these runs) is stopped at 4,650 MB and goes through at 5,115 MB. The solid cube, ironed, ran only under five limits that it doesn't fit.

**Where the 0.6 and the 2 GB in a second come from.** The process's whole footprint, at each of the watch's readings (every 10 ms) from the report of 90% on, for 23 plates in 31 runs (2026-12-29, on a Mac). A jump is a rise faster than 2.5 GB in a second, by more than 60 MB. Its share is what it adds, divided by what the G-code had taken by then, counted from the lowest reading since 90%, as the watch counts:

| Plate | Largest share |
|---|---|
| Cube, 200 mm, 3D honeycomb | 0.55 |
| Cube, 200 mm, solid, ironed | 0.52 |
| Cube, 200 mm, solid triangles | 0.50 |
| Open box, 200 mm, 3 mm walls, solid triangles | 0.49 |
| Cube, 150 mm, gyroid (more arcs than straight lines) | 0.45 |
| Ball, 80 mm, solid concentric | 0.45 |
| Cylinders, 60 to 200 mm, up to 99 walls, two of them printed slowly | 0.28 to 0.44 |
| Other balls, panels with round holes, the rough ball | 0.22 to 0.40 |

- **Between two readings** a jump can be a little higher. By the process's own highest, the largest was 0.58, for 90 MB after the first 156 MB. The 0.6 covers that too.
- **The level at 90% isn't the right start.** In one of two runs of the 150 mm cylinder with 99 walls, 370 MB from before the G-code went back to the system shortly after 90%. Counted from the level at 90%, the next jump would be 0.76.
- **The fastest steady growth** was the 200 mm panel's with 1,600 holes: 1.1 to 1.8 GB in a second, over 50 ms each, for a fifth of the time.
- **These runs can't be repeated from the repository.** Neither the code that took the readings nor the cylinder with 360 sides is in it.

To repeat a run under a limit, add the limit in megabytes to a slice's description, again one slice at a time. It prints how the slice ended, the most that it took, and when and for how long it was over. The limits of the first three plates were 0.25, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.95, 1.05, 1.15, 1.3, 1.5, 1.65, 1.8, 2 and 2.3 times what the plate takes; the cubes are `1 × cube, 150.0 mm fill_pattern=gyroid` and `1 × cube, 200.0 mm fill_pattern=3dhoneycomb`.

```bash
PRUSA_LIMIT=666 PRUSA_MEMORY="1 × scan(rings: 400), 100.0 mm layer_height=0.1" swift test --skip-build --filter PrusaMemoryTests.limited
```

**How far runs are apart.** Of the 84 slices that ran three times, half have runs that are within 9% of each other, and nine in ten within 25%. They're the ones whose first reading was far from their neighbors', or close to the estimate. The widest is the panel that's 4 mm thick with 1,600 square holes: 2,142 to 3,265 MB, 52% more. It depends on which of its tables are there at the same time. Small slices differ too, since what the process holds before the slice does, from 55 to 438 MB in 597 runs. So the estimate has 15% on top, and it's compared with the highest run, not with the middle one. A slice that ran once may take more another time.

**Small slices.** Before a slice, the process has worked out the list of printers, and may have been higher then than the slice makes it. So where the process's highest is from before the slice, the test takes the slice's own readings, one each millisecond.

**What the estimate doesn't count, or gets wrong:**

- **Too high: dense honeycomb and adaptive cubic infill in thin walls,** by 3.5 and 2.4 times in the two open boxes above. Where the walls leave room for less than a cell, there are fewer moves than the estimate counts.
- **Too high: signs with many small letters,** by up to 2.7 times above. Their walls get shorter toward the middle of a letter, and the estimate doesn't follow them.
- **Too high: thin panels with many holes,** by about twice for most and up to 2.8 times. The estimate counts a table for each layer that may have one at the same time, and often they aren't all there at once.
- **Too high, by up to about twice: much infill in thin walls,** and solid layers in large parts. So an estimate over an app's limit doesn't say for certain that the plate won't fit.
- **Too high: more walls than fit, around square holes,** by up to 3.1 times above. The walls of neighboring holes cut each other's arcs short, and the estimate counts whole ones.
- **Too high: many thin fins,** by 3.2 times in the heat sink with 40 fins above. Its fins are 1.3 mm thick, which the walls fill, and only its back has infill. The estimate counts infill lines along the whole outline of a layer that has room for some.
- **Too high: cylinders and other upright round parts with flat sides,** by 2.1 times with two walls and up to 2.8 with more. Each side is two triangles, so a slice has a point in the middle of it too, and the estimate counts all the points on a part's outline as corners.
- **Too low, probably: many walls around holes in a part whose places differ a lot in width,** such as a tray with thin partitions and a thick block with holes. The walls that fit are an average for each connected place. Not measured.
- **A short scarf seam on inner walls** counts the average number of walls, not all down to the middle of a compact part.
- **Too high, and not measured: a hole with a rough or blocky inside,** such as steps of 0.25 mm. Each corner gets whole arcs, though its neighbors cut them short.
- **Sharp inner corners in a part's own outline aren't counted,** as in a comb, or a slot that's open at the edge. PrusaSlicer's walls go around them in arcs too. The heat sinks have two for each gap, and still take less than their estimate, also without infill.
- **Too low: a short anchor for infill lines** (`infill_anchor_max` of 1 mm or so) with dense grid infill. Lines that would be connected along the outline then get a short hook each, and the estimate counts no hooks for grid. A cube of 200 mm with 1 mm takes 938 MB at 50%, and its estimate is 737 MB. With the profile's own anchor it takes 384 MB. At 40% it takes 547 MB, and the estimate of 635 MB is enough. Each ran once.
- **The table for a bottom on supports without a gap,** when the bottom has a monotonic pattern and the top another one.
- **Too high: supports inside holes that the slicing mode closes.** They're counted, though nothing is there to hold up.
- **Settings that add few moves.** One slice of a 100 mm cube and of a 100 mm ball (159,200 triangles) for each, measured only through the C interface, where the two take 120 MB and 568 MB without it. That reads lower than the Swift tests, whose process also holds the list of printers: there they take up to 144 MB and 637 MB. So these numbers show what a setting adds, not what a slice takes. The estimate for the two is 255 MB and 886 MB without it:

  | Setting | Cube | Ball |
  |---|---|---|
  | Raft of 5 layers | 119 MB | 598 MB |
  | Brim, 20 mm | 117 MB | 583 MB |
  | 10 skirts of 100 layers | 121 MB | 615 MB |
  | Draft shield | 109 MB | 613 MB |
  | Classic walls | 103 MB | 479 MB |
  | Classic walls with thin walls | 118 MB | 626 MB |
  | Extra perimeters | 113 MB | 564 MB |
  | Staggered inner seams at random places | 98 MB | 525 MB |
  | Interface shells | 92 MB | 519 MB |
  | Tops and bottoms: concentric | 103 MB | 571 MB |
  | Tops and bottoms: Archimedean chords | 117 MB | 556 MB |
  | Tops and bottoms: octagram spiral | 120 MB | 575 MB |
  | No infill anchors | 145 MB | 582 MB |
  | Infill every 2 layers | 101 MB | 568 MB |
  | No arcs | 119 MB | 583 MB |
  | Wiping at each retraction | 117 MB | 603 MB |
  | Avoiding walls on travel moves | 101 MB | 565 MB |
  | The pressure equalizer | 109 MB | 555 MB |
  | Comments in the G-code | 116 MB | 619 MB |
  | Spiral vase | 86 MB | 417 MB |

- **What grid and snug supports have beside their pattern.** Under a 100 mm top, 60 mm up, they take 80 to 104 MB with a sheath, contact loops, a concentric interface or 10 interface layers, against 112 MB without. These were measured only through the C interface, which reads lower than the Swift tests, so they too show what a setting adds, not what a slice takes.
- **Two or more organic branch settings at once.** Under a 100 mm top, 60 mm up, one alone takes up to 990 MB, with branches of at most 20°, and the estimate has room for that. Two at once weren't measured.
- **Supports for a mesh with parts of a surface turned the wrong way.** Those parts count as facing the other way, so what they need is missing or counted for nothing. It's rare: a mesh that's wholly inside out or mirrored is counted right, and so is a shell turned by itself.
- **A line width that PrusaSlicer refuses,** at or below the layer height. It gets a high estimate, and the slice then ends with PrusaSlicer's error.
- **Cancelling.** An estimate can't be cancelled. The longest seen is the 19 seconds above.
- **A part more than 2 m long, wide or high** gets the largest number there is, and a note that says so. PrusaSlicer's coordinates end there, and no printer in its profiles is that large.
- **Scarf seams that aren't along whole walls,** when a layer has many holes or islands: one seam for each layer is counted. Their seams are 20 mm long, so it takes a lot of them.

[`../on-device.md`](../on-device.md) has some of these slices as kinds of plate.

**The list of printers.** Working it out adds 60 MB on 6 threads and 98 MB on 14 to an app, once, measured through the C interface. In the Swift tests, which hold every printer with its settings too, the process held 55 to 438 MB before the slice in 597 runs, 151 MB in the middle, and had reached 173 to 447 MB on the way there.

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

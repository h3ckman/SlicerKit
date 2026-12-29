# Slicing on iPhone and iPad: limits and safeguards

Nothing guarantees that a phone slices every model well. Modern Apple chips are fast enough for libslic3r; what decides the experience is **memory**, **heat**, **backgrounding**, **crash containment**, and **size**. SlicerKit treats each one on purpose, and we measure against budgets on real devices instead of hoping (SK-17).

## What we know so far
- libslic3r runs in-process on iOS: an earlier open-source iOS port sliced and printed real parts from an iPhone 14 Pro (A16, 6 GB RAM), first with PrusaSlicer's engine and, from November 2026, with OrcaSlicer 2.4.2's. So both official engines have run on a phone. Its changelog records a full plate peaking at 2.9 GB, cut to 1.9 GB by slicing identical copies once and printing them as instances. Large meshes on the phone were still on its to-test list.
- No slice-time measurements exist yet (the archived port recorded memory, not time); M0 measures. Expect CPU to matter less than memory: libslic3r parallelizes with oneTBB, and recent A-series performance cores are desktop-class. Big plates, tree supports, and dense scans are where time and memory grow.
- The two official engines share libslic3r's pipeline and threading, so expect the same order of magnitude; the settings (tree or organic supports, Arachne walls, ironing, fine layers) will matter more than which engine runs them. The cross-engine report in `benchmarks.md` replaces this guess with numbers (M2).
- Desktop OrcaSlicer isn't immune either: 2.5.1 fixed an out-of-memory crash triggered by editing per-object speeds.

## Memory: the real limit
- **iOS ends apps that exceed their memory limit** (jetsam), without a catchable error. The limit depends on the device, not just its RAM.
- **`com.apple.developer.kernel.increased-memory-limit`** raises the limit on some device models. Apple says the app must still behave correctly when the extra memory isn't available, and to call `os_proc_available_memory()` to see how much is left. The entitlement is enabled per App ID in the developer account.
- **Reported ceilings** (developer forums, not official): about 6 GB per app on iPhones even with more RAM and the entitlement; up to ~15 GB in a development build on an M-series iPad; iPad apps on Apple silicon Macs report 16 GB; visionOS rejects the entitlement.
- `os_proc_available_memory()` is iOS-only (not macOS) and returns 0 once the app is over its limit, and also in a process that isn't an app.

**Safeguards in SlicerKit**
1. **Estimate first.** `session.estimate()` asks the engine for the most memory that the plate may take, and gives it beside `os_proc_available_memory()`. Apps show the result before slicing a big plate. OrcaSlicer's estimate is a first model, and the repository has no measurements behind it: 150 MB, 2 KB for each triangle, and half as much again with supports. It doesn't count infill, so with a lot of it the estimate can be far too low: 150 MB for a 150 mm cube with gyroid infill, which takes 3.4 GB ([SlicerKit#157](https://github.com/h3ckman/SlicerKit/issues/157)). PrusaSlicer's counts the moves that a plate's settings make, and is fitted to 368 slices on a Mac; what they took is below. Neither is fitted to slices on a phone.
2. **Triangle budget.** A 0.4 mm nozzle can't print detail finer than roughly its width, so scans get decimated before slicing (target: a few hundred thousand triangles per object; tune in M2). The budget is a setting, not a hard-coded number.
3. **Instances, not copies.** Identical objects are sliced once and placed as instances.
4. **Free early.** Release libslic3r's print and model state before parsing the G-code back; GCodeKit streams the file instead of loading it whole.
5. **Watch the app's limit and the device's memory.** While a slice or a preview runs, SlicerKit cancels it cleanly with `.insufficientMemory` and a suggestion (decimate, fewer objects, supports off), before the system ends the app. That's no guarantee, since a slice can't be stopped at every moment. It watches two things, since either can run out first:
   - **The app's own limit,** with `os_proc_available_memory()` every 10 ms. The slice stops when less than 128 MB is left. While OrcaSlicer or PrusaSlicer writes the G-code, it also stops when there isn't room for a part of what the G-code has taken so far once more, and the 128 MB: all of it for OrcaSlicer, 0.6 of it for PrusaSlicer. Both keep every move in one list; when the list is full, it moves to a place twice as big, and both are in memory until that's done, which a cancel can't interrupt. The adapter of an engine in this repository can say from when its list grows and how much of it to count (`growsListFrom` and `takesAgain`, which aren't public); theirs do. For every other engine only the 128 MB count. Two steps of PrusaSlicer's can still go over the limit on a heavy plate. The measurements are on [SlicerKit#157](https://github.com/h3ckman/SlicerKit/issues/157) for OrcaSlicer, and in [`engines/prusa-build-notes.md`](engines/prusa-build-notes.md#memory) for PrusaSlicer. A slice that waits for its turn isn't watched. No phone has confirmed this yet.
   - **The device's memory,** with a memory-pressure source, when the system calls it critical.

   Reading a very large model file can't be cancelled: the slice stops right after it.
6. **Bigger jobs elsewhere, optionally.** Apps can send a job that won't fit to desktop OrcaSlicer on a Mac. It's the app's choice; SlicerKit never uploads anything.

**PrusaSlicer's estimate, checked** on a Mac with six threads (2026-12-29), for a CORE One with its default profiles. For the 368 slices that it's fitted to, it's at least the highest of their runs, and mostly at most twice that. 223 of them ran only once, so one of them may take more another time. It isn't a promise for every plate, and a plate that's over by its estimate may still fit. No phone has confirmed it yet, and [`engines/prusa-build-notes.md`](engines/prusa-build-notes.md) has all the slices that it's fitted to, how far their runs were apart, and what it doesn't count; these are some of them.

| Plate | Takes | Estimate |
|---|---|---|
| Small part: a 20 mm ball, 6,240 triangles | 170 MB | 238 MB |
| Dense model: a 50 mm ball, 998,000 triangles | 822 MB | 1,225 MB |
| Full plate: nine 60 mm balls | 847 MB | 1,347 MB |
| Full plate with organic supports | 950 MB | 1,606 MB |
| Small part with large supports: an 80 mm top on a thin leg, organic | 525 MB | 835 MB |
| The same with snug supports | 154 MB | 223 MB |
| Scan: a 100 mm ball with a rough surface, 638,400 triangles | 1,503 MB | 2,269 MB |
| Fuzzy skin: a 200 mm cube, 260 MB without it | 825 MB | 1,314 MB |
| Thin walls at 100% infill: an open box, 200 mm, 3 mm walls | 1,169 MB | 2,295 MB |
| Ironing whole layers: an open box, 100 mm, 1.2 mm walls | 1,236 MB | 2,238 MB |
| Hollow part: a 100 mm ball with a 3 mm wall, gyroid infill | 562 MB | 991 MB |
| Gyroid infill at 15%: a 100 mm cube | 1,223 MB | 1,508 MB |
| Gyroid infill at 15%: a 200 mm cube, too much for a phone | 8,805 MB | 10,629 MB |

A cancel takes effect within a quarter of a second, also late: on the full plate at most 0.22 s, while the G-code is prepared, and half of the time within about 0.01 s (2026-12-29, at more than 60 moments of the slice, twice). On a heavy plate it can take longer: a rough ball in 0.1 mm layers went on for more than half a second ([`engines/prusa-build-notes.md`](engines/prusa-build-notes.md#memory)). Pictures are drawn first, and a cancel waits until they're done: up to 0.8 s with twelve of 900 pixels.

## G-code preview
Parsing and previewing grow with the move count, not the model. GCodeKit keeps about 40 bytes per move. GCodePreview uploads 28 bytes per move to the GPU once, and scrubbing, recoloring and orbiting never add more. A 1.3-million-move plate needs about 90 MB in all, a 4.8-million-move plate about 320 MB. Loading a file can be cancelled. RealityKit's `LowLevelMesh` would need 472 bytes per move, 1.9 GB for the larger plate (SK-31, `benchmarks.md`).

## Heat and battery
Sustained multi-core work warms a phone and the system throttles it. SlicerKit exposes `maximumThreadCount`; apps lower it when `ProcessInfo.thermalState` reaches `.serious` or Low Power Mode is on. Slices that take more than a few seconds show stage-by-stage progress so a slow phase never looks like a hang.

## Backgrounding
- The engine runs off the main actor, so the UI stays responsive while it works.
- Leaving the app gives a short grace period (`beginBackgroundTask`).
- **iOS/iPadOS 26 and later: `BGContinuedProcessingTask`.** Work the person started in the foreground can keep running in the background, with progress shown by the system. The task reports progress through `ProgressReporting`; the system or the person can stop it, and the app must then cancel cleanly. SlicerKit's `session.progress` is a Foundation `Progress`, so apps add it as a child of the task's progress. The earlier port requested a continued-processing task only for slices still running after about four seconds, so quick slices never show system UI. Forge does the same.

## Crash containment
iOS apps can't move the engine into a helper process, so a crash in libslic3r is a crash in the app. SlicerKit's defenses:
- **No exception crosses the ABI.** Every function in an engine's shim catches everything and returns an `sk_status` plus a message; the conformance kit checks the error paths.
- **Validate before the engine sees it:** NaN or infinite vertices, empty or degenerate meshes, absurd sizes, triangle counts over budget, unknown setting keys, values out of range.
- **Known sharp edges in libslic3r:** `Print::export_gcode` writes path-conflict results without a null check, so always pass a result object; reset the print's cancel state before each slice; see `docs/engines/orca-build-notes.md` › *Using libslic3r*.
- **Fuzz and sanitize on the Mac:** each engine's shim tests run under AddressSanitizer and UndefinedBehaviorSanitizer and take malformed meshes and configs.
- **Diagnostics without third parties:** apps can collect crash, hang, and memory diagnostics with MetricKit, which stays on device unless the person shares it.

## Two engines in one app
- Linking both official engines costs app size (each engine binary is recorded per release) and some clean, file-backed code memory, which the system can drop under pressure. Only the engine that's slicing allocates working memory.
- Two engines never slice at once: each has its own oneTBB thread pool, and memory is the limit. SlicerKit sees to it: a job waits until any other is done, whichever engine it's for, and can be cancelled while it waits.
- Budgets below apply per engine; the cross-engine report shows where they differ.

## Size and startup
- Each engine binary's size is recorded every release (`docs/benchmarks.md`).
- Orca's full profile library is about 12,000 small JSON files; PrusaSlicer 3.0's are YAML, for Prusa's own printers only. Each engine package bundles a curated subset; a larger library would ship packed into one archive or database, because thousands of loose files slow down installs and first loads.
- Profiles load lazily: the library indexes names on first use and resolves `inherits` chains only for the profiles a slice uses.

## Device floor
SlicerKit doesn't refuse older devices; it reports what fits. For apps that want a line: **A17 Pro or M1 and later (8 GB RAM)**. That's the same floor as Apple Intelligence (iPhone 15 Pro and later, iPads with M1 or later, iPad mini with A17 Pro), which an app using Apple's on-device model for design help needs anyway. 6 GB devices slice ordinary parts; big plates and dense scans may not fit.

## Performance budgets (first targets per engine; adjust after M0 and M2)
| Fixture | Profile | iPhone 15 Pro (floor) | iPhone 18 Pro / M-series iPad |
|---|---|---|---|
| `cube_20mm` | 0.20 standard | < 2 s, < 300 MB | < 1 s |
| 28 mm mini | 0.12 detail, tree supports | < 30 s, < 1 GB | < 15 s |
| Decimated scan (~300k triangles) | 0.20, tree supports | < 90 s, < 2.5 GB | < 45 s |
| Full plate, 10 parts | 0.20 standard | < 120 s, < 3 GB | < 60 s |

## How we measure
- **On real devices,** since simulators say little about phone performance and GitHub's runners have no devices: XCTest performance tests with clock, memory, and CPU metrics, run from Xcode on Alex's iPhone and iPad, plus the sample app's Benchmark screen (duration, peak `phys_footprint`, thermal state).
- **Per release:** results go into `docs/benchmarks.md` as a matrix (engine × device × fixture × profile) with OS, engine version, and binary revision; a regression over 20% blocks the release until explained.
- **Other platforms, right after G1:** Android flagships and the web get the same fixtures once M4's packages exist. Expect more variance and throttling on Android, and lower ceilings in the browser (WebAssembly memory is capped and threads need cross-origin isolation); Forge's [platforms doc](https://github.com/h3ckman/forge/blob/main/docs/platforms.md) has the plan.
- **Signposts:** each slicing stage is an `OSSignposter` interval, so Instruments shows where time goes.

## Sources
- [Increased memory limit entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit) · [`os_proc_available_memory`](https://developer.apple.com/documentation/os/os_proc_available_memory)
- Developer forum reports: [~6 GB iPhone ceiling](https://developer.apple.com/forums/thread/834805), [iPad up to ~15 GB in development builds](https://developer.apple.com/forums/thread/770868), [16 GB for iPad apps on Mac](https://developer.apple.com/forums/thread/724195), [not supported on visionOS](https://developer.apple.com/forums/thread/750251)
- [`BGContinuedProcessingTask`](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask)
- [Apple Intelligence device list (summary)](https://www.eweek.com/news/apple-intelligence-supported-devices/)
- [OrcaSlicer 2.5.1 release notes](https://newreleases.io/project/github/OrcaSlicer/OrcaSlicer/release/v2.5.1)
- The earlier iOS port's notes: its `CHANGELOG.md` and `PROGRESS.md` on the `main` and `PrusaSlicerVersion` branches (archived; see `docs/engines/orca-build-notes.md`)

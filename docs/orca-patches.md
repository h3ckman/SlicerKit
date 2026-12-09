# Patches against OrcaSlicer

Everything SlicerKitOrca changes in OrcaSlicer's source lives in `engines/orca/patches/`, one folder per Orca release: `<tag>/NNNN-<topic>.patch`, applied in order by `scripts/steps/13_orcaslicer.sh`, plus `<tag>/shims/` (new files copied into `src/libslic3r/ios_shims/`).

**Where patches come from (SK-21):** they're authored in our fork of OrcaSlicer, on a `slicerkit/<tag>` branch with one commit per topic, and exported here with `git format-patch --zero-commit --no-signature <tag>..slicerkit/<tag> -o patches/<tag>/`. To port to a new release, rebase that branch onto the new tag with git's tools, then export again. Upstream PRs are opened from the topic commits.

## Rules
- **One topic per patch**, guarded so desktop builds are unaffected (`SLIC3R_IOS` or CMake `if(IOS)`).
- **A header on every patch** (text before the first `diff --git` line, which `git apply` ignores): why, what it touches, how it was tested, and upstream status (`local`, `proposed #1234`, `merged in <tag>`).
- **Shrink, don't grow:** when Orca merges a change, drop the patch at the next engine update.
- **Origins stay visible:** a patch adapted from another AGPL project names it and the commit in its header.
- **Never edit a released series.** A fix means a new engine revision (`engine-<orca>-r<n+1>`).

## Status by release
| Folder | State | Notes |
|---|---|---|
| `v2.4.2/` | First light only, frozen | `0001-ios-baseline.patch`: the combined iOS patch from the archived port (origin in its header), unchanged. Applies cleanly to v2.4.2. Mixes seven topics; we don't split it because 2.4.2 is only for proving the toolchain. |
| `v2.5.3/` | **To write in M0** | The series 0.1.0 ships with. Rebuilt as one patch per topic in the fork (`slicerkit/v2.5.3`), keeping only topics 1–5 below. |

## Porting the iOS changes to v2.5.3 (checked 2026-12-09)
The 2.4.2 patch was test-applied, file by file, to the v2.5.3 tag (commit `40c0512`): **37 of 79 hunks** in already-existing files no longer apply. Most failures are in topics we drop.

| Topic | Files | Hunks that fail on v2.5.3 | Keep? |
|---|---|---|---|
| 1. Build option `SLIC3R_IOS` | `CMakeLists.txt`, `src/libslic3r/CMakeLists.txt` | 2/8, 5/7 | Yes: rewrite against 2.5.3's CMake (OCCT and OpenCV are still required there; Assimp is new and we build it) |
| 2. Shims (nanosvg, `RGB2HSV`, MD5) | `iOS_gui_shims.cpp` (new), `shims/openssl/md5.h` | applies | Yes: check at compile time whether 2.5.3 still needs them |
| 3. Platform (libproc, NFC via CoreFoundation, OpenVDB) | `utils.cpp`, `Model.cpp/.hpp`, `LocalesUtils.cpp`, `SLA/Hollowing.cpp` | 0/3, 2/6, 2/4, 1/1, 1/7 | Yes |
| 4. Correctness (uninitialized `Print` members) | `Print.hpp` (shares hunks with topic 7) | 5/8 for the file | Yes: candidate for upstream |
| 5. Robustness (bad legacy config value) | `Config.cpp` | applies | Yes: candidate for upstream |
| 6. PrusaSlicer import extras | `PrintConfig.cpp`, `Format/3mf.cpp`, `TriangleSelector.cpp`, `PrusaSettingsImport.*` | 1/2, 1/5, 1/1 | No (an app feature; revisit if users need PrusaSlicer 3MF settings) |
| 7. Full Spectrum colour mixing | `Feature/FullSpectrum/*`, `Print*.cpp`, `MultiMaterialSegmentation.cpp`, … | 11/16 in `PrintApply.cpp` alone | No |

Also new in 2.5.x and handled without patches: `SLIC3R_CAD` (the Design tab's CAD kernel; we pass `-DSLIC3R_CAD=OFF` for now), `ORCA_BUILD_PYTHON_STUBGEN_MODULE` (off), CGAL **6.2.1** instead of 5.6, **Assimp 5.4.3** (glTF/OBJ/FBX import; `scripts/steps/09g_assimp.sh`), the old Clipper library gone from the link line.

**Port checklist:** set `engine.lock.json` to v2.5.3 (tag, commit, `cgal` 6.2.1, `assimp` 5.4.3) → write topics 1–5 as commits on the fork's `slicerkit/v2.5.3` branch and export them to `v2.5.3/0001…0005` → `scripts/build-core.sh --only 2` until the series applies → build → write `scripts/lib/libs-v2.5.3.txt` from the link errors → slice the golden fixtures and compare with desktop Orca 2.5.3.

# Engine build scripts

> **Interim (SK-21):** these scripts are the reference build until the OrcaSlicer fork builds iOS through Orca's own CMake (`orca-ios-fork.md`); then they're deleted. Fixes found while running them go into `orca-build-notes.md` too, so the fork gets them.

`build-core.sh` builds SlicerKitOrca's engine binary from source on a Mac with Xcode: dependencies → OrcaSlicer's libslic3r with our patches → the SlicerKit ABI shim → one merged `libOrcaEngineCore.a` per slice → `build/OrcaEngineCore.xcframework` (+ zip and checksum). CI runs the same script (`ci.md`). The layout is the template for other engine folders (SlicerKit's `docs/engines.md`).

```bash
scripts/build-core.sh --list                  # the steps
scripts/build-core.sh                         # everything for iOS device + simulator, then package
scripts/build-core.sh --slice ios-simulator   # one slice
scripts/build-core.sh --only 16 --slice ios   # one step (here: libslic3r) for one slice
scripts/package-xcframework.sh                # repackage whatever slices exist
```

**First run:** several hours for both slices (Boost alone is 20–40 minutes per slice). Later runs skip finished steps; an engine update normally rebuilds only OrcaSlicer's part. Start it early and let it run.

**Where things go:** sources and per-slice sysroots in `~/Development/SlicerKit-deps/orcaslicer/` (one tree per engine; override with `SK_DEPS_ROOT`); outputs in `build/` (gitignored). Versions come from `engine.lock.json`.

**Requirements:** macOS on Apple silicon, full Xcode (not only the command-line tools), Homebrew. Step 0 installs cmake, ninja, pkg-config, automake, autoconf, and libtool. The scripts are committed as executable; if a copy lost the bit, run them with `bash` (as CI does) or `chmod +x scripts/*.sh scripts/*/*.sh`.

## Layout
| Path | What |
|---|---|
| `build-core.sh` | Runs the steps in order for each slice, then packages |
| `package-xcframework.sh` | `xcodebuild -create-xcframework` from `build/slices/*/libOrcaEngineCore.a` + `shim/include` (the entry header and module map); zip; SHA-256 checksum; optional signing (`SK_SIGN_IDENTITY`) |
| `lib/common.sh` | Paths, slice settings, `engine.lock.json` helpers, logging |
| `lib/libs-<tag>.txt` | Which static libraries are merged for each Orca release |
| `steps/` | One script per dependency or stage; each is idempotent (sentinel files) |
| `ci/latest-upstream-release.sh` | Compares the upstream's latest stable release with `engine.lock.json` (used by the release watch); works for any engine's tag prefix |
| `ci/hash-inputs.py` | Hashes what a build depends on (`deps` for the cache key, `engine` for `engine.lock.json`'s `binary.inputs_hash`) |
| `ci/use-upstream-version.sh` | Points `engine.lock.json` at another upstream release for a candidate build |

## Steps
`build-core.sh --list` prints these; the file number is the step number (`--from 16`, `--only 13`).

| Step | File | Was (PalmSlice's numbering, until 2026-12-09) |
|---|---|---|
| 0 | `00_prerequisites.sh` | same |
| 1 | `01_toolchain.sh` | same |
| 2 | `02_orcaslicer.sh` | `13_orcaslicer.sh` |
| 3 | `03_zlib.sh` | `05_zlib.sh` |
| 4 | `04_libpng.sh` | `06_libpng.sh` |
| 5 | `05_boost.sh` | `07_boost.sh` |
| 6 | `06_boost_nowide.sh` | `07b_boost_nowide.sh` |
| 7 | `07_tbb.sh` | `08_tbb.sh` |
| 8 | `08_expat.sh` | `09_expat.sh` |
| 9 | `09_gmp.sh` | `09b_gmp.sh` |
| 10 | `10_mpfr.sh` | `09c_mpfr.sh` |
| 11 | `11_cgal.sh` | `09d_cgal.sh` |
| 12 | `12_cereal.sh` | `09e_cereal.sh` |
| 13 | `13_qhull.sh` | `09f_qhull.sh` |
| 14 | `14_assimp.sh` | `09g_assimp.sh` (new in SlicerKit) |
| 15 | `15_orca_deps.sh` | `13b_orca_deps.sh` |
| 16 | `16_orca_libslic3r.sh` | `14_orca_libslic3r.sh` |
| 17 | `17_shim.sh` | `20_shim.sh` (new in SlicerKit) |
| 18 | `18_merge.sh` | `30_merge.sh` (new in SlicerKit) |
| 19 | `19_orca_profiles.sh` | `15_orca_profiles.sh` |

## Origin and changes
The dependency steps and `lib/common.sh` are adapted from the iOS build scripts of PalmSlice by Adam Dickin (https://github.com/adickin/PalmSlice, commit `8090dbd`, AGPL-3.0), which built OrcaSlicer 2.4.2 for iOS. They stay AGPL-3.0, and each file says where it came from. What we changed on 2026-12-09:
- Paths: repo-relative, one sysroot per slice under `SK_DEPS_ROOT` (was `~/ios-sources`, `~/ios-sysroot-{sim,dev}`); Orca sources, Orca-only dependencies, and libslic3r builds are kept per Orca tag, so two versions can coexist.
- Versions: read from `engine.lock.json` instead of being hard-coded; the ios-cmake toolchain is pinned to a tag (was `master`); unpinned fallback clones removed; MPFR downloads from its versioned URL (`mpfr-current` moves).
- CGAL: the version comes from the lock file, and a different installed version is replaced (2.4.x needs 5.6, 2.5.x needs 6.2).
- libslic3r: `SLIC3R_CAD=OFF` and the Python stub module off for 2.5.x; Assimp passed in when pinned.
- OrcaSlicer patches: a series per tag from `patches/<tag>/`, with the tag's commit checked against the lock file.
- Moved to the `engines/orca` folder the same day, with engine-generic names (`engine.lock.json` schema 2, `OrcaEngineCore`, `17_shim.sh`, `ci/*-upstream-*`) and one dependency tree per engine.
- Profiles go to `build/profiles/<tag>` (they were copied into the app).
- Removed: XcodeGen, and packaging only `libslic3r.a` into an app folder.
- Lint: passes `shellcheck -x` (quoted download URLs, no loops over `find` output, unused variables removed, `# shellcheck source=` directives).
- New: `14_assimp.sh`, `17_shim.sh` (the ABI shim), `18_merge.sh` (one library per slice), `package-xcframework.sh`, `build-core.sh`, `ci/`.

These scripts haven't run in this form yet. Expect small fixes on the first run (roadmap M0) and record them in `docs/session-log.md`.

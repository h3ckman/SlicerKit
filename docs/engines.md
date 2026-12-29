# Engines: how slicers plug into SlicerKit

_Status: proposed, 2026-12-09 (SK-19, SK-22, SK-23, SK-27). The ABI is a draft until 0.1.0._

SlicerKit is engine-neutral. An **engine** is a slicer's core (OrcaSlicer's libslic3r, PrusaSlicer's libslic3r, someday something else) compiled for a platform, wrapped in one small C interface, and shipped as its own package. Apps write against SlicerKit once and choose which engines to include; users can pick between them in the app.

## The mental model: drivers
It works like database drivers. In Java, apps code against JDBC's interfaces and each database ships a driver jar; nobody writes Postgres-specific code to run a query.

| JDBC | SlicerKit |
|---|---|
| `java.sql` interfaces | SlicerKit's Swift API (`SlicingSession`, `SlicingEngine`, `ProfileLibrary`) |
| A vendor's driver jar | An engine package: `SlicerKitOrca`, `SlicerKitPrusa` |
| `DriverManager` | The app's own list of engines it linked (no global registry) |
| `DatabaseMetaData` | `EngineDescriptor`: version, license, capabilities |
| SQL dialects | Setting keys, profile formats, and G-code comment dialects |
| JDBC compliance tests | `SlicerKitConformance`, the test suite every engine runs |

**Vocabulary.** In code and docs it's an *engine* (the word slicer projects use for their core). In an app's UI it's a *slicer* ("Slicer: OrcaSlicer 2.5.3"), because that's what people call them. Avoid *driver* on screen: in 3D printing it means stepper-motor drivers (the TMC2208s on an Ender's board), and on Apple platforms DriverKit is something else (SK-28).

## Official engines
| Engine | Package | License | Upstream | Status |
|---|---|---|---|---|
| OrcaSlicer | `SlicerKitOrca` | AGPL-3.0 | OrcaSlicer/OrcaSlicer 2.5.4, built from the fork h3ckman/OrcaCore (2.4.2 was first light) | Released, since 0.1.0 (2026-12-11) |
| PrusaSlicer | `SlicerKitPrusa` | AGPL-3.0 | prusa3d/PrusaSlicer 3.0 (3.0.0-beta1), built from the fork [h3ckman/PrusaCore](https://github.com/h3ckman/PrusaCore) | M2: released as a beta, since 0.8.0 (2026-12-29); slices on the simulator and the Mac, and matches PrusaSlicer's own app ([`engines/prusa-build-notes.md`](engines/prusa-build-notes.md)); nobody has sliced with it on an iPhone or an iPad yet, or printed from it ([plan](https://github.com/h3ckman/forge/blob/main/docs/plans/prusacore.md)) |
| Ours (`engines/native`) | `SlicerKitNative` (planned) | AGPL-3.0 or commercial | None: written from scratch in Rust (`native-engine.md`, SK-29) | N0: walls-only and spiral vase through `sk_engine.h` on macOS (`sk_native_engine`); not a product yet |

Both descend from Slic3r: OrcaSlicer forked Bambu Studio, which forked PrusaSlicer. They share the pipeline and threading model but differ in setting names, profile formats, defaults, and features. That's what makes offering both worthwhile (and comparing them side by side).

## Layers
```mermaid
flowchart TB
  APP["App (Forge, the sample, anyone's)"]
  subgraph CORE["SlicerKit (MPL-2.0): engine-neutral"]
    API["SlicingSession · SlicingEngine · ProfileLibrary · SettingsSchema"]
    GK["GCodeKit (parse) · GCodeKitUI (preview)"]
    ABI["SlicerKitABI: sk_engine.h"]
  end
  subgraph ORCA["SlicerKitOrca (AGPL)"]
    OA["OrcaSlicerEngine: small Swift adapter + profiles"]
    OB["OrcaEngineCore: shim + libslic3r (Orca) + deps<br/>one exported symbol: sk_orca_engine"]
  end
  subgraph PRUSA["SlicerKitPrusa (AGPL)"]
    PA["PrusaSlicerEngine: small Swift adapter + profiles"]
    PB["PrusaEngineCore: shim + libslic3r (Prusa) + deps<br/>one exported symbol: sk_prusa_engine"]
  end
  APP --> API
  APP --> GK
  APP --> OA
  APP --> PA
  OA --> API
  PA --> API
  API --> ABI
  OA -. "entry point" .-> OB
  PA -. "entry point" .-> PB
```
The engine's C++ shim does the engine-specific work (settings schema export, profile resolution, slicing, statistics). The Swift adapter in each engine package is a few lines: it hands SlicerKit the entry point and the bundled resources. SlicerKit's own Swift code drives every native engine through the same table. Engine-specific logic lives in C++ inside the engine so Android and the web can reuse it later; SlicerKit doesn't reimplement it in Swift.

## The contract (ABI v1)
The header is [`abi/sk_engine.h`](../../abi/sk_engine.h). It's the same on every platform: iOS and macOS today (of the released engines, only PrusaSlicer's runs on the Mac), Android and the web right after 0.1.0 (Forge D-40). An engine's shim is portable C++ written once against it; only the packaging differs per platform (*Packaging per platform* below). In short:
- **One exported function per engine**, named for it (`sk_orca_engine`, `sk_prusa_engine`), returning a table of function pointers for a requested ABI major version. Everything else in the binary is hidden, so two forks of libslic3r (same C++ symbols) can coexist in one app (SK-22).
- **Plain C at the boundary:** integers, UTF-8 strings, JSON documents for anything structured, float/index buffers for in-memory meshes, opaque handles (`sk_engine`, `sk_job`).
- **Ownership:** strings an engine returns stay valid until the next call on the same object or its destruction; callers copy what they keep.
- **Threads:** an `sk_engine` is used from one thread at a time; `job_run` blocks on a thread the caller owns; the engine may use its own worker threads, capped by `max_threads`; `job_cancel` works from any thread and returns at once. An engine whose core keeps global state may run one job at a time per process and make the others wait (the Orca shim does: libslic3r fills process-wide tables while slicing); a waiting job still honors `job_cancel`.
- **Errors:** an `sk_status` plus `last_error()` text, and from ABI 1.1 `last_error_json()`: what went wrong as a document (`code`, `message`, the `objects` concerned, `height_mm`, the `setting` at fault), so an app can point at the model and the layer ([#66](https://github.com/h3ckman/SlicerKit/issues/66)). SlicerKit turns it into `SlicingSession.Error.unprintable(_:)` (or `invalidSetting` when only a setting is at fault). No exception crosses the boundary; a C++ failure becomes `SK_ERR_INTERNAL`, never a crash.
- **Sandbox:** no network; reads only its resources and the inputs it's given; writes only to `temp_dir` and the job's output paths.
- **Determinism:** the same inputs give the same G-code, so golden tests can compare it with desktop output.
- **Versioning:** a major version may change anything. Minor versions only append fields to the table; callers check `struct_size` before using one. SlicerKit copies the part of an engine's table its `struct_size` covers and treats later fields as absent, so engines built for 1.0 keep working. 1.1 (SlicerKit 0.2.0) appends `last_error_json`.
- **Meshes:** `job_add_mesh` takes indexed triangles, and a triangle soup (three vertices per triangle, none shared) is valid input: the engine joins identical vertices, as it would reading the same mesh from a file.

### Documents at the boundary
| Call | JSON | Notes |
|---|---|---|
| `info_json` | `{id, name, version, revision, license, upstream{repo,tag,commit}, profile_format, capabilities[]}` | Static. Drives `EngineDescriptor` and provenance |
| `create` | `{resources_dir, temp_dir, max_threads, log_level}` | `resources_dir` is the package's bundled data |
| `settings_schema_json` | `{version, groups[{id,label,settings[{key,type,unit,default,min,max,enum[{value,label,common}],label,tooltip,mode,common}]}]}` | Generated from the engine's own option registry (`PrintConfigDef` in both libslic3r forks), so labels and limits are the engine's. An enum choice's `common` says which common value it means (`"tree"` for supports) |
| `load_profiles` | catalog: `{printers[], processes[], filaments[]}` with ids, names, vendor, compatibility; for a printer its `model` and `other_model_names`, `nozzle_diameter`, `bed_outline`, `printable_height`, `thumbnails`, and the ids of its `default_process` and `default_filament`; for a filament its `material` | The engine reads its own format. What a profile inherits counts as its own. **Everything but the ids, the names and a printer's vendor is optional:** an engine leaves out what its profiles don't say, and never fills in a default of its own. The bed's outline is the one the engine places parts by, in the printer's own coordinates. Orca's profiles have no other names for a model, so its engine lists none. A default is optional: an engine names one only when its own profiles do, and only when it's in the catalog and fits the printer. Some of Orca's printers still name one as it was called before; then it's the one with the same text before the `@` that lists the printer, if there's exactly one. **Not true yet** for a print setting with a condition (`compatible_printers_condition`) in place of a list of printers: Orca's engine doesn't read conditions, so it's offered to every printer and can be a printer's default. None of the Creality profiles that ship has one ([#145](https://github.com/h3ckman/SlicerKit/issues/145)) |
| `resolve_profiles` | in: `{printer, process, filaments[], overrides{}}`; out: a flat config | Inheritance applied; SlicerKit hashes it (SHA-256) for provenance |
| `validate_config` | `{issues[{key, severity, message}]}` | Never fails just because issues exist |
| `job_create` | `{config, objects[{name, path or mesh, transform, overrides, copies}], outputs{gcode_path, resolved_settings, preview_data}, options{label_objects, thumbnails, max_threads}}` | `copies` become instances, not duplicates |
| `job_estimate` | `{triangles, objects, peak_bytes_estimate, notes[]}` | Before running; feeds `SlicingSession.estimate()` |
| `job_result_json` | `{gcode_path, statistics{duration_s, filament_mm, filament_g, layers}, warnings[{code, message, objects}], resolved_settings_sha256, preview_data_path}` | |
| `last_error_json` (1.1) | `{code, message, objects[], height_mm, setting}` | After a failure, or NULL; codes are the engine's (Orca: `empty_first_layer`, `slicing`, `validate`) |

The documents' JSON Schemas are in `abi/schemas/`; the conformance kit checks every engine's documents against them.

## Common settings
Each engine names its settings differently. SlicerKit defines a short list of **common settings** that mean the same thing everywhere; each engine's schema maps them to its own keys. Apps use common settings for the everyday controls, so a plate keeps its intent when you switch slicers.

| Common setting | OrcaSlicer key | PrusaSlicer key |
|---|---|---|
| `layer_height` | `layer_height` | `layer_height` |
| `first_layer_height` | `initial_layer_print_height` | `first_layer_height` |
| `wall_count` | `wall_loops` | `perimeters` |
| `top_layers` / `bottom_layers` | `top_shell_layers` / `bottom_shell_layers` | `top_solid_layers` / `bottom_solid_layers` |
| `infill_density` | `sparse_infill_density` | `fill_density` |
| `infill_pattern` | `sparse_infill_pattern` | `fill_pattern` |
| `supports` (off, normal, tree) | `enable_support` + `support_type` | `support_material` + `support_material_style` |
| `brim_width` (0 for none) | `brim_type` + `brim_width` | `brim_type` + `brim_width` |
| `skirt_loops` | `skirt_loops` | `skirts` |
| `seam_position` | `seam_position` | `seam_position` |
| `nozzle_temperature` / `bed_temperature` | `nozzle_temperature` / `hot_plate_temp` (per plate type) | `temperature` / `bed_temperature` |

The table is a starting point: the engines' schemas are the source of truth. A common setting maps to every key whose schema entry names it, so one idea split over two keys (Orca's `enable_support` and `support_type`) works: a switch takes `off` as false, and an enum takes the choice whose `common` matches. Choice settings use SlicerKit's words: supports `off`/`normal`/`tree`; infill pattern `grid`/`lines`/`gyroid`/`honeycomb`/`cubic`/`triangles`/`concentric`; seam `aligned`/`nearest`/`random`/`back`. The conformance kit sets every common setting an engine maps and checks the value reaches its keys.

**A brim is one number for the app, and two keys in both slicers.** The kind (`brim_type`) decides whether there's a brim at all, and the width counts only for some kinds. So map both: give the kind that prints none the word `off`, the one around the outside the word `outer`, and the others no word. SlicerKit then picks `outer` for a width above 0 and `off` for 0, whatever the profile says. Both keys have to take the value: if one can't, setting it fails.

It works the other way round too: `SlicingEngine.commonSettings(for:)` reads the values a choice of profiles comes with. *Off* on any key means supports are off. A brim reads as 0 when its kind is `off`, and as its width when it's `outer`. When several choices share one engine value (PrusaSlicer 3.0's `everywhere` is both *normal* and *tree*), list that value once per choice, and the style key beside it decides; SlicerKit gives an app the value once (`SettingsSchema.Setting.options`). A setting is left out when its keys disagree (a bed temperature that differs per plate) or when the engine's value has no common word (supports painted by hand, or Orca's `auto_brim`, whose width Orca works out itself; most of its bundled printers start with that one). An app shows such a setting as the profile's own.

Everything else stays engine-native: an app can still set any key the engine's schema lists.

## Capabilities
Engines declare what they support, and apps hide what isn't there: `cancel`, `estimate`, `progress`, `mesh_input`, `input:stl`, `input:3mf`, `input:obj`, `object_labels`, `thumbnails`, `tree_supports`, `organic_supports`, `arachne_walls`, `multi_material`, `painting`, `arrange`, `auto_orient`, `mesh_repair`, `preview_data`, `binary_gcode`. New names are added in SlicerKit (minor ABI version), never invented by one engine alone.

## Profiles and G-code dialects
- **Profiles stay native, for now.** Our own engine-neutral library, built from every open source and exported to each engine, is planned in [`engines/profiles.md`](engines/profiles.md) (Forge D-44). Orca uses JSON files with `inherits` chains (about 12,000 files for ~1,000 printers); PrusaSlicer 3.0 uses YAML, where a printer is put together from parts and each profile carries a condition that says which printers it fits; it comes with Prusa's own printers only. SlicerKit's `ProfileLibrary` is a uniform catalog over either; the engine does the parsing and resolution. PrusaSlicer's *print settings* map to SlicerKit's *process*.
- **Switching engines** carries over the plate, the printer model (matched by vendor and model name), and the common settings; the app picks the nearest process in the other engine's library and shows what didn't carry over. Full profile translation between engines is lossy by nature; SlicerKit doesn't pretend otherwise.
- **G-code dialects:** feature comments differ (`; FEATURE: Outer wall` in Orca, `;TYPE:External perimeter` in PrusaSlicer), as do headers, thumbnail blocks, and object labels for Klipper's exclude-object. GCodeKit understands each official engine's dialect (and Cura's) and maps features onto one set, so previews color the same way whichever engine sliced. Engines that can write binary G-code (PrusaSlicer's `.bgcode`) write plain text for printers that need it, such as Klipper.

## Packaging per platform
| Platform | What an engine ships | Registry | Status |
|---|---|---|---|
| iOS, iPadOS, macOS (later visionOS) | A **dynamic framework** per engine inside an XCFramework, exporting only its entry symbol, with its bundled profiles inside; a SwiftPM binary target, plus the Swift adapter | **SwiftPM** (binary on GitHub Releases) | Orca: iOS built since 2026-12-10 (SK-22); macOS slice next (M1). Prusa: iOS and macOS |
| Android | A `.so` per ABI (arm64-v8a, x86_64 for the emulator) in an **AAR**, linked with 16 KB page alignment (Google Play requires it for apps targeting Android 15+), exporting only the entry symbol; a **Kotlin API** | **Maven Central** | Right after G1 (M4) |
| Web | A **WebAssembly** module with a **JS/TS API**; threads need cross-origin isolation (COOP/COEP) for `SharedArrayBuffer`; memory is capped, so big plates won't fit | **npm** | Right after G1 (M4). OrcaSlicer 2.5 already compiles to WebAssembly in another project (CubbySlicer) |

**Who publishes what (Forge D-40).** Two layers, and nothing moves between the repos:
- **The fork** (OrcaCore for Orca, AGPL) publishes the **raw core** per platform and slice on GitHub Releases: libslic3r, its dependencies, headers and licences, for C++ developers and for SlicerKit.
- **SlicerKit** publishes the **ready-to-use packages**: the engine-neutral API plus each engine (shim and core) behind `sk_engine.h`, on SwiftPM, Maven Central and npm. Engine-neutral parts (API, ABI header, conformance kit, the bindings' engine-neutral code) are MPL-2.0; engine packages are AGPL-3.0 (Forge D-23).
- **The pipeline:** the fork's `core.yml` (a tag builds every platform) → SlicerKit's release watch opens a PR → SlicerKit's engine workflow packages each platform → registries (`ci.md`). One recipe and one matrix row per platform.
- **Upstream** gets the recipe (and the release workflow, if they want it), not SlicerKit's packaging. If OrcaSlicer publishes cores itself, `engine.lock.json` points at upstream's releases and nothing else changes.

On Apple platforms a separate dynamic framework per engine is what keeps two libslic3r forks apart: each image binds its own internal symbols, and only the uniquely named entry point is visible. The fallback, if a framework ever doesn't fit, is a single-object prelink (`ld -r` with an exported-symbols list) of each engine's static libraries. Linking two engines' plain static libraries into one app fails with duplicate `Slic3r` symbols, which is why an earlier iOS port ruled out shipping both.

## Engine sources: a fork that builds the upstream's core for every platform (SK-21)
Each official engine builds from a **GitHub fork** of its upstream slicer that adds a **core-only build** (the slicing library and its dependencies, no desktop app) **to the upstream's own build system**, one platform at a time (iOS first, then macOS, then Android and the web right after 0.1.0), not from SlicerKit-side scripts:
1. In the fork, branch `core/<upstream-tag>` from the upstream tag; one commit per topic (core-only build, a platform's settings, portability, correctness, robustness), each guarded so desktop builds are unaffected. A platform is a file of dependency settings (`deps/deps-<platform>.cmake`) plus its case in the build script.
2. The fork publishes **one release per upstream version** with an archive per platform and slice (the core as a CMake package). The engine folder's `engine.lock.json` records the release, its checksums and the fork commit; the engine build downloads the core (or builds it from the fork), then builds the shim and packages it here.
3. On a new upstream release, rebase the topic commits onto the new tag with git's tools (`rerere` helps) as `core/<new-tag>`.
4. Upstream contributions are pull requests from a topic branch rebased on the upstream's `main`: the core-only build and its platforms as one offer, bug fixes as their own small PRs.

Orca's fork: `engines/orca-fork.md`; how the engine builds from it: `engines/orca-build-notes.md`. PrusaSlicer's engine: `engines/prusa-build-notes.md`. (First light on 2.4.2 used step scripts and a patch file, retired once the fork built 2.5.3.)

Why not make the engine package itself a fork: Swift Package Manager clones a package's whole repository, so a package repo that carries a slicer's full history would make every app download it; GitHub leaves forks out of repository search by default; and one repo can't fork two parents. The forks still show up in each upstream's fork network, and the upstream PRs are the visibility that counts.

## Releases and versions
- The package has one **SemVer version** (`0.1.0`, covering every product), and each version's GitHub release carries the binary of every engine in the list, except one whose entry in `engines/engines.json` says `in_releases: false` (`ci.md`, SK-05). The Release workflow rebuilds an engine only when its build inputs changed; otherwise it re-attaches the current binary.
- An engine package depends on SlicerKit with `from:` a minor version. An ABI major change is coordinated: SlicerKit supports the old and new major side by side for one minor release.
- `engine.lock.json` (schema 2) records the engine id, upstream repo/tag/commit, toolchain, pinned dependencies, and which binary the package points at, plus a hash of the build inputs that CI checks.

## The conformance kit
`SlicerKitConformance` is a library product. An engine's test target runs `ConformanceSuite(engine:options:).run()` and records every failed check; the result is a `Codable` `ConformanceReport`, which CI keeps as a file per run (`SLICERKIT_RESULTS`) for the scoreboard. Checks, each with a stable id:
- **ABI:** negotiation (major version, `struct_size`, no table for other majors), every slot filled, `info_json` and the settings schema valid against `abi/schemas/`, known capabilities only, `create` rejecting bad options with a message, `SK_ERR_EMPTY_PLATE` and `SK_ERR_INVALID_ARGUMENT` with `last_error` (and `last_error_json`, where given, valid against its schema).
- **Settings:** the schema is consistent (unique keys, known common settings and choices, defaults within limits); every common setting the engine maps reaches its keys; shared choices, the layer height, and a brim of 5 mm and of none read back as they were set (`settings.readBack`); an unknown override fails with `unknownSetting`.
- **Profiles** (engines with a profile format): the bundled catalog loads and matches its schema; every default a printer names is in the catalog and fits it (`profiles.defaults`; naming none passes); the detail of `profiles.bundled` counts the profiles and the processes that every printer is offered, since the kit can't know which printers a process is for; a selection resolves to the same SHA-256 every time.
- **Jobs**, on four generated fixtures (`cube_20mm`, `d20_30mm`, `cylinder_20x30mm`, `plate_4x_cube_10mm`): monotonic progress to 1; the G-code parses with GCodeKit, has the layers the engine reported and extrudes what it reported (±5%); the print has the model's height and footprint; nothing is written beside the output; identical G-code from identical inputs after normalization; copies as instances (same layers, twice the filament); a part placed at the middle of the bed in the catalog is there in the G-code (`jobs.bedCenter`, when the engine lists a bed); a brim width of 5 mm prints a brim and 0 prints none (`jobs.brim`, when the G-code says what its lines are for); a mesh slices like its file, and so does a triangle soup of a 128-sided twisted vase (`jobs.meshSoup`); `estimate()` counts triangles and instances; `cancel()` ends the slice within 500 ms and removes the partial file.
- **Errors:** unreadable models and objects off the bed map to `unreadableModel` and `outsideBuildVolume` naming the object.

Checks for capabilities an engine doesn't claim are skipped, not failed. A tiny MPL-2.0 **test engine** in plain C (`Tests/TestEngine`, fake G-code, deterministic) implements the whole table and passes with no skips, so SlicerKit's own tests run on Linux and in seconds without a real engine.

**One standard for every engine (Forge D-41).** The bar is set once, here, and applies to every engine the day it's added: Orca, Prusa, Cura, our own, or anyone's.
- **No engine ships without passing.** A release of any engine needs a clean report (every check for its claimed capabilities passing, nothing failing), golden tests against the results recorded for it, and its report on the scoreboard. A binary that the release rebuilds isn't compared with a fresh slice of the desktop app in that run; for Orca, the next weekly run does it ([`ci.md`](ci.md)). Our own engine gets no exemption, and Orca none for being first.
- **Reports go to the scoreboard automatically.** A run that builds an engine runs the kit on it and uploads the report (artifact `scoreboard-results-<id>`). When that run is on `main` with the documentation site, as a release is, the report goes on the scoreboard. So each new engine shows up beside the others with no extra setup.
- **The bar only rises.** A new check is added to the kit once and applies to every engine at the same time; an engine that fails it is fixed or the check is marked skipped for that engine's version with an issue (`ConformanceSuite.Options.skippedChecks`), never quietly dropped. Skipping one leaves out only what it checks: the schema, the profiles and the configuration to slice with load before the checks, an engine that can't load them fails every check that needs them, and `engine.available` always runs.
- **Claiming less is honest, not a loophole.** An engine that lacks a capability doesn't claim it; the scoreboard shows what each engine claims and skips, so users compare like with like.

## Adding an engine
1. **Check the license.** The app that links the engine takes on its license; say so in the package README.
2. **Start from an official engine folder** (`engines/orca` is the template): copy it to `engines/<id>/` with a new `engine.lock.json` (`engine` and `upstream` blocks). Outside this repo, vendor `abi/` and keep the same layout.
3. **Fork the upstream and add a core-only build** to its own build system, with its GUI, networking, and OpenGL off, for each platform the engine ships on; one commit per topic on `core/<tag>`.
4. **Write the shim** (`shim/*.cpp`) implementing `sk_engine.h`: schema export from the engine's option registry, profile catalog and resolution, jobs, cancel, statistics. Export only `sk_<engine>_engine`.
5. **Package** with a CMake project in `shim/` that includes the fork's build and links the shim into a dynamic framework, with the entry header and a framework module map (`shim/include/`); then an XCFramework.
6. **Write the Swift adapter** (`engines/<id>/Sources/SlicerKit<Engine>/`) and add its products to the root `Package.swift`: a type conforming to `SlicingEngine` that passes the entry point and the bundled profiles.
7. **Run the conformance kit**, then golden tests against the upstream desktop CLI of the same version.
8. **Benchmark** on the floor device; add the numbers to SlicerKit's `docs/benchmarks.md`.
9. **Put it on GitHub's list,** once the steps above work on your Mac: its entry in `engines/engines.json` ([the fields](ci.md#the-list-of-engines)), with `"in_releases": false`. GitHub's jobs work from that list, so no workflow changes. They also read the lock file's `fork` block with a published core, and its `binary` block, with `"revision": 0` and `null` for the rest. Add the engine to the two tests in `scripts/ci/tests/test_engines.py` that name every engine (`ListTests`), then run them ([`ci.md`](ci.md)).
10. **Prove it on GitHub:** `gh workflow run apple.yml --ref <branch> -f engines=<id>` builds and tests it.
11. **Open a PR to SlicerKit**: add the engine folder here, or, for an engine kept in its own repo, list it in this page's table. Once it's merged, the daily watch follows its slicer and its fork, and still no release has it.
12. **Let it into releases** when it meets the standard above, in a change of its own: `"in_releases": true`. The next release builds and publishes it. Nothing else does, so an engine that isn't finished can't get out.

## Engines we know about
| Engine | Family | License | Fit |
|---|---|---|---|
| OrcaSlicer | Slic3r (via Bambu Studio) | AGPL-3.0 | Official, first |
| PrusaSlicer | Slic3r | AGPL-3.0 | Official, second |
| Bambu Studio and vendor forks (for example Snapmaker Orca) | Slic3r | AGPL-3.0 | Same shim pattern; a vendor could ship its own engine package |
| CuraEngine | Ultimaker | AGPL-3.0 | Possible but harder: Cura's settings are Python formulas evaluated by the Cura frontend, so the engine needs a settings resolver |
| Kiri:Moto | GridSpace (JavaScript) | MIT | Could run as a custom (non-native) engine in JavaScriptCore; permissive, so an app using only it stays permissive |
| SlicerKit Native | Ours (Rust, clean-room) | AGPL-3.0 or commercial | A third flavor built for phones and every platform, behind the same `sk_engine.h` (`engines/native`, `native-engine.md`, SK-29) |

## What an engine never does
Touch the network, show UI, know about printers or project folders, keep global state that leaks between engine instances, write outside its directories, or let a C++ exception cross the boundary.

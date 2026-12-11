# SlicerKit decisions

Statuses: **Decided** (build on it) · **Proposed** (default unless Alex objects) · **Open** (needs Alex) · **Superseded**.
Change an entry in place (status, date, rationale) and note it in `session-log.md`.

_Revision 3 (2026-12-09, later): SlicerKit becomes the engine-neutral core; each slicer is an engine package (SK-19; one repo since SK-30); PrusaSlicer is the second engine (SK-24); the core is proposed MIT (SK-20; decided MPL-2.0 later); publishing 0.1.0 is Forge's gate (SK-26)._

| ID | Decision | Status | Date |
|---|---|---|---|
| SK-01 | One public repo with app-agnostic APIs: **SlicerKit** (core) plus one folder per engine (**SlicerKitOrca**, **SlicerKitPrusa** products, SK-30); Forge is the first consumer | **Decided** (Alex; Forge D-21), engine split Proposed | 2026-12-09 |
| SK-02 | OrcaSlicer engine: first light on **2.4.2**; **SlicerKit 0.1.0 on the latest stable 2.5.x** (2.5.3); later releases arrive as CI-built candidates and are adopted on purpose | Proposed | 2026-12-09 |
| SK-03 | **We own the iOS builds.** Other iOS ports considered; none followed or tracked, and none of their code is in SlicerKit | **Decided** (Alex, rev 2026-12-10) | 2026-12-10 |
| SK-04 | ~~One prebuilt static binary for everything~~ → one binary per engine (SK-22) | Superseded | 2026-12-09 |
| SK-05 | Engine binaries as GitHub release assets in each engine folder (tag `engine-<id>-<version>-r<n>`, `binaryTarget(url:checksum:)`), published only when build inputs change; `engine.lock.json` + CI check; a local build is used automatically | Proposed (updated) | 2026-12-09 |
| SK-06 | Swift API shaped after Apple's frameworks: `SlicingSession(engine:plate:configuration:)` (like `PhotogrammetrySession`), one-call `slice`, `SlicingEngine` with `availability`, `ProfileLibrary`, typed keys, Foundation `Progress` | Proposed (updated) | 2026-12-09 |
| SK-07 | Profiles stay in each engine's format; the engine resolves and SlicerKit hashes; curated subsets bundled per engine; **common settings** carry intent across engines | Proposed (updated) | 2026-12-09 |
| SK-08 | Platforms: iOS/iPadOS device + simulator first (minimum iOS 17); macOS slices in M1; visionOS later. Recommended device floor A17 Pro / M1 (8 GB) | Proposed | 2026-12-09 |
| SK-09 | Tests: core against a C test engine (Linux + simulator), conformance per engine, golden vs each upstream's desktop CLI of the same version, on-device performance against budgets | Proposed (updated) | 2026-12-09 |
| SK-10 | Apple-style docs: DocC catalogs + a sample project | **Decided** (Alex) | 2026-12-08 |
| SK-11 | SemVer 0.x tags + `CHANGELOG.md` per repo; apps (Forge included) depend on published versions; no submodules | Proposed (updated) | 2026-12-09 |
| SK-12 | Engine packages AGPL-3.0 (their engines are); `NOTICE.md` per engine; each release reproducible from its tag. The core's license: SK-20 | **Decided** (Forge D-14) for engines | 2026-12-09 |
| SK-13 | Built to be adopted: mirror each upstream's conventions, one patch per topic with upstream status, a platform-neutral ABI, transfer-ready repos | Proposed (Alex's direction) | 2026-12-09 |
| SK-14 | **GCodeKit** MPL-2.0, written from scratch; its SwiftUI preview moves to **GCodeKitUI** so GCodeKit stays portable | Proposed (updated) | 2026-12-09 |
| SK-15 | **Follow Apple's Kit pattern** for API, packaging, and docs (`kit-conventions.md`) | **Decided** (Alex) | 2026-12-09 |
| SK-16 | **CI builds engine candidates** in each engine folder on GitHub-hosted macOS runners for every build-input change and every stable upstream release; ends in a draft release + PR; no self-hosted runners; local build first | Proposed (Alex's request) | 2026-12-09 |
| SK-17 | **On-device limits handled on purpose:** memory estimate and budget, thread cap, background progress, crash containment, performance budgets measured on devices (`on-device.md`) | Proposed | 2026-12-09 |
| SK-18 | Privacy manifest in SlicerKit and each engine package; signed XCFrameworks | Proposed | 2026-12-09 |
| SK-19 | **Engine-neutral core, engines as packages** ("drivers"): SlicerKit holds the API, the C ABI, GCodeKit, and the conformance kit; each slicer ships as its own package implementing the ABI (`engines.md`) | Proposed (Alex's direction) | 2026-12-09 |
| SK-20 | **License the core MPL-2.0** (no engine code in it); engine packages carry their engine's license | **Decided** (Alex, Forge D-23) | 2026-12-09 |
| SK-21 | **Engine sources: a fork per upstream with a core-only build for every platform in the upstream's own build; one release per upstream version, an archive per platform.** `h3ckman/OrcaCore` carries `core/<tag>` branches (upstream tag + one commit per topic, guarded so desktop is untouched); SlicerKit builds from the fork's commit and adds only the shim and packaging; the same commits go upstream as a PR (`orca-fork.md`). In use since 2026-12-10 (OrcaSlicer 2.5.3, iOS); the interim step scripts and patch series are retired | **Decided** (Alex; platform-general 2026-12-10) | 2026-12-10 |
| SK-22 | **One dynamic framework per engine**, exporting only its entry symbol, so two libslic3r forks can share an app; prelinked static as fallback. Built by CMake from the fork's libslic3r target since 2026-12-10, with the bundled profiles inside | **Decided** (Alex, 2026-12-10) | 2026-12-10 |
| SK-23 | **Engine ABI v1** (`abi/sk_engine.h`): one exported entry per engine returning a versioned function table; plain C, JSON documents, opaque handles; capabilities; settings schema from the engine's own registry | Proposed (draft until 0.1.0) | 2026-12-09 |
| SK-24 | **PrusaSlicer is the second official engine** (SlicerKitPrusa), from the archived 2.9.6 iOS recipe, targeting the latest stable 2.9.x (2.9.7); 3.0 after it's stable | Proposed (Alex's direction) | 2026-12-09 |
| SK-25 | **Portable core:** SlicerKit and GCodeKit use no Apple-only frameworks (UI lives in `*UI` products); engine-specific logic lives in the engines' C++ shims; Linux CI from the start; Android (AAR) and web (npm) engine packages and the core on the Swift SDK for Android right after G1 (M4, Forge D-40) | Proposed (Alex's direction) | 2026-12-09 |
| SK-26 | **Publish gate:** SlicerKit 0.1.0 with SlicerKitOrca published on GitHub (tags, binary, DocC, sample builds from the releases) before Forge's slicing work; 1.0 when the API is frozen | **Decided** (Alex) | 2026-12-09 |
| SK-27 | **Conformance kit** (`SlicerKitConformance`) that every engine passes, plus an MPL-2.0 C test engine | Proposed | 2026-12-09 |
| SK-28 | Vocabulary: **engine** in code and docs, **slicer** in app UI; "driver" only as the analogy (it means stepper drivers in 3D printing) | Proposed | 2026-12-09 |
| SK-30 | **One repo for the core and every engine** (`github.com/h3ckman/SlicerKit`): one root `Package.swift`, engines in `engines/<id>/` with their own license, lock file, CI, and binary releases; split an engine out only if binary downloads ever become a problem | **Decided** (Alex) | 2026-12-09 |
| SK-29 | **Our own engine** (`SlicerKitNative`, shown as "Native (Beta)"): written from scratch in **Rust** in `engines/native`, clean-room, **AGPL-3.0 or commercial**, contributions under the Forge CLA; built for phones (bounded memory, parallel, incremental); the default engine for supported plates from N1, behind the G-code guard, with Orca as the fallback (`native-engine.md`) | **Decided** (Alex, 2026-12-10; Forge D-32, D-38). N0 landed 2026-12-10 ([#7](https://github.com/h3ckman/SlicerKit/issues/7)) | 2026-12-10 |
| SK-31 | **GCodePreview draws with a hand-written Metal renderer**, not RealityKit's `LowLevelMesh` (SceneKit is out): moves go to the GPU once, 28 bytes each, and the vertex shader expands each into a bead; scrubbing and recoloring change only the draw range and uniforms | Proposed (measured on the simulator 2026-12-10, [#13](https://github.com/h3ckman/SlicerKit/issues/13)); device numbers pending | 2026-12-10 |
| SK-32 | **One shared viewport (`Viewport`, `ViewportUI`)** for every 3D view (Forge D-52): our own camera and gesture rules, portable and tested once; UIKit recognizers and key commands, AppKit events and SwiftUI overlays on screen; RealityKit's camera controls and entity gestures not used (they can't keep the rules, Z-up, or the Metal view) | Proposed (2026-12-11, [#36](https://github.com/h3ckman/SlicerKit/issues/36)) | 2026-12-11 |

---

### SK-01 · Own repo: Decided (one repo for core and engines since SK-30)
The engine has nothing app-specific in it and is the heaviest build in the project. As separate packages they get clean APIs, their own tests and releases, and other apps can use them. Rev 3 splits it further: the engine-neutral core (SlicerKit) and one folder per engine, because SwiftPM downloads every binary target in a package's graph (so an Orca-only app shouldn't carry PrusaSlicer's binary), because the core can then be permissively licensed (SK-20), and because each engine follows its own upstream. A GitHub organization can hold them all in one place. Cost: more repos, and a cross-repo change means tagging packages.

### SK-02 · OrcaSlicer versions: Proposed (2026-12-09)
- **First light on 2.4.2.** Its iOS recipe is known to work, so the first local build proves the toolchain, the merge, and the packaging without also fighting a new Orca version.
- **SlicerKit 0.1.0 on the latest stable 2.5.x** (2.5.3 today): the Forge hub's CLI is 2.5.x (official arm64 builds start there), the 2.5 CLI flags (`--export-statistics`, `--strict`, `--repair`) make golden tests and repairs better, and there's no reason to anchor on 2.4.2. The port is bounded: a dozen or so hunks in five topics, CGAL 6.2.1, and Assimp (`docs/orca-patches.md`).
- **After that,** CI builds a candidate for every stable Orca release (SK-16). Adopting one is a reviewed choice with golden tests.

### SK-03 · We own the iOS builds: Decided (Alex, 2026-12-09; revised 2026-12-10)
Other iOS ports of these slicers were considered; none is followed or tracked, and since the move to 2.5.3 none of their code is in SlicerKit. The builds, the ABI and the Swift layers are ours. Code adapted from another project is credited where it lives, and AGPL-derived code only ever enters AGPL targets, never the MPL-2.0 core or GCodeKit (D-23); today that is only the fork's iOS dependency file (`orca-build-notes.md`).

### SK-05 · Release-asset distribution: Proposed (updated 2026-12-09)
SwiftPM downloads the zip and verifies its checksum; no Git LFS, no binaries in git. Each engine folder publishes its own binary releases (`engine-orca-2.5.3-r1`, …) when its build inputs change; SwiftPM ignores those non-SemVer tags, and Swift-only changes reuse the current binary. `engine.lock.json` (schema 2: engine, upstream, toolchain, deps, binary) records what the manifest points at and a hash of the build inputs; a CI job fails a PR whose inputs drifted. A local `build/<Name>.xcframework` wins over the release asset.

### SK-06 · Swift API after Apple's frameworks: Proposed (updated 2026-12-09)
`SlicingSession` follows RealityKit's `PhotogrammetrySession`: `init(engine:plate:configuration:)`, `process(requests:)`, an `outputs` async sequence of an `Output` enum, nested `Request`/`Result`/`Configuration`/`Error`, Foundation `Progress`, and a one-call `slice(_:with:configuration:to:)`. Engines conform to `SlicingEngine`, whose `availability` mirrors `SystemLanguageModel.availability`; native engines are built from `NativeEngine` (an entry point plus bundled resources). Apps that want a seam for tests wrap the session in their own protocol. The engine call blocks, so it runs on its own thread.

### SK-07 · Profiles and settings: Proposed (updated 2026-12-09)
Each engine reads its own profile format natively, so SlicerKit doesn't reimplement Orca's inheritance or PrusaSlicer's INI bundles; the engine resolves, SlicerKit hashes. A short list of common settings (layer height, walls, infill, supports, brim, temperatures, …) maps onto each engine's keys, so a plate keeps its intent when switching engines; everything else uses engine-native keys checked against the engine's schema.

### SK-08 · Platforms: Proposed (2026-12-09)
iOS and iPadOS device + simulator first, minimum iOS 17. macOS slices in M1 give fast tests on the Mac and Mac apps; visionOS later (it doesn't allow the increased-memory entitlement). SlicerKit never refuses a device; apps that want a floor use A17 Pro / M1 (8 GB RAM), the same floor as Apple Intelligence (`on-device.md`).

### SK-09 · Testing: Proposed (updated 2026-12-09)
The core is tested against a small MPL-2.0 C engine, so its tests run on Linux and the simulator in seconds. Every engine passes the conformance kit (SK-27) and golden tests against its upstream's desktop CLI of the same version. Performance is measured on real devices, per engine, against `on-device.md`'s budgets.

### SK-10 · Apple-style docs: Decided (Alex)
DocC catalogs with Getting Started, articles, an updates page, and later a tutorial; a sample project with an Apple-format README (`kit-conventions.md`).

### SK-11 · Versioning: Proposed (updated 2026-12-09)
SemVer tags and a CHANGELOG per repo; 0.x while the API moves. Apps, Forge included, depend on published versions; local work happens through Xcode's local package overrides (`Forge-dev.xcworkspace` in the `forge-ios` app repo). No submodules. Engine packages depend on SlicerKit `from:` a minor version.

### SK-12 · Licenses: Decided for engines
OrcaSlicer and PrusaSlicer are AGPL-3.0, so their engine packages are too, and so is any app that links them. Adapted scripts and patches keep their origin's notice. `NOTICE.md` in each engine package covers the libraries in its binary. The core's license is SK-20.

### SK-13 · Built to be adopted: Proposed (2026-12-09)
Each engine folder copies its upstream's conventions (OrcaSlicer: `AGENTS.md` with `CLAUDE.md` importing it, clang tooling, Catch2, CMake `deps/` layout, CI job shape), keeps every upstream change a small guarded patch with its upstream status, and keeps the ABI platform-neutral. Outreach waits for 0.1.0 with golden parity and Alex's OK. Details: `upstream.md`.

### SK-14 · GCodeKit: Proposed (updated 2026-12-09)
G-code parsing and the layer model are useful without any engine, so GCodeKit is MPL-2.0, written from scratch, with nothing copied from AGPL sources. Its SwiftUI `GCodePreview` moves to `GCodeKitUI` (Apple's Contacts/ContactsUI split), which keeps GCodeKit buildable on Linux and, later, Android. It understands each official engine's G-code dialect (and Cura's) and maps feature names onto one set.

### SK-15 · Apple's Kit pattern: Decided (Alex, 2026-12-09)
`kit-conventions.md` maps each convention to an Apple example and to SlicerKit, and ends with a checklist for new API.

### SK-16 · CI engine candidates: Proposed (2026-12-09, Alex's request)
In each engine folder: a daily job notices new stable upstream releases (GitHub can't trigger on another repo's releases) and starts a build on free GitHub-hosted macOS runners: one job per slice, cached dependency sysroots, the same `scripts/build-core.sh` as local builds, tests, then a draft release and a PR. Publishing stays manual. No self-hosted runners in public repos. The first build happens locally (roadmap M0).

### SK-17 · On-device limits: Proposed (2026-12-09)
Nothing guarantees on-device slicing by itself; memory is the binding limit, then heat and backgrounding. SlicerKit estimates before slicing (with the engine's own estimate), keeps a triangle budget, slices copies as instances, frees early, cancels on memory pressure, caps threads, exposes `Progress` for background tasks, contains C++ failures at the ABI, and checks budgets on real devices each release. Details: `on-device.md`.

### SK-18 · Privacy manifests and signatures: Proposed (2026-12-09)
A `PrivacyInfo.xcprivacy` in SlicerKit and in each engine package (apps can't declare an SDK's required-reason API use for it). Engine binaries are signed (self-signed with a published fingerprint until there's an Apple Developer identity).

### SK-19 · Engine-neutral core, engines as packages: Proposed (Alex's direction, 2026-12-09)
Alex asked: since we compile OrcaSlicer anyway, why not PrusaSlicer too, let developers pick, and let users switch slicers in the app; and how would anyone add another slicer later? The answer is the driver model: SlicerKit defines the API and a small C ABI; each slicer implements the ABI in a C++ shim and ships as a package. Engine-specific logic stays in the shim (reusable on Android and the web), the Swift adapter per engine is a few lines, and the conformance kit says what "SlicerKit-compatible" means. Details and the add-an-engine checklist: `engines.md`.

### SK-20 · Core license MPL-2.0: Decided (Alex, 2026-12-09)
With no engine code in it, the core can be MPL-2.0: anyone can build on the API (including apps that only use a permissive engine), and it's the piece Apple-platform companies could adopt. Engines keep their AGPL obligations, and apps that link an AGPL engine are AGPL either way. Decided 2026-12-09: **MPL-2.0** rather than the MIT first proposed, so any app (closed ones included) can use the core and GCodeKit while changes to their own files come back. MPL-2.0 combines with the AGPL engines (it allows secondary GPL-family licenses). Forge D-23 has the full license table.

### SK-21 · Forks as the build source: Decided (Alex, 2026-12-09)
Alex first suggested starting SlicerKit as a fork of OrcaSlicer. The product repo shouldn't be a fork (SwiftPM would clone a slicer's whole history into every app, GitHub leaves forks out of search, one repo can't fork two parents), but the engine *sources* should: **iOS support goes into OrcaSlicer's own build system in a fork**, as an opt-in iOS mode next to its desktop builds. The fork's `core/<tag>` branches (upstream tag + topic commits) are what `engines/orca` builds; SlicerKit keeps only the shim, linking, packaging, and releases. The same commits, rebased on upstream `main`, are the upstream offer: other developers get iOS builds of Orca without SlicerKit, and if Orca merges it the fork shrinks to nothing. Kept targeted: iOS build support and the portability fixes it needs; bug fixes as separate commits and PRs; no features. The step scripts and `patches/` stay until the fork build matches them, as the proven reference (they came from an iOS port that sliced real prints). Plan, branch model, CI, and the checklist of what the scripts taught: `orca-fork.md`. Supersedes the earlier "forks as workshops, patch series as the record".

**Revised 2026-12-10 (Alex): every platform.** More platforms will follow iOS, so the fork's build is a core-only build per platform rather than an iOS mode: one source, one recipe (`build_core.sh -P <platform>`, with `deps/deps-<platform>.cmake` for each platform's dependency settings), one release per Orca version with an archive per platform and slice (`core-v<version>-r<n>`, `OrcaCore-<version>-<platform>-<slice>.tar.xz`), on `core/<tag>` branches. The desktop app stays in the fork: removing it wouldn't speed the core build and would conflict with every Orca release. SlicerKit's shim and ABI are already portable; only their packaging is per platform.

### SK-22 · One dynamic framework per engine: Decided (Alex, 2026-12-10)
Two libslic3r forks define the same C++ symbols; linked as plain static libraries into one app they collide (an earlier iOS port ruled out shipping both for this reason). Each engine's merged static libraries are linked into its own dynamic framework that exports only its entry symbol: each image binds its own internal symbols, so engines coexist, and only the C entry is visible. iOS apps embed and sign their own frameworks; what they can't do is download code. Fallback: a single-object prelink (`ld -r` with an exported-symbols list) per engine. M0's first light stops at the static library; M1 packages the framework; M2 proves two engines in one app.

### SK-23 · Engine ABI v1: Proposed (draft until 0.1.0)
`abi/sk_engine.h`: a uniquely named entry per engine returns a versioned function table (info, create/destroy, settings schema, profile catalog/resolution/validation, jobs with estimate/run/cancel/result, in-memory meshes, last error). Plain C, JSON documents, opaque handles, strings owned by the engine until the next call. Minor versions append fields; callers check `struct_size`. JSON Schemas for each document in `abi/schemas/` (M1).

### SK-24 · PrusaSlicer as the second engine: Proposed (Alex's direction, 2026-12-09)
SlicerKitPrusa starts from the archived PrusaSlicer 2.9.6 iOS recipe (its patch touches four CMake files plus two stub sources and stub headers; extra dependencies heatshrink and libbgcode; CURL, OpenGL, GLEW, NLopt, OpenVDB, and the Z3-based sequential arrange stubbed out) and targets the latest stable 2.9.x (2.9.7, released 2026-11-02). PrusaSlicer 3.0 is in alpha; adopt it after it's stable. Starts after G1 (milestone M2).

### SK-25 · Portable core: Proposed (Alex's direction, 2026-12-09)
Alex wants a similar experience on mainstream Android devices and the web later. The cheap moves now: no Apple-only frameworks in SlicerKit's and GCodeKit's core targets (SwiftUI and Metal live in `*UI` products), engine-specific logic in the C++ shims, JSON documents at the ABI, and a Linux CI job so portability can't quietly rot. Swift 6.3 ships an official Swift SDK for Android, so the Swift core itself may run there later. M4, right after G1 (Forge D-40), packages an engine for Android (NDK, 16 KB-aligned `.so` in an AAR on Maven Central) and WebAssembly (npm), and builds the core with the Swift SDK for Android.

### SK-26 · Publish gate: Decided (Alex, 2026-12-09)
Alex wants SlicerKit finished and published to GitHub first, so the app and later workflows build on a real release. G1 = SlicerKit 0.1.0 with SlicerKitOrca published: tags, the engine binary attached, DocC on GitHub Pages, and the sample building from the published packages. Forge's Phase 2b starts against them. 1.0 = API frozen, after Forge 1.0 ships on it and both official engines pass conformance.

### SK-27 · Conformance kit: Proposed (2026-12-09)
`SlicerKitConformance` defines "SlicerKit-compatible": ABI negotiation, valid documents, common-setting mapping, profile resolution, deterministic output, cancel latency, error mapping, and the sandbox rules. An MPL-2.0 C test engine passes it too, which keeps the kit honest and the core's tests fast.

### SK-28 · Vocabulary: Proposed (2026-12-09)
"Driver" is a good mental model (JDBC drivers, printer drivers), and `engines.md` uses it that way, but on a 3D-printing screen it means stepper drivers, and on Apple platforms DriverKit. Code and docs say *engine*; app UI says *slicer*.

### SK-29 · Our own engine, right after the MVP: Decided (Alex, 2026-12-10); license AGPL-3.0 or commercial (changed from MPL-2.0 on 2026-12-10)
Alex asked why we'd keep depending on other projects' slicer builds once AI writes much of the code, and whether a third, native flavor should join the OrcaSlicer and PrusaSlicer packages. Proposed answer: yes, as a research track that only pays off if it's different in kind from libslic3r: permissive (clean-room from papers and permissive libraries), small, one Swift codebase for Apple platforms, Android, and the web, built for phone memory, and incremental. The upstream engines are 94,000 to 349,000 lines of C++ shaped by years of real prints, so quality starts behind and gets measured with prints and differential checks. Spike S15 (N0: vase mode and walls-only slicing in Swift) after G1, then go or no-go; first payoff could be instant draft previews (N1) while Orca or Prusa make the final G-code. License: **MPL-2.0**, clean-room (Alex, 2026-12-10, Forge D-32): it matches the core, includes a patent grant, keeps improvements to our files shared, and still lets closed apps and App Store builds embed it. First targets are where libslic3r can't follow: instant draft previews while dragging a setting, quick time and filament estimates, and streaming slices with bounded memory; final G-code stays with Orca until the public scoreboard (Forge D-41), the native engine's oracle, says otherwise. **Decided (Alex, 2026-12-10, Forge D-32 and D-38): build it.** Written from scratch, so the Forge authors hold its copyright. It's the engine the Forge apps will ship in the App Store once the scoreboard says its prints are good enough, replacing Orca there and making a paid store build possible. Spike S15 becomes milestone N0, which measures scope and pace and is no longer a go/no-go. **Licence (Alex, 2026-12-10):** AGPL-3.0 or a commercial licence from the Forge project (dual licensing), replacing MPL-2.0. **Faster (Alex, 2026-12-10):** N0 starts now in parallel, in Rust; from N1 it makes the final G-code for every plate whose settings it supports, behind GCodeKit's G-code guard, with Orca as the automatic fallback. Contributions to it take the **Forge CLA** (Alex, 2026-12-10; Forge D-23): a licence grant, no assignment, so the engine can also be licensed under other terms later. The rest of SlicerKit keeps the DCO. Its code lives in `engines/native` (2026-12-10). **N0 (2026-12-10):** the Rust library, CLI and `sk_engine.h` library slice walls-only and spiral vase plates for Klipper and Marlin, measured against OrcaSlicer's CLI from the first run (`native-engine.md` › *N0 results*). Details: `native-engine.md`.

### SK-30 · One repo: Decided (Alex, 2026-12-09)
Alex prefers one clean name and one place: `SlicerKit` (now at `github.com/h3ckman/SlicerKit`). The three-repo split (rev 3) mostly guarded against SwiftPM cloning huge histories, which only applies to forks of the slicers; our repo holds Swift, scripts, patches, and docs, while engine binaries live on releases. So: one root manifest with every product (SwiftPM reads only a root `Package.swift` for URL dependencies); `engines/orca`, `engines/prusa` folders with their own AGPL license, lock file, CI workflow (path-filtered), and releases (`engine-<id>-<version>-r<n>`); one SemVer for the package. Cost: an app may download every engine binary even if it links one (measure in M0; package traits may help). Upstream forks stay separate, as workshops (SK-21). Supersedes the repo split in SK-01 and SK-19; the engine model itself is unchanged.

### SK-31 · GCodePreview's renderer: Metal, Proposed (2026-12-10)
The task allowed two renderers, both measured in a time box ([#13](https://github.com/h3ckman/SlicerKit/issues/13)). SceneKit was ruled out from the start (soft-deprecated). The test plates repeat a 28 mm mini (OrcaSlicer 2.5.3, 0.20 mm, tree supports) on the bed, layer by layer. The sample's benchmark screen produced the numbers below (Release build, iPhone 18 Pro simulator on an M-series Mac).
- **Hand-written Metal:** GCodeKit already stores each move's end point as 12 packed bytes, which become the GPU's position buffer with one copy. A 16-byte record per move holds width, height, speed, line type, tool and fan. An instanced draw of a 10-vertex bead per move expands each move in the vertex shader: a diamond cross-section with normals pointing away from the axis, plus pointed ends that close corners. Moves that are hidden or don't extrude collapse to nothing.
  - Scrubbing layers or moves changes only the first move and the instance count.
  - Recoloring by speed, fan, height, width, flow or tool changes one uniform.
  - Travel moves are a second instanced line draw over the same buffers.
  - Requires iOS 17, the package's floor.
- **RealityKit `LowLevelMesh`:** no material can expand a bead from per-move data, so each move needs its own vertices: 10 vertices of 28 bytes and 48 32-bit indices, 472 bytes per move. Scrubbing works by changing the mesh part's index count. Recoloring means rewriting vertex colors, or a ShaderGraph lookup from a vertex attribute. Requires iOS 18.
- **Measured, 16 minis (1.28 M moves, 51 MB of G-code, parsed in 174 ms):**
  - Metal: first frame after 100 ms, 34 MB of GPU buffers.
  - LowLevelMesh: mesh built in 269 ms, **525 MB** of mesh buffers, all of it counted in the app's footprint.
  - Frame intervals while scrubbing a layer per frame: both 16.7 ms median, at the simulator's 60 Hz cap. Metal p95 19.1 ms, LowLevelMesh 17.3 ms.
- **Measured, 60 minis (4.79 M moves, 192 MB of G-code, parsed in 972 ms):**
  - Metal: first frame after 618 ms, 128 MB of GPU buffers.
  - Scrubbing: 18.3 ms median, 41 ms p95.
  - Orbiting with every layer showing: 38 ms median, which is vertex-bound.
  - LowLevelMesh: built in 1.1 s, **1.92 GB** of mesh buffers. Scrubbing: 18.1 ms median, 50 ms p95. A phone would end the app at that size (about 6 GB per app on iPhones, usually less).
- **Decision:** Metal. Memory decides it. On a phone, the app's limit binds before the GPU does (`on-device.md`): a full plate at fine layers in RealityKit would take gigabytes, where Metal takes about 28 bytes per move. Metal also keeps scrubbing and recoloring free and stays on iOS 17. RealityKit wins on lighting and integration, which a toolpath preview barely uses. Forge's plate canvas stays in RealityKit (models, gizmos), with the same camera conventions.
- **Needs a real device:**
  - Frame time. The simulator renders with the Mac's GPU, caps at 60 Hz, and reports no GPU timestamps.
  - Thermal behaviour on long scrubs.
  - The memory limit with a 5-million-move plate on a 6 GB and an 8 GB iPhone.
  - Whether MSAA 4× stays affordable.
  - Run the benchmark screen on the floor device (iPhone 15 Pro) and an M-series iPad, then move this to Decided.
- **Not tried in the time box:** feeding beads to `LowLevelMesh` through per-instance vertex layouts (the 27 SDK's `Layout.stepFunction`). Unless a RealityKit material can place vertices from per-instance attributes, the beads would still be expanded per vertex.

### SK-32 · One shared viewport, our own gesture layer: Proposed (2026-12-11)
Forge D-52 puts every 3D view (the plate canvas, the G-code preview, later Quick Look and heatmaps) on one camera and one set of gestures, with renderers plugging in ([#36](https://github.com/h3ckman/SlicerKit/issues/36), forge `docs/plans/shared-viewport.md`). It lives here because `GCodeKitUI` uses it, and stays minimal by scope (AGENTS.md): camera, input, a renderer protocol, overlays.
- **Shape:** `Viewport` (portable, Foundation only) holds `ViewportCamera` (Z-up turntable, yaw 0 from the front, 40°, pitch −85°…89°, home view fitted to the visible area with a 10 % margin, 0.4°/pt orbit, 1.15× zoom steps, `Codable`), `ViewportInput` (every gesture rule as plain calls, so the rules run and are tested on Linux) and the protocols: `ViewportRenderer` (bounds, draw from a camera), `ViewportHitTesting` (the handle and the object under a point, with depths) and `ViewportManipulating` (drags, taps, undo). `ViewportDragTarget(_:picksUp:)` decides what a drag grabs, so every renderer follows the same precedence. `ViewportUI` puts it on screen: `ViewportView` lays a transparent input view over any drawing and SwiftUI overlays on top (`ViewportProxy.project`).
- **Apple's pieces, rule by rule** (evaluated 2026-12-11, against the iOS 17 / macOS 14 floor):
  - *Camera (Z-up, home view, shared state):* RealityKit's `realityViewCameraControls(.orbit)` (iOS 18) orbits a `RealityView`'s camera, but in RealityKit's Y-up world, with its own rates and limits, no home view fitted to a visible area, and no pose an app can read, save or hand to another view; it doesn't exist for a Metal view. Not used: renderers place their own camera from `ViewportCamera` (`viewMatrix`, `transform`).
  - *One finger orbits or drags what it started on:* entity-targeted gestures (`DragGesture().targetedToAnyEntity()`, with `InputTargetComponent` and collision shapes) find the entity under the finger, but can't express the precedence (a handle's drawn shape in front of the object, the object over a handle's larger target behind it, selected versus picked up), need collision shapes for screen-sized handle targets, and don't exist for the Metal view. Not used for the decision; a RealityKit renderer may still answer `ViewportHitTesting` with RealityKit's own ray casts (`Scene.raycast`) where that's simpler than its own.
  - *Two fingers pan and pinch zoom:* SwiftUI has `MagnifyGesture` but no two-finger pan (`DragGesture` follows one touch). UIKit: a two-touch `UIPanGestureRecognizer` with a pinch, recognized together.
  - *Two- and three-finger taps:* SwiftUI tap gestures count taps, not fingers. UIKit (`numberOfTouchesRequired`).
  - *Pencil grabs while fingers orbit:* SwiftUI gestures don't say whether a touch is a finger or a Pencil. UIKit (`allowedTouchTypes`, recognized alongside fingers); `UIPencilInteraction` for double tap and squeeze (iOS 17.5).
  - *Pointer and trackpad:* mouse buttons and wheel-versus-trackpad scrolling exist only in UIKit (`buttonMask`, `allowedScrollTypesMask`) and AppKit events. Used.
  - *Keyboard:* SwiftUI's `onKeyPress` needs a focused SwiftUI view and doesn't list keys in the iPad's ⌘ overlay; `UIKeyCommand` does (with `discoverabilityTitle`). Used on iOS; `keyDown` on the Mac.
  - *Overlays:* SwiftUI views positioned by the camera. `RealityView` attachments only work inside a `RealityView`, so they can't serve the Metal view.
  - *Also used:* the Reduce Motion environment value (resets jump instead of animating) and SwiftUI transactions (`withAnimation { camera = nil }` animates a reset). `ARView.installGestures` (ARView only, Y-up, plane translation) and SceneKit's camera controller (SK-31) were out from the start.
  - *Later:* with an iOS 18 floor, `UIGestureRecognizerRepresentable` can attach the same recognizers to SwiftUI views directly instead of through an overlay view.
- **GCodeKitUI** uses it: its own camera and gestures are gone (`GCodePreview.Camera` is now `ViewportCamera`). The AR view, Quick Look and the plate canvas move in forge-ios after a release (Forge D-52, step 4).


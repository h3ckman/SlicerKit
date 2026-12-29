# Changelog

SlicerKit follows [Semantic Versioning](https://semver.org); while it's 0.x, a breaking change
bumps the minor version. Each engine package notes its engine version and binary revision.

## 0.8.0 (2026-12-29)

A second slicer: PrusaSlicer, beside OrcaSlicer and through the same calls. **It's a beta:** the engine is PrusaSlicer 3.0.0-beta1. It has been tested in the iOS Simulator and on the Mac, against PrusaSlicer's own app. Nobody has sliced with it on an iPhone or an iPad yet, and nobody has printed from it. Tell the people who use your app; `descriptor.isPrerelease` is `true` for it.

### Breaking
No call was removed or renamed. The second of these is for every app on iPhone and iPad, and the last for every app, also with OrcaSlicer alone. The first three can fail, or fail in another way, where 0.7.0 didn't:
- **`carried(to:)` throws `notFound` before a process or a filament is picked, when the new slicer has no printer that fits, or several that fit equally.** Before, it returned a configuration without any profile. Let the person choose from the new library's `printers(vendor:model:)`, or from every printer when that's empty, and carry with the new `carried(to:for:)`. When one printer fits, it's kept now, and what isn't picked stays open. With only a process or only a filament picked, it also throws when the new slicer has none of that kind for the printer. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))
- **On iPhone and iPad, a slice or a preview stops with `insufficientMemory` before the app reaches its own memory limit**, where the system would close the app. Before, only the device's memory as a whole was watched. A slice also stops when its G-code may need more room than there is, so a plate that would have fitted can stop too: with up to about half of the memory to spare with OrcaSlicer, and up to about 40% with PrusaSlicer. An engine that you add yourself has no such forecast. A slice can't be stopped at every moment, so on a heavy plate the app can still reach its limit. If your app shows this error and its `recoverySuggestion` already, there's nothing to change. ([#157](https://github.com/h3ckman/SlicerKit/issues/157))
- **`engine(message:)` instead of `unreadableModel` when a slicer's message names no file and several could be meant.** Before, the error named one of them, which could be the wrong one. OrcaSlicer and PrusaSlicer always name the file. ([#155](https://github.com/h3ckman/SlicerKit/issues/155))
- **Xcode downloads both slicers with the package**, about 30 MB more. Swift packages fetch all of a package's binaries, whichever product an app uses. Your app doesn't grow: it holds only the slicers that you link. ([#159](https://github.com/h3ckman/SlicerKit/issues/159))

### Added
- **`SlicerKitPrusa`: PrusaSlicer 3.0.0-beta1 on iPhone, iPad, the Simulator and Macs with Apple silicon.** Add the product and use `PrusaSlicerEngine()` where you have `OrcaSlicerEngine()`; an app can have both. It has the profiles for Prusa's printers and the Creality Ender-3 Pro. It takes models from STL files and from memory, and has supports, organic ones too, object labels for Klipper, thumbnails, and an estimate of time and memory. It adds 8 to 20 MB to an app's download, by how well the App Store can compress it. Like `SlicerKitOrca` it's under the AGPL-3.0, which an app that links it takes on. ([#132](https://github.com/h3ckman/SlicerKit/issues/132), [#154](https://github.com/h3ckman/SlicerKit/pull/154))
- `SlicerKitPrusaLicenses.notices()`: the notices of everything the PrusaSlicer engine carries, with full texts, offline. Show it beside OrcaSlicer's. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))
- The guide *Slicing with PrusaSlicer*, in the package's documentation. To read it in Xcode, choose Product > Build Documentation.
- `carried(to:for:)` on a configuration moves it to another slicer's printer that the person chose, for when `carried(to:)` finds several that fit equally well. ([#146](https://github.com/h3ckman/SlicerKit/issues/146))
- `EngineDescriptor.isPrerelease` says whether a slicer is a beta or another early version, so your app can say so. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))

What to know when you offer PrusaSlicer:
- **Some printers start without a print setting,** the MINI with a 0.4 mm nozzle among them: their profile names one that this beta doesn't have. `defaultProcess(for:)` is `nil` then. Show `processes(for:)` and let the person choose.
- **`estimate()` is a warning, not a verdict.** Gyroid or honeycomb infill in a large part, thin walls or many small parts at high infill, many small holes, rough scans, wide supports, fuzzy skin and ironing can take gigabytes, and the estimate counts them. A plate that's a little over the limit may well fit, and one that's under it can still run out of memory: warn people and let them go on. ([#158](https://github.com/h3ckman/SlicerKit/issues/158))
- **On a heavy plate the app can still reach its memory limit,** and iOS then ends it. Two of PrusaSlicer's steps can't be stopped halfway, the overhanging walls and the seams. ([PrusaCore#9](https://github.com/h3ckman/PrusaCore/issues/9))
- **When SlicerKit places the parts itself, it leaves room for supports, rafts and brims, where the bed has it.** On a plate that's too full, parts go closer together, and what's around them may meet. Organic supports can meet on any plate, and so can the supports and rafts of star-shaped parts. ([#170](https://github.com/h3ckman/SlicerKit/issues/170))
- Fuzzy skin with a point distance under 0.01 mm is refused before the slice starts, because this beta never finishes one at 0. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))
- Not in it: PrusaSlicer 2's profiles, printers with several tools or a filament changer, 3MF, OBJ and STEP files, binary G-code, and settings for a single object.

### Changed
- One slice runs at a time in an app, whichever slicer it's for: a second session's slice waits for its turn, and can be cancelled while it waits. A phone hasn't the memory for two. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))
- A model without a name, or with nothing to read in it, is "Object" and its number in the G-code ("Object 2"). Before, a slicer could use the file's name. ([#155](https://github.com/h3ckman/SlicerKit/issues/155))
- `Setting.options` in a settings schema lists each of the slicer's values once. A slicer may give one value several meanings; before, the value was in the list once for each. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))
- For people who build an engine: the conformance kit's golden comparison also reads the settings that PrusaSlicer writes into its G-code. ([#154](https://github.com/h3ckman/SlicerKit/pull/154))
- `requestProgress` comes only when the fraction has changed, for every slicer. Before, the same fraction could come several times in a row. ([#174](https://github.com/h3ckman/SlicerKit/pull/174))
- When a person cancels a slice, it ends without `insufficientMemory`, also when the device had just run critically low on memory. Before, the error came too. ([#157](https://github.com/h3ckman/SlicerKit/issues/157))

### Fixed
- **A model's name can't put a command into the G-code.** A line break in it ended the comment that OrcaSlicer writes the name into, and the printer would run what followed. Every slicer now gets the name on one line, with spaces for line breaks and other control characters. If that makes it the same as another model's, it gets a number: "Bracket (2)". Errors and warnings still list your app's models by the names it set. ([#155](https://github.com/h3ckman/SlicerKit/issues/155))
- `unreadableModel` names the file that the slicer couldn't read. Before, it could name another one on the plate, when that model's name was part of the slicer's message. ([#155](https://github.com/h3ckman/SlicerKit/issues/155))
- `insufficientMemory` gives the memory there was when the slice began. Before, it was read after the slice had given its own back, so the reason could say that a slice needs 1 GB and 2 GB is available. The reason (`failureReason`) is now `nil` when the estimate was no more than what was available. ([#157](https://github.com/h3ckman/SlicerKit/issues/157))
- After your app sets the new slicer's printer itself, `carried(to:)` no longer keeps the old slicer's own settings: it drops them, and its report lists them. ([#146](https://github.com/h3ckman/SlicerKit/issues/146))

### Under the hood
- GitHub builds, tests, releases and watches every slicer from one list, `engines/engines.json`. A release rebuilds only the slicers that changed. ([#159](https://github.com/h3ckman/SlicerKit/issues/159))
- The daily watch follows PrusaSlicer's betas until 3.0.0 is out, and opens an issue or a pull request for a person. OrcaSlicer's stays on stable releases. ([#159](https://github.com/h3ckman/SlicerKit/issues/159))
- `third-party.json` lists most of what the PrusaSlicer engine is made of. Seven libraries have no rows there yet (CGAL, Eigen, GMP, libjpeg-turbo, libpng, MPFR and Qhull), and neither has the code that PrusaSlicer took from web pages. The engine's `NOTICE.md` lists all of it. ([#159](https://github.com/h3ckman/SlicerKit/issues/159))

## 0.7.0 (2026-12-27)

### Breaking
No call was removed or renamed. These change what your app gets back, or what it prints:
- **A slice with SlicerKitOrca heats the bed for the build plate that the OrcaSlicer desktop app starts with.** Before, it was always the Cool Plate: the generic PLA got 35 °C instead of 55 °C, and the generic ABS a cold bed. Take out any bed temperature you set to make up for that. If your app names the plate itself (the native setting `curr_bed_type`), nothing changes. This holds for the profiles in the package: if your app loads Bambu Lab's itself, name the plate, since the desktop app starts a few of those printers on another one ([#145](https://github.com/h3ckman/SlicerKit/issues/145)). ([#144](https://github.com/h3ckman/SlicerKit/issues/144))
- **`ProfileLibrary.matchingPrinter(for:)` answers only when exactly one profile fits.** It's `nil` when several do, and `SlicingSession.Configuration.carried(to:)` throws `notFound` then; before, both took the first in the list. Offer `printers(vendor:model:)` when that happens, or every printer when that's empty. When the saved printer names no nozzle, it's the profile with 0.4 mm. A "2+" is no longer taken for a "2". ([#136](https://github.com/h3ckman/SlicerKit/pull/136))
- **Setting `brimWidth` prints a brim of that width**, whatever kind of brim the profile has, and 0 prints none. Before, a profile's kind of brim could win over the width. ([#136](https://github.com/h3ckman/SlicerKit/pull/136))
- **With SlicerKitOrca, `settings(for: .brimWidth)` on the settings schema returns two settings**, the kind of brim (`brim_type`) and its width (`brim_width`); before, only the width. If your app takes the first one for a label or limits, choose by `kind` instead: the width is the `.float`. ([#136](https://github.com/h3ckman/SlicerKit/pull/136))
- `processes(for:)` leaves out the OrcaSlicer print settings that were made for another printer. If your app saved one of those for a person, ask them to choose again. ([#138](https://github.com/h3ckman/SlicerKit/issues/138))
- When no filament has the same name, carrying one to another slicer goes by the material its profile lists; before, by the material in its name. A filled filament, such as one with carbon fiber, goes to one with the same filler first, then to a plain one. ([#147](https://github.com/h3ckman/SlicerKit/pull/147))
- The G-code check has limits of its own for the start code. An app that lowers `travelMargin` or `maximumCrossSection` should lower `startMargin` and `maximumStartCrossSection` too. ([#133](https://github.com/h3ckman/SlicerKit/issues/133))

### Added
- What a printer starts with: `defaultProcess(for:)` and `defaultFilament(for:material:)`, from the slicer's own profiles. Ask for `"PETG"` and you get a PETG that's meant for the printer, or `nil`. ([#136](https://github.com/h3ckman/SlicerKit/pull/136))
- Finding a printer your app saved: `matchingPrinter(vendor:model:nozzleDiameter:)` gives the one profile that fits, and `printers(vendor:model:)` every profile of a make and model. ([#136](https://github.com/h3ckman/SlicerKit/pull/136))
- `commonSettings(for:)` on an engine: the shared settings, such as layer height and supports, that a choice of profiles comes with, before anything is sliced. ([#136](https://github.com/h3ckman/SlicerKit/pull/136))
- What a printer is like, on `PrinterProfile`: the outline and center of its bed (`bedOutline`, `bedCenter`), how tall it prints (`printableHeight`), the pictures its screen shows (`thumbnails`), and what else its model is called (`otherModelNames`). `FilamentProfile.material` says what a filament is made of. Each is `nil`, or empty for the names, when the profiles don't say. ([#147](https://github.com/h3ckman/SlicerKit/pull/147))
- For people who build an engine: its catalog can give all of this, and the conformance kit checks it. The kit also checks that asking for a brim prints one and that a width of 0 prints none, and can leave out a check that one version of an engine is known to fail, with the reason in its report (`ConformanceSuite.Options.skippedChecks`). ([#136](https://github.com/h3ckman/SlicerKit/pull/136), [#147](https://github.com/h3ckman/SlicerKit/pull/147))

### Fixed
- The G-code check accepts the start code of most Prusa printers: a thick purge line and a wait beside the bed. The print itself is checked as strictly as before. ([#133](https://github.com/h3ckman/SlicerKit/issues/133))
- The first slice no longer hangs when `maximumThreadCount` is lower than the number of the device's cores. ([#142](https://github.com/h3ckman/SlicerKit/issues/142))
- `SlicerKitOrcaLicenses.notices()` names many more of the people whose code is in the engine: seven more notices, and more names and terms in fifteen others, among them Boost's, Eigen's and Expat's. An app that shows the list needs no change. ([#143](https://github.com/h3ckman/SlicerKit/issues/143))

## 0.6.0 (2026-12-25)

### Added
- `SlicerKitOrcaLicenses.notices()`: the licenses of OrcaSlicer, the projects it's built on and the code its engine carries, with full texts, offline. ([#117](https://github.com/h3ckman/SlicerKit/issues/117))

### Changed
- **GCodeKitUI's wgpu renderer comes from Sampo3D 0.11.0** (from 0.7.0): GCodeKitUI depends on sampo-3d's `Sampo3DRender` product at exactly 0.11.0, so an app that also draws with Sampo3D needs sampo-3d 0.11.0 too and still links one copy of the renderer. GCodeKitUI's API is unchanged. G-code previews now keep to a GPU memory cap on a real device (Metal's figure), and an app on iOS should call Sampo3D's `RenderContext.configureShared(processMemoryLimit:)` before its first preview, since iOS allows an app less than that. ([#130](https://github.com/h3ckman/SlicerKit/pull/130))

### Fixed
- Slices record the SlicerKit release that made them, not `0.1.0-dev`. ([#129](https://github.com/h3ckman/SlicerKit/issues/129))

### Under the hood
- A checked list of third-party licenses, `third-party.json`. ([#126](https://github.com/h3ckman/SlicerKit/pull/126))
- CI: an edit to a pull request runs only the release-note check, fast checks run in CI, and the Orca core watch runs daily. ([#124](https://github.com/h3ckman/SlicerKit/pull/124))
- Kit 1.5.0. ([#122](https://github.com/h3ckman/SlicerKit/pull/122))
- Kit 1.6.0. ([#125](https://github.com/h3ckman/SlicerKit/pull/125))
- Kit 1.6.1. ([#128](https://github.com/h3ckman/SlicerKit/pull/128))

## 0.5.0 (2026-12-22)

### Changed
- **GCodeKitUI's wgpu renderer comes from Sampo3D 0.7.0** (from 0.6.0): GCodeKitUI depends on sampo-3d's `Sampo3DRender` product at exactly 0.7.0, so an app that also draws with Sampo3D needs sampo-3d 0.7.0 too and still links one copy of the renderer. GCodeKitUI's API is unchanged. ([#118](https://github.com/h3ckman/SlicerKit/issues/118))

### Under the hood
- The weekly run deploys the documentation site again (DocC's file names with colons broke the hand-off between jobs). ([#111](https://github.com/h3ckman/SlicerKit/pull/111))
- The documentation site deploys from a job of its own again, so the weekly run publishes it. ([#114](https://github.com/h3ckman/SlicerKit/pull/114))
- The documentation site's deploy job runs whenever the site was built. ([#115](https://github.com/h3ckman/SlicerKit/pull/115))
- SlicerKit's Linux CI jobs run on the Swift 6.4.4 image, the same one Sampo3D uses. ([#116](https://github.com/h3ckman/SlicerKit/pull/116))

## 0.4.0 (2026-12-21)

### Changed
- **GCodeKitUI's wgpu renderer comes from Sampo3D 0.6.0** (from 0.4.0): GCodeKitUI depends on sampo-3d's `Sampo3DRender` product at exactly 0.6.0, so an app that also draws with Sampo3D needs sampo-3d 0.6.0 too and still links one copy of the renderer. GCodeKitUI's API is unchanged. ([#109](https://github.com/h3ckman/SlicerKit/issues/109))

### Under the hood
- Kit 1.4.0. ([#103](https://github.com/h3ckman/SlicerKit/pull/103))
- Kit 1.4.1. ([#104](https://github.com/h3ckman/SlicerKit/pull/104))
- CI is four workflows: Linux checks on pull requests, and Mac checks on demand, every Monday and in each release, which now tests on the Mac before it publishes. ([#106](https://github.com/h3ckman/SlicerKit/pull/106))

## 0.3.0 (2026-12-20)

### Added
- `ConformanceFixture.extended`: the standard fixtures plus a small figure (a mini), the twisted vase, a knurled cylinder and a thin wave spring, generated in code; `conformance-fixtures --extended` writes them as STL. ([#77](https://github.com/h3ckman/SlicerKit/issues/77))

### Changed
- **SlicerKitOrca slices with OrcaSlicer 2.5.4** (from 2.5.3), built from h3ckman/OrcaCore's `core-v2.5.4-r1`. Its slicing fixes include filaments with a 0 °C bed, chamber commands only for printers that can heat a chamber, extra bridge layers, and support enforcers on build plate only; the eight golden cases slice exactly as on 2.5.3. ([#82](https://github.com/h3ckman/SlicerKit/issues/82), [#97](https://github.com/h3ckman/SlicerKit/issues/97))
- **GCodeKitUI's wgpu renderer comes from Sampo3D 0.4.0** (ViewportKit's new name): GCodeKitUI depends on sampo-3d's `Sampo3DRender` product at exactly 0.4.0, an ordinary package dependency, instead of ViewportKit's at the release `viewportkit.lock.json` named. An app that also draws with Sampo3D links one copy of the renderer and no longer has to declare ViewportKit itself; it needs sampo-3d 0.4.0 too. GCodeKitUI's API is unchanged; its C module is now `Sampo3DRenderFFI`. ([#97](https://github.com/h3ckman/SlicerKit/issues/97))

### Under the hood
- The Orca engine's golden results are recorded in `engines/orca/Tests/Golden/baselines.json` and checked whenever the engine is tested; `baselines.sh --record` re-records them, and the Orca core watch leaves its PR for review when they move. ([#77](https://github.com/h3ckman/SlicerKit/issues/77))
- Our own engine (`engines/native`) builds with Rust 1.100.1 (from 1.85.1), read by CI from `rust-toolchain.toml`, with every dependency at its newest release: i_overlay 9.4 for wall offsets (from 4.1), sha2 0.11, proptest 1.12. Cross-sections now drop the points a flat face's triangles leave mid-side, so curved walls write about half as many moves for the same print. ([#97](https://github.com/h3ckman/SlicerKit/issues/97))
- `Package.swift` uses Swift tools 6.4 (from 6.1), and every macOS CI job runs on GitHub's `xcode-27` image with Xcode 27.2 (from `macos-26` and its default Xcode 26.6), as forge-ios builds; the Orca engine binary is built with it too. The docs workflow takes upload-pages-artifact 5.0.1. ([#97](https://github.com/h3ckman/SlicerKit/issues/97), [#99](https://github.com/h3ckman/SlicerKit/issues/99))

## 0.2.0 (2026-12-12)

### Breaking
- `SlicingSession.Error` gains the case `unprintable(_:)`: a `switch` over it with no `default` needs the new case. ([#66](https://github.com/h3ckman/SlicerKit/issues/66))

### Added
- When the engine can't slice a plate, SlicingSession.Error.unprintable says why, in which objects, and at what height, instead of a bare "Errors". ([#70](https://github.com/h3ckman/SlicerKit/pull/70))

### Fixed
- Models sent as in-memory meshes straight from an STL importer (no shared vertices) slice with OrcaSlicer instead of failing with an empty first layer. ([#70](https://github.com/h3ckman/SlicerKit/pull/70))

### Under the hood
- Each SlicerKit release carries its engine binary, and the tag's Package.swift names that release's own zip. ([#68](https://github.com/h3ckman/SlicerKit/pull/68))
- Engine ABI 1.1 adds last_error_json; engines built for 1.0 keep working. The conformance kit checks triangle-soup meshes and error documents. ([#70](https://github.com/h3ckman/SlicerKit/pull/70))

## 0.1.3 (2026-12-11)

### Changed
- **GCodeKitUI takes the wgpu renderer from ViewportKit's package** ([#63](https://github.com/h3ckman/SlicerKit/issues/63), ViewportKit VK-13):
  it depends on ViewportKit's `ViewportKitRender` product at the release `viewportkit.lock.json` names
  (0.2.0, and its patch releases) instead of declaring the binary itself, so an app that also draws
  with ViewportKit, like Thingforge's plate, links one copy and shares one GPU context.
  CI's parity runs still link the commit the lock pins, from `build/`.

## 0.1.2 (2026-12-11)

### Changed
- **One release per version, with the engine binary attached** ([#62](https://github.com/h3ckman/SlicerKit/issues/62)):
  from 0.1.3, `SlicerKitOrca`'s `OrcaEngineCore.xcframework.zip` is an asset of the SlicerKit
  release itself, and `engine.lock.json` names it there. The Release workflow rebuilds the engine
  only when its inputs changed (the binary revision counts those builds) and re-attaches it
  otherwise. Versions up to 0.1.2 keep pointing at the `engine-orca-2.5.3-r<n>` releases.

## 0.1.2 (2026-12-11)

### Changed
- **GCodePreview draws with ViewportKit's wgpu renderer by default** (SK-32, forge D-56): GCodeKitUI
  links `ViewportKitRenderFFI` from the ViewportKit 0.1.0 release that `viewportkit.lock.json` names.
  The Metal renderer stays as the fallback for builds or GPUs without wgpu, and for scenes wgpu
  refuses. `.gcodePreviewRenderer(.metal)` (SPI `Benchmarks`) still picks Metal.
- **The wgpu G-code renderer moved to ViewportKit** (forge D-55, D-56, [#52](https://github.com/h3ckman/SlicerKit/issues/52)):
  `gpu/` is gone. GCodeKitUI's wgpu path (`.gcodePreviewRenderer(.wgpu)`) draws with ViewportKit's
  renderer and its G-code layer, built from the ViewportKit commit in `viewportkit.lock.json`
  (`scripts/build-viewportkit-render.sh`, `build/ViewportKitRenderFFI.xcframework`). GCodeKit's move buffer follows ViewportKit's spec and is tested against its vectors.
- **GCodePreview draws at up to 120 Hz** on ProMotion screens: both renderers take their frames from
  a display link that asks for the display's full rate while something changes and pauses when
  idle. On iPhone the app needs `CADisableMinimumFrameDurationOnPhone` (the sample sets it). The
  sample's Preview Benchmark steps at the display's rate and reports frames a second and the
  display's maximum.

## 0.1.1 (2026-12-11)

### Fixed
- **GCodeKitUI:** the open legend shows every line type when the canvas has room and scrolls, with its indicator shown, only when it doesn't, so a phone no longer seems to cut off the last types (Brim). It ends above the move slider ([#51](https://github.com/h3ckman/SlicerKit/issues/51)).

### Changed
- **SlicerKitOrca, engine binary revision 4** (`engine-orca-2.5.3-r4`): the same OrcaSlicer 2.5.3
  engine, now built on the OrcaCore fork's published core (`core-v2.5.3-r2`) instead of a core
  built from source, so anyone can rebuild it in about a minute
  ([h3ckman/OrcaCore#3](https://github.com/h3ckman/OrcaCore/issues/3)).

## 0.1.0 (2026-12-11)

### Added
- **SlicerKit, the rest of the 0.1 API** ([#19](https://github.com/h3ckman/SlicerKit/issues/19)):
  - `SlicingEngine.settingsSchema` and `SettingsSchema` (groups, keys, kinds, limits, choices,
    modes, and the common setting each key maps to), from the engine's own option registry.
  - `CommonSetting` and `SettingValue`: `Configuration.common` sets the everyday settings in
    SlicerKit's words, and each engine's schema maps them to its own keys and choices.
  - Overrides are checked against the schema: unknown keys throw `.unknownSetting`, bad values
    `.invalidSetting(_:reason:)` with the reason; the engine's own validation errors do the same
    and its warnings arrive as `.warning` outputs (code `setting:<key>`).
  - `Configuration.carried(to:)` and `CarryReport`: the matching printer
    (`ProfileLibrary.matchingPrinter(for:)`), the nearest process and filament, the common
    settings, and the overrides left behind.
  - `SlicingSession.estimate()` and `Estimate`: triangles, instances, expected peak memory, and
    the memory the app can still use (`os_proc_available_memory()` on iOS).
  - Requests `.resolvedSettings` (`ResolvedSettings`, with a SHA-256) and `.preview` (a parsed
    `GCodeDocument`).
  - `Plate.Model` takes in-memory meshes (`Plate.Mesh`), transforms (`Plate.Transform`), and
    copies; `Configuration.thumbnails`.
  - `GCodeFile.thumbnails`, `GCodeFile.settingsHash`, and `Transferable` (with `UTType.gcode`)
    on Apple platforms.
  - Critical memory pressure cancels a running slice with `.insufficientMemory`; engine logs go
    to the unified log and each request and stage is a signpost interval (subsystem
    `SlicerKit`); errors have localized descriptions and recovery suggestions, and stages a
    `localizedName` (`Localizable.xcstrings`); a privacy manifest.
  - Errors `.unsupportedSetting(_:)`; plates and configurations the engine can't handle (a
    model format, meshes, thumbnails) are refused when the session is created.
- **SlicerKitOrca:** the settings schema from Orca's option registry (every option with its
  type, unit, default, limits, choices, labels, and mode) with the common-setting mapping
  (supports as `enable_support` + `support_type`, temperatures for every bed plate and the
  first layer), `validate_config`, and `job_estimate` (capability `estimate`); the conformance
  kit runs in its tests. Needs engine binary revision 2.
- **SlicerKitOrca: OBJ and 3MF files, and thumbnails** ([#44](https://github.com/h3ckman/SlicerKit/issues/44)):
  capabilities `input:obj`, `input:3mf`, and `thumbnails`. The engine draws the thumbnails
  itself (a three-quarter view in the filament's color, on a transparent background), since
  the desktop's OpenGL renderer isn't there on a phone. Each object in a 3MF is placed like a
  model of its own. Needs engine binary revision 3.
- **SlicerKitOrca's engine is smaller in an app:** it ships without its local symbols (about
  5.5 MB less per slice), and the XCFramework carries a dSYM for each slice, so crash reports
  still symbolicate. The download stays about the same size, since the dSYMs are in it.
- **Conformance kit:** `jobs.objInput`, `jobs.threeMFInput` (each slices like the same STL), and
  `jobs.thumbnails` (the sizes asked for, as PNGs), for engines that claim those capabilities.
  SKTestEngine claims them: it counts an OBJ's faces and a stored 3MF's triangles, and writes
  blank PNG thumbnails.
- **Golden tests:** `GoldenComparison` and `GCodeStatistics` in SlicerKitConformance compare an
  engine's G-code with its desktop slicer's (layers, height, footprint, filament in total and by
  feature, the time estimate, and the config block), independent of where each placed the model.
  `swift run conformance-fixtures <folder>` writes the fixtures as STL files.
  `orca-golden.yml` checks SlicerKitOrca against the desktop OrcaSlicer of the same release.
- **ABI:** a settings schema's enum choices may say which common value they mean (`common`).
- **SKTestEngine** implements the whole ABI: a settings schema, built-in and folder profiles,
  resolution, validation, meshes, transforms, copies, and estimates.
- **GCodeKitUI** (Apple platforms): `GCodePreview`, a Metal-drawn 3D preview of a
  `GCodeDocument`. Extrusions are drawn as beads at their real width and height. Coloring is by
  line type, speed, fan, layer height, line width, volumetric flow, or tool, through
  `GCodePreview.Options` and `GCodePreview.Coloring`. The built-in controls are a layer range
  slider, a move slider with a tool marker, a legend that hides line types, and a view menu.
  Gestures, pointer, and keyboard follow Forge's 3D canvas, and VoiceOver reads a summary of
  the visible layers.
  - Optional bindings for layers, move, options, and camera (`GCodePreview.Camera`).
  - `gcodePreviewPalette(_:)` and `gcodePreviewControls(_:)`.
  - `GCodeDocument.Feature.localizedName`.
  ([#13](https://github.com/h3ckman/SlicerKit/issues/13))
- **GCodeKit:**
  - `GCodeGuard` checks a G-code file before it's sent to a printer, from any slicer:
    `check(contentsOf:)` (streaming, cancellable), `check(data:)`, and `check(string:)` return a
    `Report` of `Issue`s, each with a `Rule` (stable identifiers such as `inside_bed` and
    `heats_before_extruding`), a `Severity` (a failure blocks sending), the line, layer,
    position, limit, and value. `GCodeGuard.Configuration` describes the machine and material;
    values left `nil` come from the file's metadata (`init(metadata:)`).
    ([#20](https://github.com/h3ckman/SlicerKit/issues/20))
  - `Metadata.printableHeight`, from `printable_height` or `max_print_height`.
  - A DocC catalog with the article *Checking G-code before printing*.
  - `GCodeDocument.Feature`: line types from OrcaSlicer, Bambu Studio, PrusaSlicer, and Cura,
    mapped onto one set.
  - Moves gain `feature`, `width`, `height`, `fanSpeed`, `tool`, `line`, and `length`.
  - `GCodeDocument.moves`, `Layer.moveRange`, and `GCodeDocument.init(data:)`.
  - `Metadata.filamentDiameter`, `nozzleDiameter`, `bedShape`, and `filamentColors`.
  - Layers follow the slicer's layer markers (`;LAYER_CHANGE`, `; CHANGE_LAYER`, `;LAYER:`).
  - Arcs (`G2`/`G3`) are split into short moves, and inch units (`G20`) are read.
  - `G92` offsets are undone, so moves are where the nozzle really goes.
- **Documentation:** DocC catalogs for SlicerKit (Getting Started, choosing an engine, profiles,
  common settings, previewing G-code, memory, background slicing, and an updates page),
  GCodeKit, and SlicerKitConformance (testing an engine), published with GCodeKitUI's to
  GitHub Pages by `docs.yml` ([#21](https://github.com/h3ckman/SlicerKit/issues/21)).
- **SlicerKitOrca documentation:** a DocC catalog with the article *Slicing with OrcaSlicer*
  (platforms, profiles, common settings and Orca keys, placement, memory, what's left out),
  published with the others ([#21](https://github.com/h3ckman/SlicerKit/issues/21)).
- The sample project *Slicing models on iPhone and iPad* (`Examples/SlicingModels`), with a
  preview benchmark screen.
- The sample slices ([#21](https://github.com/h3ckman/SlicerKit/issues/21)): import a model
  (or use the bundled one), check the engine's availability and descriptor, pick printer,
  process, and filament with infill and supports as common settings, see the estimate, slice
  with stage progress and Cancel, then the print time, filament, layers, warnings, and
  provenance, with Preview and Share. It links SlicerKit, SlicerKitOrca, and GCodeKitUI.
- **Our own engine, N0** (`engines/native`, AGPL-3.0 or commercial, not a product yet): a Rust
  library, CLI and `sk_engine.h` library (`sk_native_engine`) slicing walls-only and spiral vase
  plates for Klipper and Marlin ([#7](https://github.com/h3ckman/SlicerKit/issues/7)).
- **G-code renderer on wgpu** (`gpu/`, forge D-53, [#40](https://github.com/h3ckman/SlicerKit/issues/40)):
  `sk-gcode-render`, a Rust crate drawing what GCodeKitUI's Metal renderer draws from the same
  28 bytes a move, on Metal, Vulkan and WebGPU; a C ABI (`sk_gcode_render.h`) for Apple and
  Android and a wasm-bindgen API for the web. GCodeKitUI uses it with
  `.gcodePreviewRenderer(.wgpu)` (SPI `Benchmarks`, with `GCodePreview.Renderer`) when the
  package has `SKGCodeRender.xcframework`; Metal stays the default. The sample's preview
  benchmark measures both renderers, and the scoreboard shows their numbers.
- `ExternalEngineTests`: SlicerKit's Swift API slices with any engine library named in the
  environment (skipped otherwise), so an engine's CI can prove SlicerKit drives it.

### Fixed
- GCodeKit: `G90` no longer turns off relative extrusion (`M83`); E is relative under `G91` or
  `M83`, as Klipper and Marlin read it.

### Changed (breaking)
- `Plate.Model.url` is optional (a model may be a mesh); its geometry is `source`.
- `GCodeFile` gains `settingsHash` and `thumbnails` in its initializer.
- `SettingKey` moved to `Settings.swift` and is `Codable`.
- GCodeKit parses bytes and streams files in 1 MB chunks: a 1.3-million-move plate parses in
  about 0.2 s on an M-series Mac and takes about 40 bytes per move, where it used to take over
  120. `init(contentsOf:)` throws `CancellationError` when its task is cancelled.
- `GCodeDocument.Move` positions, extrusion, and feed rate are `Float` (`SIMD3<Float>`), not
  `Double`.
- `Layer.moves` is a `GCodeDocument.Moves` collection, indexed from zero like an array, rather
  than an `Array`.
- `GCodeDocument.layers` is read-only.

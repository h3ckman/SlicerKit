# Engine builds and releases in CI

SlicerKitOrca's engine binary is built by the same script locally and in CI (`engines/orca/scripts/build-engine.sh`, `orca-build-notes.md`), from the OrcaSlicer fork commit pinned in `engines/orca/engine.lock.json`. Engine workflows run with `working-directory: engines/orca`, trigger only on changes there or in `abi/`, and name releases `engine-orca-<version>-r<n>`. People decide what ships (SK-16): CI builds, tests and drafts; a person publishes.

## From a change to an app
```
fork change (h3ckman/OrcaCore, core/<tag>)
  → tag core-v2.5.3-rN           the fork's Core workflow publishes OrcaCore archives (per platform)
  → release watch (daily)        PR pointing engine.lock.json at the new core
engine change (shim, Orca core, Orca version)
  → Engine build, release=true   draft release engine-orca-2.5.3-rN + PR updating engine.lock.json
  → a person publishes the draft and merges the PR
  → Release workflow             tags SlicerKit X.Y.Z (checks the engine release is published and matches)
  → apps (Forge)                 follow SlicerKit versions only: an update PR, then their own CI
```
`Package.swift` reads the engine binary's URL and checksum from `engine.lock.json`, so a tagged SlicerKit version always names one published binary, and an app never builds C++.

**More platforms (Forge D-40):** the same chain per platform. The fork's `core.yml` gains a matrix row per platform (macOS, then Android and WebAssembly right after G1, [h3ckman/OrcaCore#5](https://github.com/h3ckman/OrcaCore/issues/5)); SlicerKit's engine workflow gets a job per platform that packages the shim and core and publishes where that platform's developers look: SwiftPM (Apple), Maven Central (an AAR, M4), npm (WebAssembly, M4). The fork publishes only raw cores; registries are SlicerKit's (`engines.md` › *Who publishes what*). Publishing to Maven Central and npm needs their accounts and signing set up by Alex first.

## Workflows
### `orca-engine-build.yml`: build, test, and draft a release
Runs on pull requests that touch `engines/orca/` or `abi/`, and on demand (input `release`).

**`lock`** (pull requests only; seconds, on Linux) recomputes `scripts/ci/inputs-hash.sh` and fails when it no longer matches `engine.lock.json`'s `binary.inputs_hash`: the engine's inputs changed, but SlicerKit still points at the old binary. Fix it by running the workflow with `release=true` on that branch and merging the PR it opens (or undo the change). Skipped until the first engine release exists.

1. **`slice` (matrix: `ios`, `ios-simulator`)** on a GitHub-hosted macOS runner: `build-engine.sh --slice <slice>`, which downloads the Orca core release `engine.lock.json` names (before one exists, it builds the core from the locked fork commit, slowly), builds the framework, and uploads it.
2. **`package`** creates the XCFramework, zip and checksum, then runs the Swift tests on an iOS Simulator; `Package.swift` picks up the new binary, so `SlicerKitOrcaTests` slice with it.
3. **`release`** (only with `release=true`) creates a **draft** GitHub release with the zip and checksum, and opens a PR that points `engine.lock.json` at it (revision, URL, checksum, inputs hash).

### `release.yml`: tag a SlicerKit version
Started by hand with a version (`0.1.0`). It refuses an existing tag, checks that every engine release a lock file names is published and that its zip matches the recorded checksum, then tags the commit and creates the GitHub release. The notes come from the **Release note** in each pull request merged since the last version (forge D-57, `tools/release/notes.py` in forge), grouped as New, Improved, Fixed and Under the hood, with an optional hand-written `intro`; GitHub's generated notes (grouped by `.github/release.yml`) are only the fallback for a first version.

**Before running it**, add the version's entry to `CHANGELOG.md` in the release PR: `python3 ../forge/tools/release/notes.py assemble SlicerKit <last version> main --version <X.Y.Z> --write-changelog CHANGELOG.md --format changelog` turns a hand-written `## Unreleased` section into the version's entry, or writes one from the pull requests' notes.

### `pr-release-note.yml`: the release note in every pull request
forge's reusable check (D-57), required on `main`: the PR description's `release-note` block holds one line per change (`New:`, `Improved:`, `Fixed:` or `Under the hood:`) or `none`, and the PR gets the matching `note:` label. Pull requests opened by `orca-release-watch.yml` and `orca-engine-build.yml` write their own note and post the check's status, since the built-in token starts no workflows.

### `orca-release-watch.yml`: notice new OrcaSlicer releases and Orca core releases
GitHub Actions can't trigger on releases in another repository, so a scheduled job polls once a day.
- **`check`** (`scripts/ci/latest-upstream-release.sh`): for a newer stable OrcaSlicer release it opens an issue: rebase the fork's commits onto the new tag as `core/<tag>`, move `engine.lock.json` to it, build, then release as above. The issue lists the dependency recipes Orca changed.
- **`core`**: for a newer `core-v<version>-r<n>` release in the fork, it opens a PR that sets `fork.commit` and `fork.core` (release, archive URLs, SHA-256s). Run the Engine build with `release=true` on that branch.

### In the fork: `core.yml`
Pushing a tag `core-v<version>-r<n>` on a `core/<tag>` branch builds Orca's core for every platform and slice in its matrix (iOS device and simulator so far; macOS, Android and WebAssembly next) with `build_core.sh -P <platform> -a` and publishes one release with an archive per slice, `OrcaCore-<version>-<platform>-<slice>.tar.xz`, and their SHA-256s. The tag carries the workflow file, which a manual start couldn't (it would need the file on the fork's `main`). Orca's own workflows are disabled in the fork.

**Dependency cache (h3ckman/OrcaCore#6):** each slice's dependencies (most of its hour) are cached as an installed prefix with their licences, keyed on `deps/`, `build_core.sh`, the runner image and the Xcode version. GitHub lets a tag restore only caches saved on the default branch, so pushes to `core/**` (and a weekly run, and manual runs) build, check and save without publishing, and tags restore, build the core and publish. A tag run after a warm cache takes the core's build time, not the hour. One slice failing doesn't cancel the others; re-run only the failed job (finished slices keep their artifacts).

### `scoreboard.yml`: the scoreboard's data (Forge D-41)
Every run of the conformance kit leaves one JSON report (`ConformanceReport`, written where `SLICERKIT_RESULTS` points). On pushes to main that touch the core, this workflow runs the kit against the test engine on Linux and macOS; after an Engine build on main or for a release, it takes that build's `scoreboard-results` artifact (the engine's report from the simulator tests). The **record** job commits the reports to the `scoreboard-data` branch (`results/`, one file per run, CC BY 4.0), then starts the Documentation workflow, which builds the page with `scripts/scoreboard/build.py`: `index.html` plus `results.json`, `fixtures.csv` and `checks.csv` for SQLite or DuckDB. The builder also reads the native engine's bench runs (one model per file), so native and Orca line up on the same fixtures. Only `record` can write, and only to that branch.

### `orca-golden.yml`: the engine against the desktop app
OrcaSlicer on the device must slice like the desktop OrcaSlicer of the same release (SK-09). Three jobs: Linux writes the conformance fixtures as STL files (`swift run conformance-fixtures`); Linux runs the desktop release's AppImage (pinned with its SHA-256 in `engines/orca/scripts/golden/desktop.json`, which must name the release `engine.lock.json` builds) to slice them with the Ender-3 Pro profiles (`desktop-slice.sh`); the iOS Simulator slices them with the engine binary the lock names, and `OrcaGoldenTests` compares each pair with `GoldenComparison` (layers, height, footprint, filament in total and by feature, Orca's time estimate, and every setting both write in the G-code's config block; settings only one side writes are listed, not failed). Runs when the lock or the golden code changes, and by hand. Artifacts: the desktop G-code and `golden-orcaslicer.json` with every comparison.

### `gpu.yml`: GCodeKitUI's wgpu path against Metal
Runs on changes to GCodeKitUI and its tests, `Package.swift`, `viewportkit.lock.json` and `scripts/build-viewportkit-render.sh`. One macOS job: checks out ViewportKit at the commit the lock pins (other jobs take the release the lock names, as ViewportKit's package); checks that `Tests/GCodeKitUITests/Fixtures/viewportkit-gcode-moves.json` is ViewportKit's `spec/gcode/moves.json`; builds ViewportKit's renderer XCFramework; runs GCodeKitUITests with both renderers (parity snapshots), the preview benchmark for both (16 minis, results in the step summary and on the scoreboard, artifact `scoreboard-results`), and builds the sample with the wgpu renderer. The renderer's own Rust tests and fuzzing are ViewportKit's CI; its Android and web builds return there with forge D-56 steps 6 and 7.

### `core.yml`: the Swift package
Linux, and macOS plus an iOS Simulator build (arm64 only: engine binaries have no Intel simulator slice).

## Documentation
`docs.yml` builds the DocC documentation of `SlicerKit`, `GCodeKit`, `GCodeKitUI` and `SlicerKitConformance` and publishes it as one GitHub Pages site, `https://h3ckman.github.io/SlicerKit/`. It runs on pushes to `main` that touch `Sources/`, `.github/pages/` or the workflow, and on demand.
- **`build`** (macOS, `CORE_RUNNER` and `XCODE_VERSION` as in `core.yml`): `xcodebuild docbuild` per module for a generic iOS destination, then `docc process-archive transform-for-static-hosting` into `site/<module>` (lowercased) with the hosting base path `SlicerKit/<module>`. `.github/pages/index.html` becomes the site's root page, linking the four modules and `scoreboard/`. It uploads `site/` with `actions/upload-pages-artifact`.
- **`deploy`** (Linux) publishes it with `actions/deploy-pages`; it's the only job with `pages: write` and `id-token: write`. `concurrency: pages` keeps one deployment at a time.

Each deployment replaces the whole site, so anything else on it (the scoreboard) is built in the same workflow. Build the documentation locally with `xcodebuild docbuild -scheme <module> -destination 'generic/platform=iOS'`; the catalogs are `Sources/<module>/<module>.docc`.

## One-time setup
- **Settings › Actions › General › Workflow permissions:** turn on *Allow GitHub Actions to create and approve pull requests*. The `release` job opens its PR with `GITHUB_TOKEN`.
- **Settings › Pages › Build and deployment › Source:** *GitHub Actions*, for `docs.yml`.
- **Repository variables (optional):** `CORE_RUNNER` (runner image) and `XCODE_VERSION` (which installed Xcode to select).
- **Executable scripts:** commit `scripts/**/*.sh` with the executable bit (`git ls-files -s scripts` shows `100755`). The workflows call them with `bash`, so CI works either way.
- **The fork is public**, so the engine build checks it out without a token.

## Fitting GitHub's limits
| Limit (public repo, standard runner) | Value | How we fit |
|---|---|---|
| Price | Free and unlimited | Standard runners only; no larger runners |
| macOS arm64 runner | 3 cores (M1), 7 GB RAM, 14 GB disk | One slice per job; delete build trees after install if disk runs short |
| Job time | 6 hours | Slices build in parallel jobs; dependencies cached; a cold build is the worst case (about 10 min per slice on an M-series Mac, longer on 3 cores) |
| Concurrent macOS jobs (Free plan) | 5 | Two slice jobs at a time |
| Cache | 10 GB per repo free; entries unused for 7 days are evicted | Nothing to cache: the engine build downloads the fork's prebuilt core |
| Scheduled workflows | Disabled after 60 days without repository activity | GitHub emails before; re-enable in the Actions tab. If it becomes a nuisance, use Renovate's GitHub-releases datasource to open the bump PR instead |
| PRs opened with `GITHUB_TOKEN` | Their CI runs wait for approval | Fine: the candidate was already built and tested in the same run |

Runner image: `macos-26` by default; the `CORE_RUNNER` repository variable switches images (GitHub lists an `xcode-27` image in public preview). The `XCODE_VERSION` variable selects an installed Xcode. Build with the same Xcode major version as the apps that link the binary.

## Security
- **No self-hosted runners.** In a public repository, anyone's pull request could run code on that machine. Alex's Mac is for local builds, not a CI runner.
- Third-party actions are pinned by commit SHA (with the version in a comment); each job asks for the least `permissions` it needs; only the `release` job can write.
- Fork pull requests get no secrets. A signing identity, when there is one, lives in a protected environment that requires Alex's approval.

## What stays human
- Rebasing the fork's commits onto a new OrcaSlicer release, fixing the shim when Orca's API changes, and tagging an Orca core release.
- Publishing a draft engine release, merging its PR, and tagging a SlicerKit version.
- Merging an app's update PR.

## Sources
- [GitHub-hosted runners: specifications and free use in public repositories](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)
- [Actions limits (job time, concurrency)](https://docs.github.com/en/actions/reference/limits) · [Billing](https://docs.github.com/en/actions/reference/usage-limits-billing-and-administration)
- [Dependency caching limits and eviction](https://github.blog/changelog/2025-11-20-github-actions-cache-size-can-now-exceed-10-gb-per-repository/)
- [Scheduled workflows disabled after 60 days](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)
- [Allowing Actions to create pull requests](https://github.blog/changelog/2022-05-03-github-actions-prevent-github-actions-from-creating-and-approving-pull-requests/)
- [Triggering a workflow from a workflow (GITHUB_TOKEN rules)](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)

### `native-engine.yml`: our own engine
Runs on pull requests and pushes that touch `engines/native/`, `abi/`, or `Tests/SlicerKitTests/ExternalEngineTests.swift`; weekly and on demand for fuzzing. **Linux:** `cargo fmt`, `clippy -D warnings`, the tests, and the coverage gates (`engines/native/scripts/coverage.sh`: 100% of lines in the G-code writer and the checks, 95% overall). **macOS:** the C smoke test against `abi/sk_engine.h` (layout and a single exported symbol), SlicerKit's Swift API driving the library (`ExternalEngineTests`), and benchmarks of the shared fixtures uploaded as the `scoreboard-results` artifact. **Fuzzing** (nightly Rust, `cargo-fuzz`): two minutes per target. Toolchain: Rust 1.85.1 (`engines/native/rust-toolchain.toml`).

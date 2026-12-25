# Engine builds and releases in CI

SlicerKitOrca's engine binary is built by the same script locally and in CI (`engines/orca/scripts/build-engine.sh`, `engines/orca-build-notes.md`), from the OrcaSlicer fork commit pinned in `engines/orca/engine.lock.json`, and attached to the SlicerKit release that ships it (SK-05). People decide what ships (SK-16): a person starts the Release workflow; CI builds, tests, checks and publishes.

## The four workflows
Mac CI runs for releases, weekly and on demand, never on a pull request or a push (forge D-70). `.github/workflows/` holds four files, and a new job goes into one of them, never into a new file:

| File | Runs on | Holds |
|---|---|---|
| `ci.yml` | Linux; pull requests and pushes to `main`; a title or description edit runs only `release-note`, a change of target branch runs everything | `release-note` (required as `release-note / check`), the repo check's fast checks (docs, kit, secrets, JSON, shell, workflows, Python, with pinned tools), and, for the paths a pull request touches, the core on Linux, the native engine's tests and coverage, and the golden tests' Linux half |
| `apple.yml` | macOS (plus the Linux jobs they need); dispatch on any branch, and called by `weekly.yml` and `release.yml` | every Mac job: `core`, `gpu`, `native`, `golden`, the engine build, the DocC site; and, on `main` with `pages`, the scoreboard's `record` and the Pages deployment |
| `release.yml` | Linux, calling `apple.yml`; dispatch | a SlicerKit version: every Mac test and the engine build when its inputs changed, then publish, then Pages and the scoreboard |
| `weekly.yml` | Linux, calling `apple.yml`; Mondays, daily, dispatch | the kit's weekly maintenance run, `apple.yml` in full on `main`, the native engine's fuzzing, and the Orca release watch |

## Running the Mac checks
A pull request runs only Linux checks. Before marking one ready, run on the Mac the Apple checks the change touches and list each command, pass or fail, and the Xcode version in the pull request's body (no logs):
- **The core:** `swift test`, and `xcodebuild test -scheme SlicerKit-Package -destination 'platform=iOS Simulator,name=<iPhone>' ARCHS=arm64`.
- **The Orca engine** (`engines/orca/`, `abi/`): `engines/orca/scripts/build-engine.sh`, then the simulator tests above, which run `SlicerKitOrcaTests` against the new binary.
- **GCodeKitUI's wgpu path:** `scripts/build-sampo3d-render.sh`, then `swift test --filter GCodeKitUITests`.
- **The native engine on macOS:** `engines/native/scripts/abi-smoke.sh`, then `ExternalEngineTests` (`engines/native/README.md`).
- **DocC:** `xcodebuild docbuild -scheme <module> -destination 'generic/platform=iOS'`.

When the Mac can't run them (no build slot, under 20 GB free), and for any change to CI or the release path, dispatch `apple.yml` on the branch instead: `gh workflow run apple.yml --ref <branch>` runs `core`, `gpu`, `native` and `golden`; `-f core=false` and the like leave one out; `-f engine=true` adds the engine build (up to six hours); `-f pages=true` adds the DocC site. Dependabot's bump pull requests get one such dispatch before they merge. A dispatch cancels an older one on the same branch; runs called by `weekly.yml` or `release.yml` are never cancelled.

## From a change to an app
```
fork change (h3ckman/OrcaCore, core/<tag>)
  → tag core-v<version>-rN       the fork's Core workflow publishes OrcaCore archives (per platform)
  → release watch (daily)        PR pointing engine.lock.json at the new core; builds and tests
                                 the engine on it and merges when that passes and the golden
                                 baselines haven't moved (else leaves it for review)
engine change (shim, Orca core, Orca version)
  → its PR                       built and tested on the Mac (or a dispatched apple.yml with
                                 engine=true) before "ready"; merge
  → Release workflow (a person)  SlicerKit X.Y.Z: rebuilds the engine if its inputs changed (or reuses
                                 the binary), commits engine.lock.json naming this release's zip,
                                 checks the uploaded zip against it, publishes, which tags that commit
  → apps (Forge)                 follow SlicerKit versions only: an update PR, then their own CI
```
`Package.swift` reads the engine binary's URL and checksum from `engine.lock.json`, so a tagged SlicerKit version always names the binary attached to its own release, and an app never builds C++. Versions up to 0.1.2 point at the older `engine-orca-2.5.3-r<n>` releases, which stay published.

**More platforms (Forge D-40):** the same chain per platform. The fork's `core.yml` gains a matrix row per platform (macOS, then Android and WebAssembly right after G1, [h3ckman/OrcaCore#5](https://github.com/h3ckman/OrcaCore/issues/5)); SlicerKit's engine build (`apple.yml`) gets a job per platform that packages the shim and core and publishes where that platform's developers look: SwiftPM (Apple), Maven Central (an AAR, M4), npm (WebAssembly, M4). The fork publishes only raw cores; registries are SlicerKit's (`engines.md` › *Who publishes what*). Publishing to Maven Central and npm needs their accounts and signing set up by Alex first.

## Workflows
### `apple.yml` › `engine-slice`, `engine`: build and test the engine
Run on dispatch with `-f engine=true`, from the Release workflow (input `revision`, the binary revision to build in) when the engine's inputs changed, and from the release watch on its pull request's branch (inputs `ref` and `record-baselines`). Never in the weekly test run: a cold slice can take up to six hours.

1. **`engine-slice` (matrix: `ios`, `ios-simulator`)** on a GitHub-hosted macOS runner: `build-engine.sh --slice <slice>`, which downloads the Orca core release `engine.lock.json` names (before one exists, it builds the core from the locked fork commit, slowly), builds the framework, and uploads it.
2. **`engine`** creates the XCFramework, zip and checksum, then runs the Swift tests on an iOS Simulator (the two tests that time `cancel()` against its 500 ms contract run on their own afterwards, so the other suites' load doesn't count against them); `Package.swift` picks up the new binary, so `SlicerKitOrcaTests` slice with it, the recorded golden baselines included (`engines/orca/Tests/Golden/README.md`). The `baselines` artifact holds the measured baselines and what moved; input `record-baselines` (the release watch sets it) records them instead of failing, and the output `baselines-moved` says whether they moved beyond their tolerances. The engine's conformance report is artifact `scoreboard-results-orca`, and the binary `OrcaEngineCore.xcframework`.

### `release.yml`: publish a SlicerKit version
Started by hand on `main` with a version (`0.1.0`); it refuses an existing tag or release. One release per version carries the engine binaries:
1. **`prepare`** compares `engines/orca/scripts/ci/inputs-hash.sh` with `engine.lock.json`'s `binary.inputs_hash`. Equal: the engine is reused. Different (or input `rebuild_engine`, for a new Xcode, say): the engine is built with the next `binary.revision`, which the engine reports in its identity.
2. **`apple`** calls `apple.yml` (forge D-70: a release tests before it publishes): `core`, `gpu`, `native` and `golden`, and the engine build when `prepare` said so. That takes about an hour even when the engine is reused (about ten minutes before kit 1.4), and a cold engine build up to six.
3. **`publish`** takes the new zip or downloads the current one (checking its checksum), points `engine.lock.json` at `releases/download/<version>/OrcaEngineCore.xcframework.zip` (`binary.release` is the version; revision, checksum and inputs hash with it), writes the version into the source (`scripts/release-version.sh`; every slice records it as `SlicerKitInfo.version`), commits both as *SlicerKit X.Y.Z*, stops if the commit's source names another version, pushes the commit as a `release/<version>` branch, drafts the release on that commit with the zip and notes, downloads the uploaded zip and checks it against the committed lock, then publishes, which creates the tag. The commit then goes to `main` with the `release-note / check` status (main requires it, and the built-in token's push starts no workflows); if `main` moved meanwhile, a PR brings it there instead.
4. **`pages`**, once `publish` succeeded, calls `apple.yml` again with `pages` alone: the DocC site, the scoreboard (`record` reads the reports step 2's tests uploaded, since artifacts belong to the whole run) and the Pages deployment. So nothing is deployed for a release that failed, and a failed deployment leaves the release published; re-run the job.

Input **`dry_run`** does steps 1 to 3, from any branch, then deletes the draft and the branch: nothing is published, recorded or deployed. Prove a change to the release path with it (on 2026-12-11 both the reuse and the rebuild paths ran this way for 0.1.3, [#62](https://github.com/h3ckman/SlicerKit/issues/62)).

The notes come from the **Release note** in each pull request merged since the last version (forge D-57, `tools/release/notes.py` in forge), grouped as New, Improved, Fixed and Under the hood, with an optional hand-written `intro`.

**Before running it**, add the version's entry to `CHANGELOG.md` in the release PR: `python3 ../forge/tools/release/notes.py assemble SlicerKit <last version> main --version <X.Y.Z> --write-changelog CHANGELOG.md --format changelog` turns a hand-written `## Unreleased` section into the version's entry, or writes one from the pull requests' notes.

### `ci.yml` › `release-note`: the release note in every pull request
forge's reusable check (D-57), required on `main` as `release-note / check`: the PR description's `release-note` block holds one line per change (`New:`, `Improved:`, `Fixed:` or `Under the hood:`) or `none`, and the PR gets the matching `note:` label. Pull requests opened by the release watch and the Release workflow write their own note and post the check's status, since the built-in token starts no workflows.

### `weekly.yml` › `orca-*`: notice new OrcaSlicer releases and Orca core releases
GitHub Actions can't trigger on releases in another repository, so the release watch polls, on its own schedules in `weekly.yml`: for Orca cores and OrcaSlicer releases once a day (09:17 UTC), so a new core waits up to a day for its pull request. `gh workflow run weekly.yml --ref main -f watch-only=true` runs it on demand, alone.
- **`orca-release`** (`scripts/ci/latest-upstream-release.sh`): for a newer stable OrcaSlicer release it opens an issue: rebase the fork's commits onto the new tag as `core/<tag>`, move `engine.lock.json` to it, build, then release as above. The issue lists the dependency recipes Orca changed.
- **`orca-core`**: for a newer `core-v<version>-r<n>` release in the fork, it opens a PR that sets `fork.commit` and `fork.core` (release, archive URLs, SHA-256s; `macos` too when the release has a macOS archive, which the engine doesn't build yet).
- **`orca-engine`** calls `apple.yml`'s engine build alone on that PR's branch (its `ref` input, with `record-baselines`), since a PR the built-in token opens starts no workflows; **`orca-merge`** merges the PR when it passes and the golden baselines haven't moved beyond their tolerances. When they have, **`orca-review`** commits the re-recorded `engines/orca/Tests/Golden/baselines.json` to the PR, appends the changes to its description, and leaves it open for a person (the run warns). A failed build leaves the PR open and the run red. The next release builds the engine on the merged core.

### In the fork: `core.yml`
Pushing a tag `core-v<version>-r<n>` on a `core/<tag>` branch builds Orca's core for every platform and slice in its matrix (iOS device and simulator so far; macOS, Android and WebAssembly next) with `build_core.sh -P <platform> -a` and publishes one release with an archive per slice, `OrcaCore-<version>-<platform>-<slice>.tar.xz`, and their SHA-256s. The tag carries the workflow file, which a manual start couldn't (it would need the file on the fork's `main`). Orca's own workflows are disabled in the fork.

**Dependency cache (h3ckman/OrcaCore#6):** each slice's dependencies (most of its hour) are cached as an installed prefix with their licences, keyed on `deps/`, `build_core.sh`, the runner image and the Xcode version. GitHub lets a tag restore only caches saved on the default branch, so pushes to `core/**` (and a weekly run, and manual runs) build, check and save without publishing, and tags restore, build the core and publish. A tag run after a warm cache takes the core's build time, not the hour. One slice failing doesn't cancel the others; re-run only the failed job (finished slices keep their artifacts).

### `apple.yml` › `record`: the scoreboard's data (Forge D-41)
Every run of the conformance kit leaves one JSON report (`ConformanceReport`, written where `SLICERKIT_RESULTS` points). In an `apple.yml` run with `pages` on `main` (the weekly run, a release, or `gh workflow run apple.yml --ref main -f pages=true`), the test jobs upload theirs as `scoreboard-results-*` artifacts: `macos` (the test engine, from `core`'s `swift test`), `linux` (the test engine, from `conformance-linux`), `gpu` (the preview benchmarks), `native` (the native engine's benchmarks) and `orca` (the engine's report from its simulator tests, when the run builds the engine). **`record`** reads them all from the same run and commits them to the `scoreboard-data` branch (`results/`, one file per report, CC BY 4.0), only when no test job failed or was cancelled. Then **`pages`** builds the page with `scripts/scoreboard/build.py`: `index.html` plus `results.json`, `fixtures.csv` and `checks.csv` for SQLite or DuckDB. The builder also reads the native engine's bench runs (one model per file), so native and Orca line up on the same fixtures. Only `record` can write to the repository, and only to that branch.

### `apple.yml` › `golden`: the engine against the desktop app
OrcaSlicer on the device must slice like the desktop OrcaSlicer of the same release (SK-09), and like it did when the results were last recorded. The golden cases, their profiles and the recorded results are in `engines/orca/Tests/Golden/baselines.json` ([its README](../engines/orca/Tests/Golden/README.md)): the standard four fixtures, a 0.12 mm mini, a spiral vase sent as a triangle soup, a knurled cylinder and a thin TPU wave spring, all generated in code. Three jobs: Linux writes the models as STL files (`swift run conformance-fixtures --extended`); Linux runs the desktop release's AppImage (pinned with its SHA-256 in `engines/orca/scripts/golden/desktop.json`, which must name the release `engine.lock.json` builds) to slice each case with its Ender-3 Pro profiles and overrides (`desktop-slice.sh`); the iOS Simulator slices them with the engine binary the lock names, and `OrcaGoldenTests` compares each pair with `GoldenComparison` (layers, height, footprint, filament in total and by feature, Orca's time estimate, and every setting both write in the G-code's config block; settings only one side writes are listed, not failed), and `OrcaBaselineTests` checks the engine's results against the recorded ones (layers, height, filament in mm and g, time, key settings, within the file's tolerances). The two Linux jobs (`golden-fixtures`, `golden-desktop`) run in `ci.yml` on pull requests that touch the lock or the golden code, and again in `apple.yml`, whose Mac `golden` job needs their G-code from the same run (keep the two copies alike); the comparison runs on dispatch, weekly and in releases. Artifacts: the desktop G-code, and `golden-report` with `golden-orcaslicer.json` (every comparison), the measured `baselines.json` and `baselines-diff.md` (what moved). Re-record with `engines/orca/scripts/golden/baselines.sh --record`, in the same PR as the change that moved them.

### `apple.yml` › `gpu`: GCodeKitUI's wgpu path against Metal
On dispatch, weekly and in releases; on the Mac, `scripts/build-sampo3d-render.sh` does the same for a change to GCodeKitUI, its tests, `Package.swift` or that script. One macOS job: checks out sampo-3d at the release `Package.swift` depends on (exactly; every other build takes that release's `Sampo3DRender` product and its published binary); checks that `Tests/GCodeKitUITests/Fixtures/sampo3d-gcode-moves.json` is sampo-3d's `spec/gcode/moves.json`; builds the renderer's XCFramework from that source on sampo-3d's own Rust pin (`scripts/build-sampo3d-render.sh`, which then points the dependency at the checkout with `swift package edit`); runs GCodeKitUITests with both renderers (parity snapshots), the preview benchmark for both (16 minis, results in the step summary and on the scoreboard, artifact `scoreboard-results-gpu`), and builds the sample with the wgpu renderer. The renderer's own Rust tests and fuzzing are sampo-3d's CI.

### `ci.yml` › `linux` and `apple.yml` › `core`: the Swift package
`ci.yml`'s `linux` builds and tests the package on Linux on every pull request that touches it (SK-25: the core stays portable). `apple.yml`'s `core` runs `swift test` on macOS (its conformance report goes to the scoreboard) and builds the package and the sample for the iOS Simulator (arm64 only: engine binaries have no Intel simulator slice).

### `ci.yml` › `native`, `apple.yml` › `native` and `weekly.yml` › `fuzz`: our own engine
**Linux** (`ci.yml`, on pull requests and pushes that touch `engines/native/`, `abi/` or `Tests/SlicerKitTests/ExternalEngineTests.swift`): `cargo fmt`, `clippy -D warnings`, the tests, and the coverage gates (`engines/native/scripts/coverage.sh`: 100% of lines in the G-code writer and the checks, 95% overall). **macOS** (`apple.yml`, on dispatch, weekly and in releases): the C smoke test against `abi/sk_engine.h` (layout and a single exported symbol), SlicerKit's Swift API driving the library (`ExternalEngineTests`), and benchmarks of the shared fixtures uploaded as the `scoreboard-results-native` artifact. **Fuzzing** (`weekly.yml`, Mondays and on dispatch; a dated nightly and cargo-fuzz, both pinned in the workflow): two minutes per target. Toolchain: Rust 1.100.1, read from `engines/native/rust-toolchain.toml` (the workflows don't repeat it); cargo-llvm-cov 0.9.4.

### `weekly.yml`: the weekly run
Mondays at 05:23 UTC, and by hand (`gh workflow run weekly.yml --ref main`): the kit's maintenance report in the repo's "Weekly maintenance" issue (forge `docs/guides/weekly-run.md`), `apple.yml` in full on `main` with `pages` (a failed scheduled run opens or comments on the "Weekly Apple run failed" issue, fixed before new work), and the fuzzer. The release watch shares the file on its own schedules (above).

### Dependabot
`.github/dependabot.yml` proposes weekly, grouped bumps, each release at least a week old: the actions the workflows pin, the native engine's crates (`engines/native` and its fuzz workspace) and its `rust-toolchain.toml`. Each bump pull request gets one dispatched `apple.yml` run before it merges (forge D-70). The sampo-3d pin in `Package.swift` isn't Dependabot's: it moves by hand in a SlicerKit pull request when sampo-3d releases.

## Documentation
`apple.yml`'s `docs`, `pages` and `deploy` jobs build the DocC documentation of `SlicerKit`, `GCodeKit`, `GCodeKitUI`, `SlicerKitConformance` and `SlicerKitOrca` and publish it as one GitHub Pages site, `https://h3ckman.github.io/SlicerKit/`. They run when `apple.yml` runs with `pages`: every Monday from `weekly.yml`, in each release, and on demand (`gh workflow run apple.yml --ref main -f pages=true`), so the site lags `main` by up to a week. Only a run on `main` deploys.
- **`docs`** (macOS, `CORE_RUNNER` and `XCODE_VERSION` as in every Mac job): `xcodebuild docbuild` per module for a generic iOS destination, then `docc process-archive transform-for-static-hosting` into `site/<module>` (lowercased) with the hosting base path `SlicerKit/<module>`; packed into one tar file and uploaded as the `docc-site` artifact, since DocC writes file names with colons (`!=(_:_:).json`) that `actions/upload-artifact` refuses.
- **`pages`** (Linux, after `record`): unpacks the site, adds `.github/pages/index.html` as the site's root page, linking the modules and `scoreboard/`, builds the scoreboard, and uploads `site/` with `actions/upload-pages-artifact`.
- **`deploy`** (Linux, after `pages`) publishes it with `actions/deploy-pages`, in a job of its own as that action's README recommends (in the same job as the upload it found no `github-pages` artifact). It's the only job with `pages: write` and `id-token: write`, it runs in the `github-pages` environment, and `concurrency: pages` keeps one deployment at a time.

Each deployment replaces the whole site, so anything else on it (the scoreboard) is built in the same job. Build the documentation locally with `xcodebuild docbuild -scheme <module> -destination 'generic/platform=iOS'`; the catalogs are `Sources/<module>/<module>.docc`.

## One-time setup
- **Settings › Actions › General › Workflow permissions:** turn on *Allow GitHub Actions to create and approve pull requests*. The release watch opens its PRs with `GITHUB_TOKEN`, and so does the Release workflow when `main` moved during a release.
- **Settings › Pages › Build and deployment › Source:** *GitHub Actions*, for `apple.yml`'s `deploy` job.
- **Repository variables (optional):** `CORE_RUNNER` (runner image; `xcode-27` when unset), `XCODE_VERSION` (which installed Xcode to select; `27.2` when unset), and `IOS_SIMULATOR` (the destination the engine build and golden jobs test on; `platform=iOS Simulator,name=iPhone 17,OS=27.2` when unset). Those jobs name a device rather than take the first iPhone: the `xcode-27` image also has an iPhone Duo on an iOS 27.2 build (24B91016s) that Xcode 27.2 can't parse, and tests on it stall.
- **Executable scripts:** commit `scripts/**/*.sh` with the executable bit (`git ls-files -s scripts` shows `100755`). The workflows call them with `bash`, so CI works either way.
- **The fork is public**, so the engine build checks it out without a token.

## Fitting GitHub's limits
| Limit (public repo, standard runner) | Value | How we fit |
|---|---|---|
| Price | Free and unlimited | Standard runners only; no larger runners |
| macOS arm64 runner | 3 cores (M1), 7 GB RAM, 14 GB disk | One slice per job; delete build trees after install if disk runs short |
| Job time | 6 hours | Slices build in parallel jobs; dependencies cached; a cold build is the worst case (about 10 min per slice on an M-series Mac, longer on 3 cores) |
| Concurrent macOS jobs (Free plan) | 5 | Mac jobs run only on dispatch, weekly and in releases (forge D-70); a release that builds the engine starts seven, and the last wait for a runner |
| Cache | 10 GB per repo free; entries unused for 7 days are evicted | Nothing to cache: the engine build downloads the fork's prebuilt core |
| Scheduled workflows | Disabled after 60 days without repository activity | GitHub emails before; re-enable in the Actions tab. If it becomes a nuisance, use Renovate's GitHub-releases datasource to open the bump PR instead |
| PRs opened with `GITHUB_TOKEN` | Their CI runs wait for approval | Fine: the candidate was already built and tested in the same run |

Runner image: `xcode-27` (GitHub's standard Xcode 27 image, generally available since 2026-10-15) with Xcode 27.2 selected, in every macOS job, as forge-ios builds; the `CORE_RUNNER` and `XCODE_VERSION` repository variables override them. Build with the same Xcode major version as the apps that link the binary.

## Security
- **No self-hosted runners.** In a public repository, anyone's pull request could run code on that machine. Alex's Mac is for local builds, not a CI runner.
- Third-party actions are pinned by commit SHA (with the version in a comment); every workflow's top-level permissions are none or read-only, and each job asks for the least it needs. Only these can write: `weekly.yml`'s release watch jobs (its branch, pull request and issue) and the weekly maintenance run (its issue); `release.yml`'s `publish`; `apple.yml`'s `record` (the `scoreboard-data` branch) and `deploy` (the Pages deployment), on `main` only; and `ci.yml`'s `release-note` (the `note:` label). A caller of `apple.yml` grants it the most any of its jobs asks for (`contents`, `pages` and `id-token: write`), since a called workflow is checked against all its jobs; the jobs themselves still take only their own. Nothing that writes runs on a pull request except `release-note`, and no workflow uses `pull_request_target`.
- Fork pull requests get no secrets. A signing identity, when there is one, lives in a protected environment that requires Alex's approval.

## What stays human
- Rebasing the fork's commits onto a new OrcaSlicer release, fixing the shim when Orca's API changes, and tagging an Orca core release.
- Starting the Release workflow for a SlicerKit version (library releases are routine once tests pass).
- Merging an app's update PR.

## Sources
- [GitHub-hosted runners: specifications and free use in public repositories](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)
- [Actions limits (job time, concurrency)](https://docs.github.com/en/actions/reference/limits) · [Billing](https://docs.github.com/en/actions/reference/usage-limits-billing-and-administration)
- [Dependency caching limits and eviction](https://github.blog/changelog/2025-11-20-github-actions-cache-size-can-now-exceed-10-gb-per-repository/)
- [Scheduled workflows disabled after 60 days](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)
- [Allowing Actions to create pull requests](https://github.blog/changelog/2022-05-03-github-actions-prevent-github-actions-from-creating-and-approving-pull-requests/)
- [Triggering a workflow from a workflow (GITHUB_TOKEN rules)](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)
- [Dependabot options reference](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference)

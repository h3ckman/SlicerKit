# Engine builds in CI

> **Changing (SK-21):** once the OrcaSlicer fork builds iOS through Orca's own CMake, this workflow checks out the fork's `ios/<tag>` commit instead of upstream + `patches/`, and the fork gets its own small `ios.yml`. What changes and why: `orca-ios-fork.md` › *CI*.

SlicerKitOrca's engine binary is built by the same script locally and in CI (`engines/orca/scripts/build-core.sh`); workflows run with `working-directory: engines/orca`, trigger only on changes there or in `abi/`, and tag releases `engine-orca-<version>-r<n>`. Other engine folders copy these workflows; only the engine-specific names change. CI adds two things: every change to engine inputs gets built and tested, and **every stable OrcaSlicer release gets a candidate binary automatically**. People still decide what ships (SK-16).

## Local first
Run the first build on the Mac before turning CI on (roadmap M0). It finds the toolchain problems faster than a CI loop, it fills `~/Development/SlicerKit-deps/orcaslicer`, and every later local engine change rebuilds in minutes.

## Workflows
### `orca-release-watch.yml`: notice new OrcaSlicer releases
GitHub Actions can't trigger on releases in someone else's repository, so a scheduled job polls once a day.
1. `scripts/ci/latest-upstream-release.sh` asks GitHub for OrcaSlicer's latest release (which excludes drafts and pre-releases) and compares it with `engine.lock.json`.
2. If it's newer and no tracking issue exists, the job starts `engine-build.yml` with that tag, its commit, and `release=true`, then opens an issue listing which of Orca's dependency recipes changed.

Workflows started with `workflow_dispatch` run even when triggered by the built-in `GITHUB_TOKEN`, so no personal token is needed.

### `engine-build.yml`: build, test, and draft a release
Runs on pull requests that touch `engine.lock.json`, `patches/`, `scripts/`, `abi/`, or `shim/`, and on demand (inputs `upstream_tag`, `upstream_commit`, `release`).

**`lock`** (pull requests only; seconds, on Linux) recomputes `hash-inputs.py engine` and fails when it no longer matches `engine.lock.json`'s `binary.inputs_hash`: the engine inputs changed, but `Package.swift` still points at the old binary. To fix it, run the workflow with `release=true` on that branch and merge the PR it opens (or undo the engine change). Notes, docs, and the CI helpers in `scripts/ci/` aren't inputs. The job is skipped until the first engine release exists.

1. **`slice` (matrix: `ios`, `ios-simulator`)** on a GitHub-hosted macOS runner. For a new Orca tag, `scripts/ci/use-upstream-version.sh` points the lock file at it and starts from the newest patch series. The dependency sysroot is restored from the cache (key: slice + Xcode version + `hash-inputs.py deps`), then `scripts/build-core.sh --slice <slice>` builds whatever is missing. On a cache miss the fresh sysroot is saved. The merged `libOrcaEngineCore.a` is uploaded.
2. **`package`** creates the XCFramework, zip, and checksum, then runs Swift tests on an iOS Simulator (once `Package.swift` exists) and the golden comparison against desktop OrcaSlicer's CLI of the same version (once `scripts/ci/golden.sh` exists).
3. **`release`** (only with `release=true`) creates a **draft** GitHub release `engine-<orca>-r<n>` with the zip and checksum, updates `engine.lock.json` and `Package.swift` on a branch, and opens a PR. A person reviews the golden results, publishes the draft, and merges.

## One-time setup
- **Settings › Actions › General › Workflow permissions:** turn on *Allow GitHub Actions to create and approve pull requests*. The `release` job opens its PR with `GITHUB_TOKEN`.
- **Repository variables (optional):** `CORE_RUNNER` (runner image) and `XCODE_VERSION` (which installed Xcode to select).
- **Executable scripts:** commit `scripts/**/*.sh` with the executable bit (`git ls-files -s scripts` shows `100755`). The workflows call them with `bash`, so CI works either way.

## Fitting GitHub's limits
| Limit (public repo, standard runner) | Value | How we fit |
|---|---|---|
| Price | Free and unlimited | Standard runners only; no larger runners |
| macOS arm64 runner | 3 cores (M1), 7 GB RAM, 14 GB disk | One slice per job; delete build trees after install if disk runs short |
| Job time | 6 hours | Slices build in parallel jobs; dependencies cached; a cold build is the worst case (Boost 20–40 min per slice) |
| Concurrent macOS jobs (Free plan) | 5 | Two slice jobs at a time |
| Cache | 10 GB per repo free; entries unused for 7 days are evicted | Cache only the shared sysroots, not per-tag libslic3r (record their size in M0) |
| Scheduled workflows | Disabled after 60 days without repository activity | GitHub emails before; re-enable in the Actions tab. If it becomes a nuisance, use Renovate's GitHub-releases datasource to open the bump PR instead |
| PRs opened with `GITHUB_TOKEN` | Their CI runs wait for approval | Fine: the candidate was already built and tested in the same run |

Runner image: `macos-26` by default; the `CORE_RUNNER` repository variable switches images (GitHub lists an `xcode-27` image in public preview). The `XCODE_VERSION` variable selects an installed Xcode. Build with the same Xcode major version as the apps that link the binary.

## Security
- **No self-hosted runners.** In a public repository, anyone's pull request could run code on that machine. Alex's Mac is for local builds, not a CI runner.
- Third-party actions are pinned by commit SHA (with the version in a comment); each job asks for the least `permissions` it needs; only the `release` job can write.
- Fork pull requests get no secrets. A signing identity, when there is one, lives in a protected environment that requires Alex's approval.

## What stays human
- Porting a patch series that no longer applies (`docs/orca-patches.md`).
- Updating a pinned dependency when Orca's recipe changed it.
- Reviewing golden diffs, publishing the draft release, merging the PR, moving Forge's pin.

## Sources
- [GitHub-hosted runners: specifications and free use in public repositories](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)
- [Actions limits (job time, concurrency)](https://docs.github.com/en/actions/reference/limits) · [Billing](https://docs.github.com/en/actions/reference/usage-limits-billing-and-administration)
- [Dependency caching limits and eviction](https://github.blog/changelog/2025-11-20-github-actions-cache-size-can-now-exceed-10-gb-per-repository/)
- [Scheduled workflows disabled after 60 days](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)
- [Allowing Actions to create pull requests](https://github.blog/changelog/2022-05-03-github-actions-prevent-github-actions-from-creating-and-approving-pull-requests/)
- [Triggering a workflow from a workflow (GITHUB_TOKEN rules)](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)

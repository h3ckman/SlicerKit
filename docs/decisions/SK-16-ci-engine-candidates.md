# SK-16 · CI engine candidates

**Status:** Proposed (Alex's request; updated 2026-12-29) · **Date:** 2026-12-09

**Decision:** **CI builds engine candidates** in each engine folder on GitHub-hosted macOS runners for every build-input change and every stable upstream release; the Release workflow builds and attaches the binary (SK-05); no standing self-hosted runner; local build first

In each engine folder: a daily job notices new stable upstream releases (GitHub can't trigger on another repo's releases) and starts a build on free GitHub-hosted macOS runners: one job per slice, cached dependency sysroots, the same scripts as local builds, and tests. The Release workflow, started by a person, builds the binary for a SlicerKit version when its inputs changed and attaches it to that release (SK-05). No standing self-hosted runner in public repos. The first build happens locally (roadmap M0).

**Update (2026-12-29):** Alex's Mac can run one test job, `apple.yml`'s `core`, when someone starts it by hand, and is off otherwise (forge [D-70](https://github.com/h3ckman/forge/blob/main/docs/decisions/D-70-mac-ci-for-releases-weekly-and-dispatch.md), [h3ckman/forge#376](https://github.com/h3ckman/forge/issues/376)). Engine builds, releases and every other job stay on GitHub's Macs. Why no pull request's job can run there: [`ci.md`](../ci.md) › *Security*.

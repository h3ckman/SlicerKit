# SK-16 · CI engine candidates

**Status:** Proposed (Alex's request) · **Updated:** 2026-12-09

**Decision:** **CI builds engine candidates** in each engine folder on GitHub-hosted macOS runners for every build-input change and every stable upstream release; the Release workflow builds and attaches the binary (SK-05); no self-hosted runners; local build first

In each engine folder: a daily job notices new stable upstream releases (GitHub can't trigger on another repo's releases) and starts a build on free GitHub-hosted macOS runners: one job per slice, cached dependency sysroots, the same scripts as local builds, and tests. The Release workflow, started by a person, builds the binary for a SlicerKit version when its inputs changed and attaches it to that release (SK-05). No self-hosted runners in public repos. The first build happens locally (roadmap M0).

# SK-02 · OrcaSlicer versions

**Status:** Proposed · **Updated:** 2026-12-09

**Decision:** OrcaSlicer engine: first light on **2.4.2**; **SlicerKit 0.1.0 on the latest stable 2.5.x** (2.5.3); later releases arrive as CI-built candidates and are adopted on purpose

- **First light on 2.4.2.** Its iOS recipe is known to work, so the first local build proves the toolchain, the merge, and the packaging without also fighting a new Orca version.
- **SlicerKit 0.1.0 on the latest stable 2.5.x** (2.5.3 today): the Forge hub's CLI is 2.5.x (official arm64 builds start there), the 2.5 CLI flags (`--export-statistics`, `--strict`, `--repair`) make golden tests and repairs better, and there's no reason to anchor on 2.4.2. The port is bounded: a dozen or so hunks in five topics, CGAL 6.2.1, and Assimp (`docs/orca-patches.md`).
- **After that,** CI builds a candidate for every stable Orca release (SK-16). Adopting one is a reviewed choice with golden tests.

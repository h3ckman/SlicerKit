# SK-13 · Built to be adopted

**Status:** Proposed (Alex's direction) · **Updated:** 2026-12-09

**Decision:** Built to be adopted: mirror each upstream's conventions, one patch per topic with upstream status, a platform-neutral ABI, transfer-ready repos

Each engine folder copies its upstream's conventions (OrcaSlicer: `AGENTS.md` with `CLAUDE.md` importing it, clang tooling, Catch2, CMake `deps/` layout, CI job shape), keeps every upstream change a small guarded patch with its upstream status, and keeps the ABI platform-neutral. Outreach waits for 0.1.0 with golden parity and Alex's OK. Details: `../design/upstream.md`.

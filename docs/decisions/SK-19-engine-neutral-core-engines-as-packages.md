# SK-19 · Engine-neutral core, engines as packages

**Status:** Proposed (Alex's direction) · **Updated:** 2026-12-09

**Decision:** **Engine-neutral core, engines as packages** ("drivers"): SlicerKit holds the API, the C ABI, GCodeKit, and the conformance kit; each slicer ships as its own package implementing the ABI (`../engines/overview.md`)

Alex asked: since we compile OrcaSlicer anyway, why not PrusaSlicer too, let developers pick, and let users switch slicers in the app; and how would anyone add another slicer later? The answer is the driver model: SlicerKit defines the API and a small C ABI; each slicer implements the ABI in a C++ shim and ships as a package. Engine-specific logic stays in the shim (reusable on Android and the web), the Swift adapter per engine is a few lines, and the conformance kit says what "SlicerKit-compatible" means. Details and the add-an-engine checklist: `../engines/overview.md`.

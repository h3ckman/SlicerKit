# SK-26 · Publish gate

**Status:** **Decided** (Alex, 2026-12-09) · **Date:** 2026-12-09

**Decision:** **Publish gate:** SlicerKit 0.1.0 with SlicerKitOrca published on GitHub (tags, binary, DocC, sample builds from the releases) before Forge's slicing work; 1.0 when the API is frozen

Alex wants SlicerKit finished and published to GitHub first, so the app and later workflows build on a real release. G1 = SlicerKit 0.1.0 with SlicerKitOrca published: tags, the engine binary attached, DocC on GitHub Pages, and the sample building from the published packages. Forge's Phase 2b starts against them. 1.0 = API frozen, after Forge 1.0 ships on it and both official engines pass conformance.

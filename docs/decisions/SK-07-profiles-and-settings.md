# SK-07 · Profiles and settings

**Status:** Proposed (updated) · **Date:** 2026-12-09

**Decision:** Profiles stay in each engine's format; the engine resolves and SlicerKit hashes; curated subsets bundled per engine; **common settings** carry intent across engines

Each engine reads its own profile format natively, so SlicerKit doesn't reimplement Orca's inheritance or PrusaSlicer's YAML profiles and the conditions in them; the engine resolves, SlicerKit hashes. A short list of common settings (layer height, walls, infill, supports, brim, temperatures, …) maps onto each engine's keys, so a plate keeps its intent when switching engines; everything else uses engine-native keys checked against the engine's schema.

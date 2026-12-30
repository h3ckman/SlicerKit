# SK-24 · PrusaSlicer as the second engine

**Status:** Proposed (Alex's direction) · **Date:** 2026-12-09, changed 2026-12-26

**Decision:** **PrusaSlicer is the second official engine** (SlicerKitPrusa), built from PrusaSlicer 3.0, 3.0.0-beta1 first, through the fork [PrusaCore](https://github.com/h3ckman/PrusaCore)

The fork adds a build of the slicing engine without the desktop app and publishes it per platform, as OrcaCore does (SK-21); this repo holds the shim, the profiles and the package. The base is PrusaSlicer's own `master`, at the commit tagged `version_3.0.0-beta1` (Alex, 2026-12-26). Each release is built from one tagged version, so its output can be compared with the desktop app of the same version. The first printers are Prusa's own, whose YAML profiles come with 3.0. The steps: [the plan](https://github.com/h3ckman/forge/blob/main/docs/plans/prusacore.md) and [#132](https://github.com/h3ckman/SlicerKit/issues/132) (milestone M2).

**Released on 2026-12-29** as a beta, in SlicerKit 0.8.0 (gate G2). Not done yet: a slice on a real iPhone or iPad, and a print.

**Changed on 2026-12-26.** The first version of this decision (2026-12-09) started from an archived iOS recipe for 2.9.6 and left 3.0 until it was stable.

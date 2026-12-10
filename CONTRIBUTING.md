# Contributing to SlicerKit

SlicerKit is an open-source slicing library: an engine-neutral Swift API (MPL-2.0) with engine packages for OrcaSlicer and PrusaSlicer (AGPL-3.0). Bug reports, fixes, docs and new engines are welcome.

- **Start with an issue** (or comment on one) before a larger change. Commits reference it (`Refs h3ckman/SlicerKit#N`).
- **Read first:** [`CLAUDE.md`](CLAUDE.md) and the docs in [`docs/`](docs/): `design.md` (the API), `engines.md` (the C ABI, `sk_engine.h`, and how an engine plugs in), `ci.md`, `roadmap.md`.
- **Tests:** the core's tests and `SlicerKitConformance` pass; engine changes keep the golden tests green.
- **Licences stay apart:** the MPL-2.0 core (`SlicerKit`, `GCodeKit`, `GCodeKitUI`, the ABI header, the conformance kit) never contains AGPL-derived code; engine packages under `engines/` are AGPL-3.0 because they're built from AGPL slicers. Every source file starts with its SPDX line. Check the licence of any dependency or snippet first.
- **Changes to OrcaSlicer's own build** go to the fork, [h3ckman/OrcaCore](https://github.com/h3ckman/OrcaCore), as one-topic commits that could go upstream.

## Sign-off (DCO)
Contributions come in under the licence of the files they touch, with a **Developer Certificate of Origin** sign-off on every commit (`git commit -s`), which certifies you have the right to submit the work (https://developercertificate.org). No CLA: SlicerKit is never sold.

**One exception:** our own slicing engine (SK-29, Forge D-32), wherever its code ends up, takes contributions under the Forge CLA ([`CLA.md` in h3ckman/forge](https://github.com/h3ckman/forge/blob/main/CLA.md)), so it can also be offered under other terms later while staying MPL-2.0 for everyone.

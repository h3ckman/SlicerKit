# Contributing to SlicerKit

SlicerKit is an open-source slicing library: an engine-neutral Swift API (MPL-2.0) with engine packages for OrcaSlicer and PrusaSlicer (AGPL-3.0). Bug reports, fixes, docs and new engines are welcome.

- **Start with an issue** (or comment on one) before a larger change. Commits reference it (`Refs h3ckman/SlicerKit#N`).
- **Read first:** [`AGENTS.md`](AGENTS.md) and [`CONVENTIONS.md`](CONVENTIONS.md), the rules and their rulebooks; the docs start at [`docs/README.md`](docs/README.md).
- **Tests:** the core's tests and `SlicerKitConformance` pass; engine changes keep the golden tests green (`CONV-15`).
- **Licences stay apart:** the MPL-2.0 core never contains AGPL-derived code; every source file starts with its SPDX line (`CONV-6`, `ENG-8`).
- **Changes to OrcaSlicer's own build** go to the fork, [h3ckman/OrcaCore](https://github.com/h3ckman/OrcaCore) (`ENG-5`).

## Sign-off (DCO)
Contributions come in under the licence of the files they touch, with a **Developer Certificate of Origin** sign-off on every commit (`git commit -s`), which certifies you have the right to submit the work (https://developercertificate.org). No CLA: SlicerKit is never sold.

**One exception:** our own slicing engine (SK-29, Forge D-32), wherever its code ends up, takes contributions under the Forge CLA ([`CLA.md` in h3ckman/forge](https://github.com/h3ckman/forge/blob/main/CLA.md)), which is licensed AGPL-3.0 or commercially.

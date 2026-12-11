# Our own slicing engine (`engines/native`)

_No code yet: N0 starts here (SK-29, Forge D-32). The plan: [`docs/native-engine.md`](../../docs/native-engine.md)._

## Licence and contributions: different from the rest of SlicerKit
- **Licence: AGPL-3.0, or a commercial licence from the Forge project** ([`LICENSE`](LICENSE); Alex, 2026-12-10). Open-source apps and services can use it under the AGPL. Closed apps, printer makers and anyone who can't meet the AGPL need a commercial licence. This is stricter than the rest of SlicerKit (MPL-2.0) on purpose.
- **Contributions: the Forge CLA, not the DCO.** Unlike every other folder in this repo, outside contributions here need the Forge CLA ([`CLA.md` in h3ckman/forge](https://github.com/h3ckman/forge/blob/main/CLA.md)): a licence grant, no assignment. It's what makes the commercial licence possible: the Forge project holds the rights to offer the engine under other terms (to a printer company, or in Forge's own App Store and paid builds), and to change the licence of future versions without moving the code. Versions already released stay under the licence they were released with.
- **Clean-room:** never copy, translate or port AGPL code into this folder (OrcaSlicer, PrusaSlicer, Bambu Studio, CuraEngine, Slic3r). Papers, documentation, behaviour, profiles as facts and G-code output are fine ([`docs/native-engine.md`](../../docs/native-engine.md) › *The line*).
- Every source file starts with `// SPDX-License-Identifier: AGPL-3.0-only` (with the commercial option stated in this README and the LICENSE notice).

## Shape (planned)
A Rust workspace: the engine library, a command-line tool, and the C interface (`abi/sk_engine.h`) so SlicerKit loads it like any engine, packaged per platform (XCFramework, Android AAR, WebAssembly). Built test-first ([`docs/native-engine.md`](../../docs/native-engine.md) › *Testing*).

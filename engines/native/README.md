# Our own slicing engine (`engines/native`)

_No code yet: N0 starts here (SK-29, Forge D-32). The plan: [`docs/native-engine.md`](../../docs/native-engine.md)._

## Licence and contributions: different from the rest of SlicerKit
- **Licence: MPL-2.0** ([`LICENSE`](LICENSE)), like SlicerKit's core: anyone can use it, closed apps and App Store builds included, and changes to these files are shared back.
- **Contributions: the Forge CLA, not the DCO.** Unlike every other folder in this repo, outside contributions here need the Forge CLA ([`CLA.md` in h3ckman/forge](https://github.com/h3ckman/forge/blob/main/CLA.md)): a licence grant, no assignment. It keeps the option to offer this engine under other terms later (for example to a printer company), or to change the licence of future versions, without moving the code. Versions already released under MPL-2.0 stay MPL-2.0 for whoever has them.
- **Clean-room:** never copy, translate or port AGPL code into this folder (OrcaSlicer, PrusaSlicer, Bambu Studio, CuraEngine, Slic3r). Papers, documentation, behaviour, profiles as facts and G-code output are fine ([`docs/native-engine.md`](../../docs/native-engine.md) › *The line*).
- Every source file starts with `// SPDX-License-Identifier: MPL-2.0`.

## Shape (planned)
A Rust workspace: the engine library, a command-line tool, and the C interface (`abi/sk_engine.h`) so SlicerKit loads it like any engine, packaged per platform (XCFramework, Android AAR, WebAssembly). Built test-first ([`docs/native-engine.md`](../../docs/native-engine.md) › *Testing*).

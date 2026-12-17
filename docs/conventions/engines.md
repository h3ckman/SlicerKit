# Engines and the engine ABI

**Status:** Current · **Updated:** 2026-12-17

The rules for `engines/<id>/`, the engine ABI (`abi/`) and the conformance kit in SlicerKit. How engines plug in is described in [`../engines/overview.md`](../engines/overview.md); the Swift API's rules are in [`swift.md`](swift.md) and [`kit.md`](kit.md). Cite these rules as `ENG-n`. Numbers never change: a retired rule keeps its number and says so, and a new rule takes the next number. Each rule ends with the check that covers it; "Review" means a person looks in the PR.

## The core stays engine-neutral

### 1. Nothing depends on one engine
Nothing outside `engines/` may depend on one engine. Engine-specific logic goes in that engine's C++ shim, not in Swift here. If a feature needs a capability, check `descriptor.capabilities` and fail with `.unsupported` (SK-19, SK-25).
**Check:** Review; the core's tests run against the test engine.

### 2. One standard for every engine
The conformance kit passes against the test engine and every engine whose inputs changed ([`../engines/overview.md`](../engines/overview.md), SK-27).
**Check:** `SlicerKitConformance` in each engine's tests.

## Changing the ABI

### 3. Minor versions only append
ABI changes (`abi/sk_engine.h`): minor versions only append to the table; callers check `struct_size` (SK-23).
**Check:** Review.

### 4. One change carries the schemas, the conformance kit and the docs
Update the JSON Schemas (`abi/schemas/`) and the conformance kit in the same change; note it in [`../engines/overview.md`](../engines/overview.md) and the release note. Engines adopt it in their own folders.
**Check:** the conformance tests; Review.

## Engine sources and binaries

### 5. Upstream changes go in the fork
Changes to the upstream slicer go in its fork (h3ckman/OrcaCore, branch `core/<tag>`): one topic per commit, guarded so desktop builds are unchanged, in the upstream's message style (check its `git log`); its issues live in the fork. `engine.lock.json` pins the fork commit (SK-21).
**Check:** Review.

### 6. SlicerKit keeps only the shim and the packaging
SlicerKit-specific code (the shim, packaging) stays in `engines/<id>/`, never in the fork.
**Check:** Review.

### 7. One entry symbol, never rebuilt under the same name
Each engine binary exports only its entry symbol (SK-22); a released binary is never rebuilt under the same name (SK-05).
**Check:** the engine's build scripts; Review.

### 8. Written from scratch, no AGPL code
Everything here is written from scratch for SlicerKit. Never paste code from AGPL sources (OrcaSlicer, PrusaSlicer, archived iOS ports) into this repo; MPL-2.0 code never contains AGPL-derived code (SK-20, forge D-23).
**Check:** Review.

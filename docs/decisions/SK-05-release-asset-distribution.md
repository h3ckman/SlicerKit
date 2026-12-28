# SK-05 · Release-asset distribution

**Status:** Proposed (updated 2026-12-28) · **Date:** 2026-12-09

**Decision:** Engine binaries as assets of each SlicerKit release (`<version>/<binary>.xcframework.zip`, such as `OrcaEngineCore` and `PrusaEngineCore`; `binaryTarget(url:checksum:)`), rebuilt only when build inputs change and re-attached otherwise; `engine.lock.json` names the release that carries it; a local build is used automatically

SwiftPM downloads the zip and verifies its checksum; no Git LFS, no binaries in git. Each SlicerKit version is one GitHub release with every engine zip attached ([#62](https://github.com/h3ckman/SlicerKit/issues/62)): the Release workflow builds an engine when its build inputs changed since the binary its lock names (bumping `binary.revision`, which the engine reports in its identity), and otherwise re-attaches that binary unchanged; it commits `engine.lock.json` naming the asset of the same release, and that commit is the tag. `engine.lock.json` (schema 2: engine, upstream, toolchain, deps, binary) records what the manifest points at (`binary.release` is the SlicerKit version that carries it) and a hash of the build inputs. A local `build/<Name>.xcframework` wins over the release asset. Up to 0.1.2, engines had separate `engine-orca-2.5.3-r<n>` releases whose counters drifted from SlicerKit's versions; they stay published because those versions point at them.

**The cost with two engines:** SwiftPM downloads every engine's zip when an app resolves the package, whichever product the app uses (checked 2026-12-28, [`ci.md`](../ci.md) › *From a change to an app*). Only the products that the app links go into it.

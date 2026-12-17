# SK-30 · One repo

**Status:** **Decided** (Alex, 2026-12-09) · **Date:** 2026-12-09

**Decision:** **One repo for the core and every engine** (`github.com/h3ckman/SlicerKit`): one root `Package.swift`, engines in `engines/<id>/` with their own license, lock file, CI, and binary releases; split an engine out only if binary downloads ever become a problem

Alex prefers one clean name and one place: `SlicerKit` (now at `github.com/h3ckman/SlicerKit`). The three-repo split (rev 3) mostly guarded against SwiftPM cloning huge histories, which only applies to forks of the slicers; our repo holds Swift, scripts, patches, and docs, while engine binaries live on releases. So: one root manifest with every product (SwiftPM reads only a root `Package.swift` for URL dependencies); `engines/orca`, `engines/prusa` folders with their own AGPL license, lock file, CI workflow (path-filtered), and releases (`engine-<id>-<version>-r<n>`); one SemVer for the package. Cost: an app may download every engine binary even if it links one (measure in M0; package traits may help). Upstream forks stay separate, as workshops (SK-21). Supersedes the repo split in SK-01 and SK-19; the engine model itself is unchanged.

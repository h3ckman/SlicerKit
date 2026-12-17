# SK-03 · We own the iOS builds

**Status:** **Decided** (Alex, 2026-12-09; rev 2026-12-10) · **Date:** 2026-12-10

**Decision:** **We own the iOS builds.** Other iOS ports considered; none followed or tracked, and none of their code is in SlicerKit

Other iOS ports of these slicers were considered; none is followed or tracked, and since the move to 2.5.3 none of their code is in SlicerKit. The builds, the ABI and the Swift layers are ours. Code adapted from another project is credited where it lives, and AGPL-derived code only ever enters AGPL targets, never the MPL-2.0 core or GCodeKit (D-23); today that is only the fork's iOS dependency file (`../engines/orca-build-notes.md`).

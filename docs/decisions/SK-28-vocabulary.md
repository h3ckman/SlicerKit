# SK-28 · Vocabulary

**Status:** Proposed · **Updated:** 2026-12-09

**Decision:** Vocabulary: **engine** in code and docs, **slicer** in app UI; "driver" only as the analogy (it means stepper drivers in 3D printing)

"Driver" is a good mental model (JDBC drivers, printer drivers), and `../engines/overview.md` uses it that way, but on a 3D-printing screen it means stepper drivers, and on Apple platforms DriverKit. Code and docs say *engine*; app UI says *slicer*.

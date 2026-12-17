# SK-17 · On-device limits

**Status:** Proposed · **Updated:** 2026-12-09

**Decision:** **On-device limits handled on purpose:** memory estimate and budget, thread cap, background progress, crash containment, performance budgets measured on devices (`../design/on-device.md`)

Nothing guarantees on-device slicing by itself; memory is the binding limit, then heat and backgrounding. SlicerKit estimates before slicing (with the engine's own estimate), keeps a triangle budget, slices copies as instances, frees early, cancels on memory pressure, caps threads, exposes `Progress` for background tasks, contains C++ failures at the ABI, and checks budgets on real devices each release. Details: `../design/on-device.md`.

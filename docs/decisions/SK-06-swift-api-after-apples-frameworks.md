# SK-06 · Swift API after Apple's frameworks

**Status:** Proposed (updated) · **Updated:** 2026-12-09

**Decision:** Swift API shaped after Apple's frameworks: `SlicingSession(engine:plate:configuration:)` (like `PhotogrammetrySession`), one-call `slice`, `SlicingEngine` with `availability`, `ProfileLibrary`, typed keys, Foundation `Progress`

`SlicingSession` follows RealityKit's `PhotogrammetrySession`: `init(engine:plate:configuration:)`, `process(requests:)`, an `outputs` async sequence of an `Output` enum, nested `Request`/`Result`/`Configuration`/`Error`, Foundation `Progress`, and a one-call `slice(_:with:configuration:to:)`. Engines conform to `SlicingEngine`, whose `availability` mirrors `SystemLanguageModel.availability`; native engines are built from `NativeEngine` (an entry point plus bundled resources). Apps that want a seam for tests wrap the session in their own protocol. The engine call blocks, so it runs on its own thread.

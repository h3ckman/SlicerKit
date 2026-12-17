# SK-23 · Engine ABI v1

**Status:** Proposed (draft until 0.1.0) · **Updated:** 2026-12-09

**Decision:** **Engine ABI v1** (`abi/sk_engine.h`): one exported entry per engine returning a versioned function table; plain C, JSON documents, opaque handles; capabilities; settings schema from the engine's own registry

`abi/sk_engine.h`: a uniquely named entry per engine returns a versioned function table (info, create/destroy, settings schema, profile catalog/resolution/validation, jobs with estimate/run/cancel/result, in-memory meshes, last error). Plain C, JSON documents, opaque handles, strings owned by the engine until the next call. Minor versions append fields; callers check `struct_size`. JSON Schemas for each document in `abi/schemas/` (M1).

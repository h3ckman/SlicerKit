# SK-27 · Conformance kit

**Status:** Proposed · **Updated:** 2026-12-09

**Decision:** **Conformance kit** (`SlicerKitConformance`) that every engine passes, plus an MPL-2.0 C test engine

`SlicerKitConformance` defines "SlicerKit-compatible": ABI negotiation, valid documents, common-setting mapping, profile resolution, deterministic output, cancel latency, error mapping, and the sandbox rules. An MPL-2.0 C test engine passes it too, which keeps the kit honest and the core's tests fast.

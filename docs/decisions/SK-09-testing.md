# SK-09 · Testing

**Status:** Proposed (updated) · **Updated:** 2026-12-09

**Decision:** Tests: core against a C test engine (Linux + simulator), conformance per engine, golden vs each upstream's desktop CLI of the same version, on-device performance against budgets

The core is tested against a small MPL-2.0 C engine, so its tests run on Linux and the simulator in seconds. Every engine passes the conformance kit (SK-27) and golden tests against its upstream's desktop CLI of the same version. Performance is measured on real devices, per engine, against `../design/on-device.md`'s budgets.

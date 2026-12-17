# SK-18 · Privacy manifests and signatures

**Status:** Proposed · **Updated:** 2026-12-09

**Decision:** Privacy manifest in SlicerKit and each engine package; signed XCFrameworks

A `PrivacyInfo.xcprivacy` in SlicerKit and in each engine package (apps can't declare an SDK's required-reason API use for it). Engine binaries are signed (self-signed with a published fingerprint until there's an Apple Developer identity).

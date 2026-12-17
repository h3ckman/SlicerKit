# SK-08 · Platforms

**Status:** Proposed · **Updated:** 2026-12-09

**Decision:** Platforms: iOS/iPadOS device + simulator first (minimum iOS 17); macOS slices in M1; visionOS later. Recommended device floor A17 Pro / M1 (8 GB)

iOS and iPadOS device + simulator first, minimum iOS 17. macOS slices in M1 give fast tests on the Mac and Mac apps; visionOS later (it doesn't allow the increased-memory entitlement). SlicerKit never refuses a device; apps that want a floor use A17 Pro / M1 (8 GB RAM), the same floor as Apple Intelligence (`../design/on-device.md`).

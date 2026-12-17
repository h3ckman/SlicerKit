# SK-11 · Versioning

**Status:** Proposed (updated) · **Updated:** 2026-12-09

**Decision:** SemVer 0.x tags + `CHANGELOG.md` per repo; apps (Forge included) depend on published versions; no submodules

SemVer tags and a CHANGELOG per repo; 0.x while the API moves. Apps, Forge included, depend on published versions; local work happens through Xcode's local package overrides (`Forge-dev.xcworkspace` in the `forge-ios` app repo). No submodules. Engine packages depend on SlicerKit `from:` a minor version.

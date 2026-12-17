# SK-14 · GCodeKit

**Status:** Proposed (updated) · **Updated:** 2026-12-09

**Decision:** **GCodeKit** MPL-2.0, written from scratch; its SwiftUI preview moves to **GCodeKitUI** so GCodeKit stays portable

G-code parsing and the layer model are useful without any engine, so GCodeKit is MPL-2.0, written from scratch, with nothing copied from AGPL sources. Its SwiftUI `GCodePreview` moves to `GCodeKitUI` (Apple's Contacts/ContactsUI split), which keeps GCodeKit buildable on Linux and, later, Android. It understands each official engine's G-code dialect (and Cura's) and maps feature names onto one set.

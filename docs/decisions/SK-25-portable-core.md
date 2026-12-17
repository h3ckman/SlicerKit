# SK-25 · Portable core

**Status:** Proposed (Alex's direction) · **Updated:** 2026-12-09

**Decision:** **Portable core:** SlicerKit and GCodeKit use no Apple-only frameworks (UI lives in `*UI` products); engine-specific logic lives in the engines' C++ shims; Linux CI from the start; Android (AAR) and web (npm) engine packages and the core on the Swift SDK for Android right after G1 (M4, Forge D-40)

Alex wants a similar experience on mainstream Android devices and the web later. The cheap moves now: no Apple-only frameworks in SlicerKit's and GCodeKit's core targets (SwiftUI and Metal live in `*UI` products), engine-specific logic in the C++ shims, JSON documents at the ABI, and a Linux CI job so portability can't quietly rot. Swift 6.3 ships an official Swift SDK for Android, so the Swift core itself may run there later. M4, right after G1 (Forge D-40), packages an engine for Android (NDK, 16 KB-aligned `.so` in an AAR on Maven Central) and WebAssembly (npm), and builds the core with the Swift SDK for Android.

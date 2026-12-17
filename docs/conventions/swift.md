# Swift in SlicerKit

**Status:** Current · **Updated:** 2026-12-17

The rules for the Swift products (`Sources/`, `Tests/`, each engine's `Sources/`) in SlicerKit. The shape of public API is in [`kit.md`](kit.md); engines and the ABI in [`engines.md`](engines.md). Cite these rules as `SWIFT-n`. Numbers never change: a retired rule keeps its number and says so, and a new rule takes the next number. Each rule ends with the check that covers it; "Review" means a person looks in the PR.

## Portability

### 1. A portable core
No SwiftUI, UIKit, AppKit, Metal, or other Apple-only frameworks in `SlicerKit` or `GCodeKit`; UI goes in the `*UI` products. Guard Apple-only calls (`os_proc_available_memory`) with `#if canImport(Darwin)` (SK-25).
**Check:** the Linux job in `core.yml` stays green.

### 2. Millimeters and Z-up
Models are in millimeters, Z-up. Converting USDZ (meters, Y-up) is the app's job.
**Check:** Review.

## Concurrency

### 3. Swift 6 and `Sendable`
Swift 6 language mode. Every public type is `Sendable`.
**Check:** the compiler.

### 4. `job_run` blocks
Run it on its own thread, never on the cooperative pool or the main actor.
**Check:** Review.

## Limits

### 5. On-device limits are part of the feature
Anything that grows with model size gets an estimate, a budget, or a cancel path ([`../design/on-device.md`](../design/on-device.md), SK-17).
**Check:** Review.

## Public API

### 6. A test, DocC and a changelog line
Every public API change gets a test, a DocC update, and a `CHANGELOG.md` line.
**Check:** Review.

### 7. SemVer 0.x
A breaking change bumps the minor version (SK-11).
**Check:** Review.

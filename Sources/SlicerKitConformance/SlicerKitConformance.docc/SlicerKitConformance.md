# ``SlicerKitConformance``

Check that a slicer engine keeps SlicerKit's engine contract.

## Overview

Every SlicerKit engine, whatever slicer it wraps, promises the same things: it negotiates the
ABI, describes itself and its settings in valid documents, loads and resolves its profiles,
slices the same inputs into the same G-code, honors copies, meshes, estimates, and
cancellation, and reports errors in SlicerKit's terms. The conformance kit checks each
promise, through the C ABI and through SlicerKit's Swift API, with the same generated models
for every engine.

Run it from an engine's test target:

```swift
import SlicerKitConformance
import SlicerKitOrca
import Testing

@Test func conformance() async throws {
    var options = ConformanceSuite.Options()
    options.printer = "Creality Ender-3 Pro 0.4 nozzle"
    let report = await ConformanceSuite(engine: OrcaSlicerEngine(), options: options).run()
    for check in report.failures { Issue.record("\(check.id): \(check.detail ?? "")") }
    try report.writeIfRequested()
}
```

The kit returns a ``ConformanceReport`` rather than asserting, so it works with any test
framework, and the same report feeds the engines' scoreboard. Apps don't link it.

## Topics

### Essentials

- <doc:TestingAnEngine>
- ``ConformanceSuite``
- ``ConformanceSuite/Options``

### Reports

- ``ConformanceReport``
- ``ConformanceReport/Check``
- ``ConformanceReport/FixtureResult``

### Comparing with the desktop app

- ``GoldenComparison``
- ``GCodeStatistics``

### Fixtures

- ``ConformanceFixture``
- ``ConformanceFixture/standard``
- ``ConformanceFixture/extended``

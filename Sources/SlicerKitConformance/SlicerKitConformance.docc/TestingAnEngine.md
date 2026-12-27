# Testing an engine

Run the conformance kit against your engine, read what it reports, and keep the report for
the scoreboard.

## Overview

The conformance kit is the test every SlicerKit engine passes, from the official engines to
one you write yourself. It drives the engine the way SlicerKit does, slices four generated
models, and checks the results against the engine contract. A run takes seconds with a fast
engine; slicing dominates.

### Add the kit to your engine's tests

Link the `SlicerKitConformance` product from your engine's test target, alongside your engine:

```swift
.testTarget(name: "MyEngineTests", dependencies: [
    "MyEngine",
    .product(name: "SlicerKitConformance", package: "SlicerKit"),
]),
```

### Run the suite

Create a ``ConformanceSuite`` with your engine and its options, and run it:

```swift
import SlicerKitConformance
import Testing

@Test func conformance() async throws {
    var options = ConformanceSuite.Options()
    options.printer = "Creality Ender-3 Pro 0.4 nozzle"
    options.process = "0.20mm Standard @Creality Ender3 Pro 0.4"
    options.filament = "Generic PLA @System"

    let report = await ConformanceSuite(engine: MyEngine(), options: options).run()
    for check in report.failures {
        Issue.record("\(check.id): \(check.detail ?? "")")
    }
    #expect(report.passed)
    try report.writeIfRequested()
}
```

``ConformanceSuite/Options`` says what to slice with:

- ``ConformanceSuite/Options/printer``, ``ConformanceSuite/Options/process``, and
  ``ConformanceSuite/Options/filament`` name profiles by name or identifier. Leave them `nil`
  and the kit picks a printer with a 0.4 mm nozzle, a 0.20 mm process, and a PLA.
- ``ConformanceSuite/Options/overrides`` applies engine settings to every slice.
- ``ConformanceSuite/Options/slowJobOverrides`` slows the largest fixture enough to cancel
  it half-way, for an engine that would otherwise finish before the cancel check can cancel
  it.
- ``ConformanceSuite/Options/fixtures`` chooses the models; the default is
  ``ConformanceFixture/standard``.
- ``ConformanceSuite/Options/gcodeFolder`` keeps each fixture's G-code, for comparing with
  the upstream desktop slicer's output.
- ``ConformanceSuite/Options/checksGeometry`` checks that the G-code has each model's height
  and footprint. Turn it off only for test doubles that don't really slice.
- ``ConformanceSuite/Options/skippedChecks`` names the checks that this version of your engine
  is known to fail, each with the reason and a link to its issue. `engine.available` always
  runs.

### Know what's checked

Each check has a stable identifier, which the report and the scoreboard use:

- **ABI** (`abi.*`): the engine negotiates the ABI's major version and fills every slot of
  its table; its `info_json` and settings schema match their JSON Schemas and name only known
  capabilities; `create` rejects bad options with a message; an empty plate and a malformed
  job fail with the right status.
- **Settings** (`settings.*`): the schema is consistent; every common setting the engine maps
  reaches its keys, and the shared choices, the layer height, and a brim read back as they
  were set; an unknown override fails with `SlicingSession.Error.unknownSetting`.
- **Profiles** (`profiles.*`, engines with a profile format): the bundled catalog loads and
  matches its schema (`profiles.bundled`); every default process and filament that a printer
  names is in the catalog and fits the printer (`profiles.defaults`), and naming none passes;
  and a selection resolves to the same settings every time.
- **Jobs** (`jobs.*`): each fixture slices with steady progress into G-code that parses and
  agrees with what the engine reported; the same inputs give the same G-code after
  ``ConformanceSuite/normalized(_:removing:)``; copies become instances; a part placed at the
  middle of the bed in the catalog is there in the G-code (`jobs.bedCenter`, skipped when the
  engine lists no bed); a brim width of 5 mm prints a brim, and 0 prints none; an in-memory mesh, an OBJ file, and a 3MF file slice like
  the same STL; requested thumbnails are in the G-code as PNGs of the sizes asked for;
  `SlicingSession.estimate()` counts triangles and instances; and `SlicingSession.cancel()`
  ends a slice within 500 ms and leaves no file.
- **Errors** (`errors.*`): an unreadable model and an object off the bed fail with
  `SlicingSession.Error.unreadableModel` and
  `SlicingSession.Error.outsideBuildVolume`.

Checks for capabilities your engine doesn't claim are skipped, not failed: an engine without
the `meshInput` capability skips the mesh check. The checks you name in
``ConformanceSuite/Options/skippedChecks`` don't run either, and the report says why. Leaving
one out changes no other check: the settings schema and the profiles load before the checks,
and an engine that can't load them fails every check that needs them.

### Read the report

A ``ConformanceReport`` lists every ``ConformanceReport/Check`` with its outcome, the detail
of a failure or skip, and how long it took. The detail of `profiles.bundled` counts the
printers, processes, and filaments, and the processes that every printer is offered. The kit
can't know which printers a process is for, so look at that number: when it jumps, the lists
of printers went missing. The report also has a ``ConformanceReport/FixtureResult`` for
each model: layers, moves, filament extruded and reported, the engine's time estimate, the
time it took to slice, and a hash of the normalized G-code. The measurements are the same for
every engine, so engines and versions can be compared side by side.

### Keep the report

When the `SLICERKIT_RESULTS` environment variable names a folder,
``ConformanceReport/writeIfRequested(environment:)`` writes the report there as JSON, under a
file name made of the engine, its version and revision, the platform, and the time. CI sets
the variable and keeps the folder; the scoreboard is built from those files. Without the
variable, the call does nothing, so the same test runs locally unchanged. Read a report back
with ``ConformanceReport/init(jsonData:)``.

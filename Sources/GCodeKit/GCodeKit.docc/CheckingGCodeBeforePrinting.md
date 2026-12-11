# Checking G-code before printing

Catch a file that could damage the printer or ruin the print before you send it.

## Overview

A slicer bug, a profile for the wrong printer, a transfer cut short, or a hand edit can produce
G-code that crashes the nozzle into the bed, extrudes cold, or leaves the heaters on.
``GCodeGuard`` reads the file the way firmware would and reports what it finds as ``GCodeGuard/Issue``s,
each naming a ``GCodeGuard/Rule``, its ``GCodeGuard/Severity``, where it is, and the limit and
value involved. It works on any slicer's output, and it's fast: about as long as parsing the
file, with memory that doesn't grow with it.

### Describe the machine and the material

Start from the defaults, which suit any FDM printer, and add what you know. The printer
settings your app already has are the best source; values you leave `nil` are taken from the
file's own comments when the slicer wrote them (bed shape, printable height, nozzle, filament).

```swift
var configuration = GCodeGuard.Configuration()
configuration.bedShape = [SIMD2(0, 0), SIMD2(220, 0), SIMD2(220, 220), SIMD2(0, 220)]
configuration.maximumZ = 250
configuration.maximumHotendTemperature = 260
configuration.maximumBedTemperature = 100
configuration.hotendTemperatureRange = 190...230   // PLA
configuration.maximumSpeed = 500
```

Klipper printers often home and heat in a start macro. Add yours to
``GCodeGuard/Configuration/startMacros`` and ``GCodeGuard/Configuration/endMacros`` if it isn't
`PRINT_START`, `START_PRINT`, `PRINT_END`, or `END_PRINT`.

### Check the file

```swift
let report = try await GCodeGuard(configuration: configuration).check(contentsOf: url)
```

Cancel the task to stop early. ``GCodeGuard/check(data:)`` and ``GCodeGuard/check(string:)``
check G-code that's already in memory.

### Act on the report

``GCodeGuard/Report/isPassing`` is `false` when there's any ``GCodeGuard/Severity/failure``:
don't send the file, show the failures, and offer to slice again (with another engine, if the
app has one). Warnings are likely mistakes that are still safe to print; show them and let
people decide. Notices say what the guard assumed or couldn't check, such as a start macro it
can't see inside.

```swift
if report.isPassing {
    // Send the file.
} else {
    for issue in report.failures {
        print("Line \(issue.line ?? 0), layer \(issue.layer ?? 0): \(issue.message)")
    }
}
```

A badly broken file could produce thousands of the same issue; the report keeps the first
``GCodeGuard/Configuration/maximumIssuesPerRule`` of each rule and severity and counts the rest
in ``GCodeGuard/Report/omittedIssueCounts``.

### What's checked

| Rule | Failure | Warning | Notice |
|---|---|---|---|
| ``GCodeGuard/Rule/wellFormed`` | NaN, infinity, garbled, missing, or absurd numbers; unexpanded placeholders | | |
| ``GCodeGuard/Rule/homesFirst`` | An absolute move on an axis before `G28` | A relative move before `G28` | A start macro is assumed to home |
| ``GCodeGuard/Rule/insideBed`` | Printing off the bed; travel beyond the margin; above the build volume or below the bed | | The bed or height is unknown |
| ``GCodeGuard/Rule/noMoveBelowLayer`` | Extruding below the layer already printed | | The file has no layer markers |
| ``GCodeGuard/Rule/temperaturesInRange`` | A target above the machine's maximum, or below zero | Printing outside the material's range | |
| ``GCodeGuard/Rule/heatsBeforeExtruding`` | Extruding before the hotend reached the minimum extrusion temperature and the file waited for it | Not waiting for the bed | A start macro is assumed to heat |
| ``GCodeGuard/Rule/extrusionInRange`` | Too much filament for the distance; a huge single extrusion | Too little filament; a long retraction | |
| ``GCodeGuard/Rule/speedsInRange`` | A feed rate that isn't positive | Raising the firmware's speed limits above the machine's | Feed rates the firmware will slow down |
| ``GCodeGuard/Rule/accelerationsInRange`` | | Accelerations above the machine's | |
| ``GCodeGuard/Rule/completeEnd`` | Heaters left on at the end | | An end macro is assumed to turn them off |
| ``GCodeGuard/Rule/notTruncated`` | Ends mid-print; a footer or layers the header promised are missing | | |

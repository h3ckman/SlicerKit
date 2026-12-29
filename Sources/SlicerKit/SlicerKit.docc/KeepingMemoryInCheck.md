# Keeping memory in check

Estimate what a plate needs before slicing it, and let SlicerKit stop a slice cleanly when your
app or the device runs short of memory.

## Overview

On iPhone and iPad, memory decides what you can slice, more than processor speed does. The
system ends an app that goes over its memory limit without an error it can catch, and the
limit depends on the device, not only on its RAM. Memory grows with the plate: the number of
triangles, the number of objects, and settings such as tree supports and fine layers.
SlicerKit gives you an estimate before you start and a clean way out when memory runs short.

### Estimate before you slice

Call ``SlicingSession/estimate()`` before a big slice. When the plate may not fit, warn the person
and let them choose:

```swift
let session = try SlicingSession(engine: engine, plate: plate, configuration: configuration)
let estimate = try await session.estimate()

if !estimate.fitsInMemory {
    let needed = ByteCountFormatter.string(fromByteCount: estimate.peakMemory, countStyle: .memory)
    guard await confirm("This plate may need about \(needed), more than there is. Slice anyway?") else { return }
    try saveWork()
}
try session.process(requests: [.gcode(to: outputURL)])
```

Don't refuse the plate: an estimate can be too high for some plates and too low for others. If the
person slices anyway, the slice may stop with
``SlicingSession/Error/insufficientMemory(estimated:available:)``, as described below. That isn't a
guarantee, and the system can still end your app, so save the person's work first.

A plate whose estimate fits can stop with that error too, when its G-code may not fit. So show the
error's text whenever it comes, not only after this warning.

An ``SlicingSession/Estimate`` counts the plate's triangles (each model once) and the objects
to print (copies included), and compares the expected peak memory with what the app can still
allocate. On iOS and iPadOS that's `os_proc_available_memory()`; elsewhere
``SlicingSession/Estimate/availableMemory`` is `nil` and
``SlicingSession/Estimate/fitsInMemory`` is `true`. Engines with the
``EngineCapability/estimate`` capability estimate it themselves; for others SlicerKit applies
a conservative rule of thumb, and ``SlicingSession/Estimate/isFromEngine`` is `false`.

### Print copies, not duplicates

Give a model a number of ``Plate/Model/copies`` rather than adding the same model several
times. Engines slice a model once and print its copies as instances, which takes a fraction of
the memory.

```swift
let plate = Plate(models: [Plate.Model(url: bracketURL, copies: 6)])
```

### Let SlicerKit stop a slice that runs out of memory

While a slice or a preview runs, the session watches two things:

- **Your app's own memory limit**, on iOS and iPadOS. The session stops the slice when your app
  comes close to the limit. It also stops one of OrcaSlicer's or PrusaSlicer's slices when what its
  G-code may still take wouldn't fit under the limit. An engine that you add yourself has no such
  forecast.
- **The device's memory**, which can run out before your app reaches its limit. The session stops
  the slice when the system reports critical memory pressure.

Either way it reports ``SlicingSession/Error/insufficientMemory(estimated:available:)``. A slice
can't be stopped at every moment, though. On a heavy plate your app can still reach its limit before
the slice stops, and the system then ends your app. A plate that would have fitted can be stopped
too, since nobody knows beforehand how much its G-code takes: with up to about half of the memory to
spare with OrcaSlicer, and up to about a third with PrusaSlicer.

The error's `recoverySuggestion` suggests what to try: fewer objects, a simplified model, or supports
off. Its `failureReason` compares the estimate with the memory there was when the slice began, and is
`nil` when that wouldn't explain the error. You don't need to do anything to turn this on.

A slice that waits for another one to finish isn't stopped because your app comes close to its
limit. A Mac has no such limit for an app, so only the device's memory is watched there.

### Ask for more memory

On devices that allow it, the
[increased memory limit entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit)
(`com.apple.developer.kernel.increased-memory-limit`) raises your app's limit. Enable it for
your App ID in your developer account and add it to your app's entitlements. The extra memory
isn't guaranteed, so keep calling ``SlicingSession/estimate()``, which reads the limit as it
is now.

### Ease off when the device runs hot

Slicing keeps every core busy, which warms the device, and the system slows it down to cool
it. Lower ``SlicingSession/Configuration/maximumThreadCount`` when the device is hot or in Low
Power Mode:

```swift
let processInfo = ProcessInfo.processInfo
if processInfo.thermalState == .serious || processInfo.thermalState == .critical
    || processInfo.isLowPowerModeEnabled {
    configuration.maximumThreadCount = 2
}
```

The slice takes longer, but the device stays cooler and the rest of the app stays responsive.

### Measure

Each request and each engine stage is a signpost interval in the `SlicerKit` subsystem, so
Instruments shows where the time and memory go. Measure on the oldest device you support:
simulators say little about a phone's memory or speed.

## See Also

- <doc:SlicingInTheBackground>

# Choosing printer, process, and filament profiles

Load an engine's profiles, offer the ones that fit the printer, and move a configuration to
another engine.

## Overview

A slice combines three profiles: a ``PrinterProfile`` (the machine, its bed, nozzle, and
start and end G-code), a ``ProcessProfile`` (layer height, walls, infill, and speeds; what
PrusaSlicer calls print settings), and a ``FilamentProfile`` (temperatures, cooling, and
flow). Profiles stay in the engine's own format: the engine reads them and resolves their
inheritance, and SlicerKit presents them as one catalog, a ``ProfileLibrary``.

### Load the bundled profiles

Each engine package comes with a curated set of profiles:

```swift
let library = try await engine.bundledProfiles
```

The library indexes the profiles' names the first time you load it, which can take a moment
for a large catalog, and resolves inheritance only for the profiles a slice uses. Load it once
and keep it.

### Load profiles from a folder

Profiles people bring from the desktop, or that your app downloads and keeps, load from a
folder in the engine's format, such as OrcaSlicer's JSON profiles:

```swift
let library = try await engine.profiles(contentsOf: folderURL)
```

Each profile records where it came from in its ``PrinterProfile/source``, a
``ProfileSource``: the engine that read it, and the folder, or `nil` for the bundled
profiles. A session uses the source to load the same profiles again in its engine.

### Offer profiles that fit the printer

Processes and filaments say which printers they're meant for. Pick the printer first, then
list only what's compatible with it:

```swift
let printer = try library.printer(named: "Creality Ender-3 Pro 0.4 nozzle")
let processes = library.processes(for: printer)
let filaments = library.filaments(for: printer)
```

### Start with what the slicer recommends

A slicer's own profiles say what each printer starts with. Ask for it rather than looking for
words in the names, which every slicer writes differently:

```swift
if let process = library.defaultProcess(for: printer),
   let filament = library.defaultFilament(for: printer) {
    configuration = SlicingSession.Configuration(printer: printer, process: process, filament: filament)
}
```

When the profiles name nothing that fits, the answer is `nil`: show the list with nothing
picked. For a person who prefers a material, pass it, as in
`defaultFilament(for: printer, material: "PETG")`; the answer is a filament of that material or
nothing, never another one.

### Find a printer you saved

``ProfileLibrary/matchingPrinter(vendor:model:nozzleDiameter:)`` finds the slicer's profile for
a printer your app knows by make, model, and nozzle:

```swift
let vendor = "Creality", model = "Ender-3 Pro"
if let printer = library.matchingPrinter(vendor: vendor, model: model, nozzleDiameter: 0.4) {
    select(printer)
} else {
    let choices = library.printers(vendor: vendor, model: model)
    if choices.isEmpty {
        showNotCarried(model)   // This slicer doesn't carry the printer. Don't pick another.
    } else {
        offer(choices)          // It does, but the person has to choose.
    }
}
```

It answers only when exactly one profile fits. `nil` means that none does, or that several fit
equally: the slicer may have the printer with other nozzles, or one profile for each firmware.
``ProfileLibrary/printers(vendor:model:)`` lists them all, with any nozzle, and without a make
it lists every make that has the model. Only when that list is empty does the slicer not carry
the printer.

When your app doesn't know the nozzle, leave it out: the answer is the profile with 0.4 mm, or
the only one there is.

### Show the settings a choice comes with

``SlicingEngine/commonSettings(for:)`` gives the shared settings of a configuration, with
nothing on the plate:

```swift
let settings = try await engine.commonSettings(for: configuration)
settings[.layerHeight]   // .number(0.2)
settings[.supports]      // .choice("off")
settings[.brimWidth]     // nil: OrcaSlicer works out this profile's brim itself
```

A setting is missing when no shared value says what the profile does. Show it as the profile's
own, not as 0 or off.

### Look up a profile by name or identifier

``ProfileLibrary/printer(named:)``, ``ProfileLibrary/process(named:for:)``, and
``ProfileLibrary/filament(named:for:)`` accept a profile's name or its identifier, and throw
``ProfileLibrary/LookupError/notFound(kind:name:)`` when the library has no such profile for
that printer. Store the identifier, ``PrinterProfile/id``, to remember a person's choice: it's
stable within its library.

### Move a configuration to another engine

Engines name their profiles and settings differently, so a configuration belongs to one
engine's library. When the person switches engines, carry it over with
``SlicingSession/Configuration/carried(to:)``:

```swift
let otherLibrary = try await otherEngine.bundledProfiles
let (carried, report) = try configuration.carried(to: otherLibrary)

if !report.isLossless {
    for substitution in report.substitutions {
        print("\(substitution.kind): \(substitution.from) → \(substitution.to)")
    }
    print("Settings left behind:", report.droppedOverrides.keys.map(\.rawValue))
}
```

Carrying picks the printer of the same make and model
(``ProfileLibrary/matchingPrinter(for:)``), with the same nozzle when both profiles say;
then the process with the same name, or else the same layer height; and the filament with the
same name, or else the same material, preferring generic ones. Common settings carry as they
are. Engine-native overrides don't, because they name the old engine's settings; the
``SlicingSession/Configuration/CarryReport`` lists them along with every profile that changed.

When no one printer fits, carrying throws ``ProfileLibrary/LookupError/notFound(kind:name:)``.
Offer the other library's ``ProfileLibrary/printers(vendor:model:)`` then, as for a saved
printer.

Translating whole profiles between engines is lossy by nature. Show the report to the person
rather than switching silently.

## See Also

- <doc:CommonSettingsAndEngineSettings>
- <doc:ChoosingAnEngine>

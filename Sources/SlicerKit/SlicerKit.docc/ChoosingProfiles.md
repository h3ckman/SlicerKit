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
nothing, never another one. ``FilamentProfile/material`` says what a filament is made of. Read
that rather than the name: a slicer can call its plain TPU "Generic FLEX". A grade can be added,
as in `"PLA Silk"`. Ask with the slicer's word for the material: OrcaSlicer lists nylon as "PA",
so `"Nylon"` finds nothing there.

### Draw the printer's bed

``PrinterProfile/bedOutline`` has the corners of the area the printer prints on, in the
printer's own coordinates, and ``PrinterProfile/printableHeight`` how tall a print can be, both
in millimeters:

```swift
if let outline = printer.bedOutline, let center = printer.bedCenter {
    drawBed(outline.map { $0 - center })   // around the point a model's transform is relative to
}
```

Don't take the bed to start at zero: the Creality CR-6 SE's runs from 5 to 230 mm. What's in the
G-code is in the printer's coordinates, and a ``Plate/Model/transform`` is relative to
``PrinterProfile/bedCenter``. All of these are `nil` when the slicer's profiles don't say: ask
the person for the size, and don't draw another printer's bed.

``PrinterProfile/thumbnails`` has the pictures the printer's screen shows, ready to set as the
configuration's ``SlicingSession/Configuration/thumbnails``.

### Find a printer you saved

When a person has chosen a printer, save the name of its profile beside the make, the model, and
the nozzle, and look for that name first. Make, model, and nozzle alone often fit several
profiles: in PrusaSlicer 3.0 that's so for 136 of 170 printers. An app that saved only those
would have to ask again every time it opens the printer.

For a printer without a saved name, or whose name is gone from the profiles,
``ProfileLibrary/matchingPrinter(vendor:model:nozzleDiameter:)`` finds the profile by make, model,
and nozzle:

```swift
if let profileName = saved.profileName, let printer = try? library.printer(named: profileName) {
    select(printer)
} else if let printer = library.matchingPrinter(vendor: saved.make, model: saved.model,
                                                nozzleDiameter: saved.nozzle) {
    select(printer)
} else {
    let choices = library.printers(vendor: saved.make, model: saved.model)
    offer(choices.isEmpty ? library.printers : choices)   // The person has to choose.
}
```

It answers only when exactly one profile fits. `nil` means that none does, or that several fit
equally: the slicer may have the printer with other nozzles, or one profile for each firmware.
``ProfileLibrary/printers(vendor:model:)`` lists them all, with any nozzle, and without a make
it lists every make that has the model. Both also find a profile by the other models it stands
for (``PrinterProfile/otherModelNames``).

An empty list means that no profile has this name, which isn't always that the slicer lacks the
printer: it may call it something else. "Ender-5 Pro" finds nothing in OrcaSlicer, which calls it
"Ender-5 Pro (2019)". So say that you didn't find it, offer every printer, and don't pick one.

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
that printer. The identifier, such as ``PrinterProfile/id``, is stable within its library; the
name is what another slicer's library may have too.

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
same name, or else the same material, preferring generic ones. A filled filament goes to one with
the same filler, or else to a plain one, or else to one with another filler. Common settings
carry as they are. Engine-native overrides don't, because they name the old engine's settings; the
``SlicingSession/Configuration/CarryReport`` lists them along with every profile that changed.

When no one printer fits, carrying throws ``ProfileLibrary/LookupError/notFound(kind:name:)``.
Offer the other library's ``ProfileLibrary/printers(vendor:model:)`` then, or every printer when
that's empty, as for a saved printer. Several fit equally when a printer takes a plain and a
high-flow nozzle of the same size, for one. Carry with the one the person picks, using
``SlicingSession/Configuration/carried(to:for:)``:

```swift
let (carried, report) = try configuration.carried(to: otherLibrary, for: picked)
```

Leave the old printer in `configuration`, so that the report can name it. With either call, a process
or filament that the person hasn't picked yet stays open.

Translating whole profiles between engines is lossy by nature. Show the report to the person
rather than switching silently.

## See Also

- <doc:CommonSettingsAndEngineSettings>
- <doc:ChoosingAnEngine>

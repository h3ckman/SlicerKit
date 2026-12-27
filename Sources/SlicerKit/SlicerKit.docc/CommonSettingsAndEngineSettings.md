# Common settings and engine settings

Change the everyday settings in words every engine understands, and reach any engine setting
when you need it.

## Overview

Every engine names its settings its own way: OrcaSlicer's sparse infill density is
`sparse_infill_density`, PrusaSlicer's is `fill_density`. SlicerKit gives you two ways to
change settings on top of the profiles:

- **Common settings** (``CommonSetting``) mean the same in every engine. Each engine's
  settings schema maps them to its own keys, so a configuration keeps its intent when the
  person switches engines.
- **Engine settings** (``SettingKey``) are the engine's own keys and values, for everything
  else the engine offers.

Settings apply in order: the profiles first, then
``SlicingSession/Configuration/common``, then ``SlicingSession/Configuration/overrides``.

### Set common settings

```swift
configuration.common[.layerHeight] = .millimeters(0.2)
configuration.common[.wallCount] = .count(3)
configuration.common[.infillDensity] = .percent(15)
configuration.common[.infillPattern] = .choice("gyroid")
configuration.common[.supports] = .choice("tree")
configuration.common[.nozzleTemperature] = .celsius(215)
```

SlicerKit defines thirteen common settings (``CommonSetting/allCases``):

| Common setting | Value |
|---|---|
| ``CommonSetting/layerHeight`` | Millimeters |
| ``CommonSetting/firstLayerHeight`` | Millimeters |
| ``CommonSetting/wallCount`` | A count |
| ``CommonSetting/topLayers`` | A count |
| ``CommonSetting/bottomLayers`` | A count |
| ``CommonSetting/infillDensity`` | A percentage |
| ``CommonSetting/infillPattern`` | A choice |
| ``CommonSetting/supports`` | A choice |
| ``CommonSetting/brimWidth`` | Millimeters around the outside of the print; 0 for none |
| ``CommonSetting/skirtLoops`` | A count; 0 for none |
| ``CommonSetting/seamPosition`` | A choice |
| ``CommonSetting/nozzleTemperature`` | °C |
| ``CommonSetting/bedTemperature`` | °C |

Choices use SlicerKit's own words, which each engine's schema maps to its values:

- Supports: `"off"`, `"normal"`, `"tree"`.
- Infill pattern: `"grid"`, `"lines"`, `"gyroid"`, `"honeycomb"`, `"cubic"`, `"triangles"`,
  `"concentric"`.
- Seam position: `"aligned"`, `"nearest"`, `"random"`, `"back"`.

A common setting may map to more than one key: OrcaSlicer splits supports into a switch,
`enable_support`, and a style, `support_type`. Setting ``CommonSetting/supports`` to
`.choice("off")` turns the switch off; `.choice("tree")` turns it on and picks the tree style.
A brim has a kind and a width: `.millimeters(5)` for ``CommonSetting/brimWidth`` picks an outer
brim that wide, and `.millimeters(0)` picks none, whatever kind the profile has.

### Set engine settings

For anything the common settings don't cover, set the engine's own keys. Values are strings in
the engine's format:

```swift
configuration.overrides["ironing_type"] = "top"
configuration.overrides["outer_wall_speed"] = "120"
```

Overrides name one engine's settings, so they don't survive a switch of engine:
``SlicingSession/Configuration/carried(to:)`` leaves them behind and lists them in its report.

### Build settings screens from the schema

``SlicingEngine/settingsSchema`` lists every setting an engine has, generated from the
engine's own option registry, so the labels, limits, and defaults are the engine's:

```swift
let schema = try await engine.settingsSchema
for group in schema.groups {
    for setting in group.settings where setting.mode == .simple {
        print(group.label, setting.label, setting.unit ?? "", setting.defaultValue ?? "")
    }
}

let infill = schema.settings(for: .infillDensity)    // the keys a common setting maps to
let speed = schema["outer_wall_speed"]                // one setting, if the engine has it
```

Each ``SettingsSchema/Setting`` has a ``SettingsSchema/Setting/kind``, limits, and, for an
enumeration, its ``SettingsSchema/Setting/options``. An option's
``SettingsSchema/Setting/Option/common`` says which common choice it means.

### Handle invalid settings

SlicerKit checks settings against the schema before the engine sees them, then asks the
engine to validate the whole configuration. Problems arrive as errors of the request, or are
thrown from ``SlicingSession/slice(_:with:configuration:to:)``:

- ``SlicingSession/Error/unknownSetting(_:)``: an override names a key the engine doesn't
  have.
- ``SlicingSession/Error/invalidSetting(_:reason:)``: a value is the wrong kind, outside the
  setting's limits, or not one of its choices, or the engine rejected it. The reason says why,
  in words you can show.
- ``SlicingSession/Error/unsupportedSetting(_:)``: the engine has no key for a common
  setting.

The engine's warnings about settings don't stop the slice. They arrive as
``SlicingSession/Output/warning(_:)`` outputs whose code is `setting:` followed by the key.

To check a configuration without slicing, process a
``SlicingSession/Request/resolvedSettings`` request. Its result,
``SlicingSession/ResolvedSettings``, is the flattened configuration the engine would slice
with, and its SHA-256, the same hash every ``GCodeFile`` records.

## See Also

- <doc:ChoosingProfiles>
- ``SettingsSchema``

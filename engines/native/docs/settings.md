# Settings and profiles (2026-12-10)

**Sources:** SlicerKit's common settings (`docs/engines.md` › *Common settings*) and the ABI's JSON
documents (`abi/schemas/`). Setting names follow SlicerKit's common vocabulary where one exists;
the rest are ours, named for what they mean.

## Settings
Values cross the ABI as strings (`config.schema.json`). Each setting has a key, a type, a unit, a
default, an optional range, a label, a mode (simple, advanced, expert), a group, and the common
setting it maps to. The registry in `sk-native/src/settings.rs` is the source; the ABI's
`settings_schema_json` is generated from it.

| Group | Keys |
|---|---|
| Printer | `gcode_flavor` (`klipper`, `marlin`), `bed_width`, `bed_depth`, `max_print_height`, `nozzle_diameter`, `max_speed_xy`, `max_speed_z`, `max_acceleration`, `square_corner_velocity`, `max_nozzle_temperature`, `max_bed_temperature`, `retraction_length`, `retraction_speed`, `retract_min_travel`, `z_hop`, `start_gcode`, `end_gcode` |
| Filament | `filament_diameter`, `filament_density`, `filament_flow`, `nozzle_temperature`, `bed_temperature`, `fan_speed`, `fan_off_first_layers` |
| Process | `layer_height`, `first_layer_height`, `line_width`, `wall_count`, `bottom_layers`, `top_layers`, `infill_density`, `spiral_vase`, `seam_position` (`aligned`, `rear`), `first_layer_speed`, `outer_wall_speed`, `inner_wall_speed`, `solid_infill_speed`, `travel_speed`, `label_objects` |

**What N0 slices:** walls-only (`infill_density = 0`, `top_layers = 0`, any `bottom_layers` as solid
bottom fill) and spiral vase. Any other value of `infill_density` or `top_layers` is
`SK_ERR_UNSUPPORTED` with a message naming the setting, so SlicerKit can fall back to Orca.

## Validation
- A value that doesn't parse as its type, or is outside its range, is an `error` issue.
- Cross-setting rules: `line_width` between `0.6 ×` and `2 ×` the nozzle; `layer_height` and
  `first_layer_height` at most `0.8 ×` the nozzle; `spiral_vase` needs `wall_count ≥ 1`; temperatures
  within the printer's maximums.
- An unknown key is an `error` issue (a typo must not slice silently).

## Profile files
A profile folder holds JSON files, one profile each:
```json
{ "type": "printer" | "process" | "filament", "id": "…", "name": "…", "vendor": "…",
  "model": "…", "default_process": "…", "default_filament": "…",
  "compatible_printers": ["…"], "settings": { "key": "value" } }
```
- `load_profiles` reads every `*.json` file in the folder (not recursive), sorted by file name, and
  returns the catalog. A malformed file is skipped with a warning; duplicate ids are an error.
- A printer's `default_process` and `default_filament` are the ids of the profiles it starts with.
  Both are optional. One that isn't in the folder, or isn't meant for the printer, is a warning, and
  the catalog says `null`.
- The catalog gives a printer's `bed_outline` from its `bed_width` and `bed_depth`, when the profile
  has both, and its `printable_height` from `max_print_height`. A setting's default isn't the
  profile's word, so without them the catalog says `null`.
- `resolve_profiles` starts from the registry defaults, then applies the printer, the process, the
  first filament, then the overrides (each must be a known key). The result is a flat map of every
  key with its value as a string. Multiple filaments are `SK_ERR_UNSUPPORTED` in N0.
- The CLI takes the same files: `--profile <file>` any number of times (applied in order) and
  `--set key=value`.

# Our own profile library (planned)

_Status: planned (Alex, 2026-12-10; Forge D-44). Not built yet. Today each engine package reads its own upstream profiles ([`../engines.md`](../engines.md) › Profiles and G-code dialects); this is the library that replaces that for our own engine and feeds the others._

## The idea
Thousands of printer, material and quality profiles already exist in the open slicers, tuned by vendors and communities over a decade of real prints. Their **settings mean nearly the same thing** across the Slic3r family (PrusaSlicer, Bambu Studio and OrcaSlicer share libslic3r's ancestry, with keys renamed here and there), and Cura's map onto them too. So we build **one engine-neutral library** from all of them: every value with its sources, merged where sources agree, and exported to whatever engine slices (Orca JSON, PrusaSlicer YAML, our own engine's native format).

## The sources (checked 2026-12-10)
| Source | What's in it | Size | Licence |
|---|---|---|---|
| OrcaSlicer `resources/profiles` | Machines, processes, filaments, JSON with `inherits` chains | 72 vendors, ~12,000 files | AGPL-3.0 (the repo's) |
| Bambu Studio `resources/profiles` | The same format, Bambu and a few vendors | — | AGPL-3.0 |
| [PrusaSlicer-settings](https://github.com/prusa3d/PrusaSlicer-settings) | PrusaSlicer 2.x's INI vendor bundles, versioned; 3.0 doesn't load them as they are | 36 vendors in `live/` | AGPL-3.0 |
| Cura `resources/definitions`, `quality`, `intent`, `variants` | Machine definitions with inheritance; quality and intent profiles; nozzle variants | 706 definitions; 740 settings in `fdmprinter.def.json` | LGPL-3.0 |
| [Ultimaker/fdm_materials](https://github.com/Ultimaker/fdm_materials) | Material profiles (`.xml.fdm_material`) with GUIDs: temperatures, flow, density, diameter, per-printer overrides | ~280 materials from ~30 brands | **CC0-1.0** (public domain) |
| Our own print records (Forge D-41, opt-in) | Real outcomes per printer, material and setting | Grows with users | Ours (CC BY 4.0, anonymised) |

## What we take, and what we don't
- **Take: facts.** Bed size and shape, kinematics, firmware flavour, nozzle and filament diameters, speed and acceleration limits, temperatures, retraction, flow and pressure-advance values, densities. Facts aren't protected by copyright in the US. The EU has a separate database right over substantial extraction from a database, so we take from many sources, record provenance, and validate rather than mirror any one database. **A lawyer reads this plan before the library ships.**
- **Take freely:** `fdm_materials` (CC0).
- **Don't take: expression.** Start and end G-code, macros, comments, descriptions and naming schemes are written by people and stay with their licences. We write our own start/end templates per firmware (Klipper `PRINT_START`-style macros, Marlin, RepRapFirmware), with the user's own macros preferred.
- **Never copy code** from the slicers that read these files ([`../native-engine.md`](../native-engine.md) is clean-room).

## The schema: layers, from Cura's container stack
Cura's best idea for profiles is a stack where each layer overrides the one below. Ours:

| Layer | Holds | Example |
|---|---|---|
| **Machine** | Geometry, kinematics, firmware flavour, limits, start/end template | Creality Ender-3 Pro on Klipper |
| **Variant** | Nozzle size and type, hotend | 0.4 mm brass |
| **Material** | Temperatures, flow, PA, cooling, density, cost | Generic PLA+ (from `fdm_materials` + Orca + Prusa, merged) |
| **Quality** | Layer height and the settings that follow from it | 0.12 mm detail |
| **Intent** | What the print is for | Visual, Engineering, Draft (Cura's intents) |
| **User** | Your overrides and calibration results | PA 0.045 from Forge's calibration |

Keys are **SlicerKit's common settings** ([`../engines.md`](../engines.md) › Common settings), extended to cover everything the sources share, plus namespaced extensions for what only one engine has (`orca.*`, `prusa.*`, `cura.*`). **Derived settings are expressions**, Cura-style (`wall_line_width = 1.05 * nozzle_diameter`), so changing the nozzle updates what depends on it, and our engine knows which stages to re-run.

## The pipeline
1. **Importers** (one per source) resolve inheritance and read values with their source, version and file.
2. **Normalise** to our keys and units (mm, mm/s, °C, %); keep a mapping table per source, versioned.
3. **Merge with confidence:** where sources agree, high confidence; where they disagree, keep all values and pick by a rule (the vendor's own profile wins for its machine; the majority otherwise), flagged for review.
4. **Our library** in this repo (`profiles/`, data CC BY 4.0, tools MPL-2.0), one file per machine, material and preset, with provenance.
5. **Exporters** write Orca JSON and PrusaSlicer YAML for the engine packages, and our own engine's format, so every engine slices from the same library.
6. **Validation:** schema checks, round-trips (import → export → import), golden slices on the scoreboard, and later the opt-in print records adjusting defaults (Forge D-41).

## Settings → G-code: learning what profiles actually do
Profiles say what people set; G-code shows what the printer is told. Studying the two together, at scale, tells us what every setting really means in each engine, which keys are truly equivalent across engines, and which profiles are known to print well. It's black-box work on the slicers' **output**, so it stays on the right side of the clean-room line ([`../native-engine.md`](../native-engine.md)).

**The corpus**
- Every profile in the open sources above, resolved.
- **Claimed-working profiles from the community:** print profiles attached to models on catalogue sites (through official APIs only, Forge D-33), profiles shared in slicer communities, Klipper start/end macros people publish. Facts and outcomes only, with source and licence recorded.
- **Our own reference models** (calibration cube, overhang and bridge tests, thin walls, a support-heavy part, a 28 mm mini), released openly so others can reproduce the runs.
- **Outcomes:** test prints on Alex's Ender, then opt-in print records from users (Forge D-41), joining a profile to "it printed well" or "it failed, and how".

**The runs**
- Each engine's own command line, headless and unmodified (OrcaSlicer, PrusaSlicer, CuraEngine), slicing models × profiles, in CI or on a Mac, nightly or on demand. Same version as we ship, recorded with every result.
- **One-setting sweeps:** change one key at a time and diff the G-code, to see exactly what it touches.

**What we measure in the G-code** (with GCodeKit): line widths and flow per feature (from extrusion over distance), speeds, accelerations and jerk or square-corner velocity (`M204`, `SET_VELOCITY_LIMIT`), temperatures and fan by layer, retraction, z-hop and wipes, pressure-advance commands, seam positions, travel length and path order, layer times, extrusion totals by feature, and the start/end sequence.

**What it produces**
1. **A settings dictionary:** for each key, what it changes in G-code, its units and interactions, and its equivalents in the other engines, confirmed by matching effects rather than by name. It makes the mapping tables (P0) evidence-based.
2. **Consensus values with evidence:** which settings the profiles known to work actually converge on, per printer class and material.
3. **A specification for our engine:** "with these settings, the printer receives these instructions", which becomes conformance tests on the scoreboard (Forge D-41).
4. **An open dataset** (CC BY 4.0) and the tooling (MPL-2.0), so the community can add profiles, models and results, and get credit.

| Phase | Scope |
|---|---|
| P0 | Mapping tables: Orca ↔ PrusaSlicer ↔ Cura ↔ common settings, generated where possible (Orca's CLI tables, Prusa's `PrintConfig`, Cura's `fdmprinter.def.json`) and reviewed |
| P0b | Settings → G-code: reference models, the CLI runner across engines, GCodeKit measurements, one-setting sweeps; the first settings dictionary |
| P1 | Materials first: `fdm_materials` (CC0) merged with Orca and Prusa filament values for the common materials |
| P2 | Machines: geometry and limits for every printer in the three sources, merged; our own start/end templates per firmware |
| P3 | Quality and intent presets of our own, from the consensus of sources, checked by test prints on Alex's Ender and the scoreboard |
| P4 | Exporters to Orca and PrusaSlicer; then the native engine's format |

## Open questions
- The EU database right and AGPL-licensed data: lawyer review before shipping (above).
- Naming: keep vendor and model names as facts; never imply endorsement.
- How Forge presents it: profiles picked by machine, nozzle, material and intent, with every value showing where it came from.

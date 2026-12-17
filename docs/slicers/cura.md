# Cura: what it does well, and what we take from it

_Researched 2026-12-10. Part of [the slicer family](README.md). Cura is the other big open lineage (Legacy Cura 2011 → CuraEngine 2013 → UltiMaker Cura; [`history.md`](history.md)) and the biggest source of the algorithms everyone else adopted ([`algorithms.md`](algorithms.md)). CuraEngine is AGPL-3.0, the app LGPL-3.0: we learn from its design and behaviour, never copy its code._

## What Cura does better than anyone
| Strength | What it is | Why it matters |
|---|---|---|
| **Research-driven algorithms** | Arachne walls, Lightning infill and tree supports started in Cura and spread to PrusaSlicer, Bambu and Orca | The field's R&D lab; UltiMaker funds it |
| **A declarative settings model** | One schema (`fdmprinter.def.json`): **740 settings**, **357 with value formulas** (derived from other settings), **550 with enabled conditions**, **300 settable per model**; 706 machine definitions inherit from it | Settings as a dependency graph: the UI is generated from it, derived values update themselves, and an engine can know what a change affects |
| **The container stack** | Machine → variant (nozzle) → material → quality → **intent** (Visual, Engineering, Draft) → user changes, each layer overriding the one below | Clear provenance of every value; easy "reset to profile"; the model for our profile library ([`../engines/profiles.md`](../engines/profiles.md)) |
| **Progressive disclosure** | "Recommended" mode (a few sliders) and "Custom" mode with visibility levels: basic, advanced, expert, all; search across settings | Beginners and experts in one app |
| **Material profiles as a standard** | `fdm_materials`: XML profiles with GUIDs, brand, density, per-printer overrides; **public domain (CC0)**; NFC spools on UltiMaker printers carry the GUID | A shared identity for a spool; the cleanest data source for our materials |
| **Mesh-based modifiers** | Per-model settings, support blockers, infill meshes, cutting meshes, anti-overhang meshes | Placing a shape to change settings in a region, intuitive on a touch screen |
| **Engine plugins** | Since Cura 5.5 (2023), engine "slots" can be replaced by plugins over gRPC; Gradual Flow shipped first ([discussion](https://github.com/Ultimaker/Cura/discussions/15629), [5.5.0](https://github.com/Ultimaker/Cura/releases/tag/5.5.0)) | Extending the engine without forking it, in any language |
| **Engine in its own process** | The app talks to CuraEngine over a protocol (Arcus/protobuf) | A crash or memory blow-up in slicing doesn't take down the app |
| **Travel and surface details** | Combing (travel stays inside the part), coasting, Z-seam control, "make overhang printable", mould mode, spiralize | Many small print-quality tools, well documented |
| **Ecosystem** | Marketplace (plugins and materials), Digital Factory (cloud fleets), one of the largest user bases | Distribution and data |

## Where Cura is weaker
- Fewer calibration tools built in than Orca (plugins fill the gap).
- Printer networking centred on UltiMaker hardware and OctoPrint plugins; Klipper support comes from plugins.
- A big Python/Qt app; slicing is fast, the app less so on modest machines.
- Its derived-value formulas are Python, evaluated by the front end: the engine alone can't resolve a profile (the reason Forge didn't pick CuraEngine for the hub, `forge/docs/research/landscape.md` §D).

## What we take
| From Cura | Into |
|---|---|
| Settings as a graph with expressions and conditions | Our engine's settings layer and SlicerKit's settings schema: the inspector is generated, derived values update, and the incremental engine re-runs only what a change touches ([`../engines/native.md`](../engines/native.md)) |
| The container stack and intents | Our profile library's layers ([`../engines/profiles.md`](../engines/profiles.md)); Forge's slice screen shows which layer each value came from |
| Recommended vs Custom, visibility levels, search | Forge's slice screen: common settings first, then all settings by level (already the plan in Forge's `ui-design.md`) |
| `fdm_materials` (CC0) | The first source of our material library |
| Mesh modifiers and support blockers | Forge's Workspace tools for regions, on touch and Pencil |
| Engine plugins over a protocol, engine in its own process | Our engine: stages as replaceable slots; on Android, slicing in a separate process (already in Forge's `platforms.md`) |
| Research-to-product discipline | Implement from papers ([`algorithms.md`](algorithms.md)) and measure on the scoreboard |

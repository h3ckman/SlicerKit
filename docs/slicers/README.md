# The slicer family

_What we've learned about the slicers SlicerKit builds on and competes with: where they came from, how they relate, what each does well, and what that means for our own engine. Researched 2026-12-10; refreshed now and then. Details: [`history.md`](history.md) (fork by fork, with git evidence), [`algorithms.md`](algorithms.md) (where the big ideas came from), [`cura.md`](cura.md) (what Cura does best and what we take), [`closed-source.md`](closed-source.md) (proprietary, mobile and cloud slicers)._

## In one minute
- **Two families dominate open-source FDM slicing.** The **Slic3r line** (2011 → PrusaSlicer → Bambu Studio → OrcaSlicer → a wave of vendor forks) and the **Cura line** (2011 → CuraEngine → UltiMaker Cura). Both trace back to Skeinforge, the RepRap-era Python slicer.
- **Every engine in the Slic3r line is still libslic3r,** a C++ port (begun 2013) of a 2011 Perl program, now ~349,000 lines in Orca. It's very good and very hard to move to new platforms.
- **Ideas spread across both families** because they share open licences: Cura gave the others Arachne walls, Lightning infill and organic supports; Orca gave them calibration tools and scarf seams.
- **Printer makers now ship rebranded Orca forks** (Creality, Snapmaker, Elegoo, Flashforge, Anycubic); the AGPL keeps them public.
- **Closed slicers have mostly lost the hobby market;** the money moved to services, content and hardware lock-in.
- **Nobody publishes a slicing engine built for phones and browsers.** That's SlicerKit's opening, first with Orca's engine and then with our own.

## The family tree
```mermaid
flowchart LR
  SF["Skeinforge<br/>2008, Python"] --> S3["Slic3r<br/>2011, Perl → C++"]
  SF --> LC["Legacy Cura<br/>2011–12"]
  S3 --> PE["Slic3r Prusa Edition<br/>2016"] --> PS["PrusaSlicer<br/>2019 · 2.9.8 / 3.0 alpha"]
  PS --> SS["SuperSlicer<br/>2018"]
  PS --> BS["Bambu Studio<br/>2022"]
  BS --> OS["OrcaSlicer<br/>2022 (as BambuStudio-SoftFever) · 2.5.3"]
  BS --> QS["QIDI Studio"]
  OS --> VF["Vendor forks: Creality Print 5–7,<br/>Snapmaker Orca, ElegooSlicer,<br/>Orca-Flashforge, Anycubic Slicer Next"]
  OS --> OC["OrcaCore (ours): Orca's core<br/>per platform → SlicerKitOrca"]
  LC --> CE["CuraEngine<br/>2013, C++"] --> UC["UltiMaker Cura<br/>2014 → 5.14"]
  CE --> MS["MatterSlice / MatterControl"]
  KM["Kiri:Moto<br/>independent, JS, browser"]
```

## Timeline
| Year | What happened |
|---|---|
| 2008 | Skeinforge (Enrique Perez) slices for the RepRap community |
| 2011 | Slic3r (Alessandro Ranellucci, Perl); Legacy Cura (David Braam) |
| 2013 | Slic3r starts its C++ core (libslic3r); CuraEngine (C++) replaces Skeinforge inside Cura; Simplify3D founded |
| 2016 | Prusa forks Slic3r as Slic3r Prusa Edition |
| 2017 | Cura's front end moves from AGPL to LGPL; Simplify3D 4's variable settings |
| 2019 | PrusaSlicer 2.0, with open resin (SLA) slicing |
| 2020 | The Arachne paper; ArcWelder |
| 2021–22 | Cura ships Lightning infill and Arachne; PrusaSlicer 2.5 ports both |
| 2022 | Bambu Studio forks PrusaSlicer (with a closed network plugin); SoftFever forks Bambu Studio |
| 2023 | OrcaSlicer named; its calibration suite; organic supports spread from Cura |
| 2024 | Orca 2.0's scarf seams spread to Bambu and Prusa; vendors ship Orca forks |
| 2025 | Bambu's "Authorization Control" routes third-party slicers through Bambu Connect |
| 2026 | The Software Freedom Conservancy says Bambu's closed plugin violates the AGPL; Orca 2.4–2.5 (Orca Cloud, Python plugins, belt printers); PrusaSlicer 3.0 alpha (Lua plugins); Simplify3D 6 goes subscription; hobby iOS ports of Orca appear |

## Engines compared
● has it · ◐ partly · ○ no · ? not checked. Engines, not apps.

| | PrusaSlicer | Bambu Studio | OrcaSlicer | CuraEngine / Cura | Kiri:Moto | Simplify3D 6 | Our engine (planned) |
|---|---|---|---|---|---|---|---|
| Licence | AGPL | AGPL (+ closed plugin) | AGPL | AGPL engine, LGPL app | MIT | Closed, subscription | MPL-2.0 |
| Language | C++ | C++ | C++ (+ Python plugins) | C++ (+ Python app) | JavaScript | C++ (unverified) | Rust favoured, or Swift |
| Core size | ~216k lines | ? | ~349k lines | ~94k lines | ? | — | Small by design |
| Variable-width walls (Arachne) | ● | ● | ● | ● (origin) | ? | ? | Later milestone |
| Tree / organic supports | ● | ● | ● | ● (origin) | ◐ | ● | Later milestone |
| Lightning infill | ● | ● | ● | ● (origin) | ? | ? | From the paper |
| Adaptive layers | ● | ● | ● | ● | ? | ● | ● (fits incremental) |
| Arc fitting | ● | ● | ● | ◐ (plugins) | ? | ? | ● |
| Scarf seams | ● | ● | ● (origin) | ? | ? | ? | ● |
| Calibration prints | ◐ (3.0 alpha) | ◐ | ● (the best) | ◐ (plugins) | ? | ○ | Our own, from firmware docs |
| Plugins | ◐ (Lua, 3.0 alpha) | ○ | ● (Python, 2.5) | ● (Python) | ? | ○ | Later |
| In the browser | ◐ (Wasm ports) | ○ | ◐ (Wasm ports) | ◐ (Wasm ports) | ● | ○ | ● (Wasm) |
| On a phone, on device | ◐ (SliceBeam, Android) | ○ | ◐ (hobby iOS ports; SlicerKitOrca) | ○ | ◐ (browser) | ○ | ● (the point) |
| Incremental re-slicing | ◐ (per step, whole object) | ◐ | ◐ | ○ | ? | ◐ (supports edited without re-slicing) | ● (per stage and layer, while dragging) |

## What each got right
- **PrusaSlicer:** engineering discipline, a clean history, open resin slicing, and the paint-on tools (supports, seams, multi-material).
- **Bambu Studio:** a polished, opinionated experience for one ecosystem; the cost is the closed networking and lock-in.
- **OrcaSlicer:** community speed (1,300 PRs in one release), calibration built in, broad printer support. The de facto standard for open printers today.
- **Cura:** research-driven algorithms the whole field adopted; settings as a graph of formulas and conditions; the machine → material → quality → intent stack; public-domain material profiles; engine plugins. Details: [`cura.md`](cura.md).
- **Kiri:Moto:** proof that a slicer can live entirely in a browser.
- **Simplify3D:** per-region control and support editing years before the open slicers.

## What it means for SlicerKit and our engine
1. **Build on Orca now** (SlicerKitOrca, via [OrcaCore](https://github.com/h3ckman/OrcaCore)): it's the engine most open-printer users trust and most vendors fork, and its changes for new platforms can go upstream.
2. **Our own engine has to be different in kind, not a younger libslic3r** ([`../engines/native.md`](../engines/native.md)): clean-room and dual-licensed (AGPL-3.0 or commercial, so it can ship in store builds), small, fast on any device, and incremental, so previews update while you drag a setting. No engine in either family is built that way.
3. **Implement from papers, not code** ([`algorithms.md`](algorithms.md)): clean-room, with a written spec per algorithm.
4. **Measure everything in public** (the scoreboard, Forge D-41): prints and numbers, not claims.
5. **Don't try to sell the slicer** ([`closed-source.md`](closed-source.md)): Simplify3D and KISSlicer show where that goes. SlicerKit stays free; Forge earns from what surrounds slicing (Forge D-38).

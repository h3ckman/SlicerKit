# History: from Skeinforge to OrcaSlicer and its vendor forks

_Researched 2026-12-10. Part of [the slicer family](README.md). Repository dates, first commits, parents and licences come from the GitHub API; everything else from release notes, papers and project pages, linked inline. (unverified) marks what we couldn't confirm from a primary source. Stars and last pushes are as of 2026-12-10._

## The Slic3r line

| Repo | Created | First commit | Licence | Stars | State |
|---|---|---|---|---|---|
| [slic3r/Slic3r](https://github.com/slic3r/Slic3r) | 2011-09-01 | `55a523e1fa` "Initial import", Alessandro Ranellucci | AGPL-3.0 | 3.7k | Dormant: last release 1.3.0 (2018), last code 2022 |
| [prusa3d/PrusaSlicer](https://github.com/prusa3d/PrusaSlicer) | 2016-03-01 | the same `55a523e1fa`: Slic3r's full history | AGPL-3.0 | 9.6k | Active |
| [supermerill/SuperSlicer](https://github.com/supermerill/SuperSlicer) | 2018-01-08 | Slic3r's history (GitHub fork of PrusaSlicer) | AGPL-3.0 | 4.3k | Semi-active: no stable release since 2.5.59.13 (2024) |
| [bambulab/BambuStudio](https://github.com/bambulab/BambuStudio) | 2022-07-08 | `069f3a3806` "Initial commit", **squashed: no Prusa history** | AGPL-3.0 | 5.4k | Active |
| [OrcaSlicer/OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer) | 2022-07-16 | **two root commits:** Slic3r's (2011) and Bambu's (2022) | AGPL-3.0 | 16.9k | Very active |

**Slic3r (2011).** Alessandro Ranellucci's first commit called it an STL-to-G-code translator "like Enrique's Skeinforge" ([README at 55a523e](https://github.com/slic3r/Slic3r/blob/55a523e1fa/README.markdown)). Written in Perl, dual-licensed, then AGPLv3 only from 2012-01-18 ([`ce4aca0b29`](https://github.com/slic3r/Slic3r/commit/ce4aca0b29)). The move to C++ began 2013-06-22 with "New XS framework for C and C++ code" ([`9d27b5e4a7`](https://github.com/slic3r/Slic3r/commit/9d27b5e4a7)): the seed of **libslic3r**, which every engine in this line still is.

**Slic3r Prusa Edition (2016) → PrusaSlicer (2019).** Prusa's [1.30.0](https://github.com/prusa3d/PrusaSlicer/releases/tag/version_1.30.0) (2016-06-20) is "based on … Slic3r 1.30.0-dev, with minor modifications"; "Prusa Edition" from [1.31.2](https://github.com/prusa3d/PrusaSlicer/releases/tag/version_1.31.2); renamed **PrusaSlicer** at [2.0.0](https://github.com/prusa3d/PrusaSlicer/releases/tag/version_2.0.0) (2019-05-20, also its open SLA/resin mode). Milestones:

| Version | Date | What arrived |
|---|---|---|
| 2.2 | 2020-03 | SLA hollowing, third-party vendors, automatic variable layer height |
| 2.3 | 2021-01 | Paint-on supports and seams, ironing, monotonic infill |
| 2.4 | 2021-12 | Multi-material painting, fuzzy skin (from Cura) |
| 2.5 | 2022-09 | Arachne walls and Lightning infill (both from Cura) |
| 2.6 | 2023-06 | Organic supports (from Cura's tree supports), Printables downloads |
| 2.7 | 2023-11 | Arc fitting (from ArcWelderLib), binary G-code |
| 2.8 | 2024-06 | Prusa Connect, new G-code viewer |
| [2.9](https://github.com/prusa3d/PrusaSlicer/releases/tag/version_2.9.0) | 2024-12 | Multiple beds, scarf seams, a Printables tab |
| [2.9.8](https://github.com/prusa3d/PrusaSlicer/releases/tag/version_2.9.8) | 2026-12-10 | Latest stable |
| [3.0 alpha](https://github.com/prusa3d/PrusaSlicer/releases/tag/version_3.0.0-alpha11) | 2026-09 → | Rewritten architecture and UI, project tabs, per-bed configurations, calibration tools, **Lua plugins**, offline mode; stays AGPL by choice |

**SuperSlicer (2018).** supermerill's fork of PrusaSlicer ([first release](https://github.com/supermerill/SuperSlicer/releases/tag/supermerill_v1.41a2), 2018-07-26, "Slic3r++"; renamed [2020](https://github.com/supermerill/SuperSlicer/releases/tag/2.2.51)): the "every setting exposed" slicer and a source of calibration ideas for others. Commits continue in 2026, but no stable release since 2024.

**Bambu Studio (2022).** Published 2022-07-08 as one squashed commit, so there's no fork point in git. Its README says it's based on PrusaSlicer and also credits SuperSlicer and ArcWelderLib. The source contains Prusa's Lightning infill (Prusa master, Dec 2021) but not Arachne (Prusa master, June 2022), so it **forked from Prusa master between 2.4 and 2.5** (our inference). Bambu added Arachne "from PrusaSlicer" in [1.2](https://github.com/bambulab/BambuStudio/releases/tag/v1.2.0.9) (2022-09). Its printer networking is a **closed plugin** loaded by the AGPL app (README: "based on non-free libraries"). Since January 2025, Bambu's firmware routes third-party slicers through Bambu Connect ([Bambu](https://blog.bambulab.com/firmware-update-introducing-new-authorization-control-system-2)).

**The 2026 AGPL dispute.** Bambu pushed a developer to take down an OrcaSlicer fork that restored BambuNetwork access ([Tom's Hardware](https://www.tomshardware.com/3d-printing/developer-re-enables-3d-printer-features-that-bambu-lab-disabled-firm-promptly-threatens-legal-action-orcaslicer-bambulab-project-now-shuttered)). On 2026-05-18 the [Software Freedom Conservancy](https://sfconservancy.org/news/2026/may/18/bambu-studio-3d-printer-agpl-violation-response/) said withholding the networking library's source violates AGPLv3 and launched **baltobu** (a reverse-engineered networking library plus Orca and Bambu Studio forks); its [fundraiser succeeded](https://sfconservancy.org/news/2026/jul/16/software-right-to-repair-baltobu-fundraiser-succes/) in July. [FULU-Foundation/OrcaSlicer-bambulab](https://github.com/FULU-Foundation/OrcaSlicer-bambulab) (7.2k stars) restores BambuNetwork support. Reports that Bambu backtracked are secondary ([Notebookcheck](https://www.notebookcheck.net/Bambu-Lab-backtracks-after-SFC-accuses-company-of-AGPL-violations-and-legal-threats.1303904.0.html)); no court ruling.

**OrcaSlicer (2022).** SoftFever's fork started as **BambuStudio-SoftFever** ([v1.0.10-sf2](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v1.0.10-sf2), 2022-07-18) and kept merging Bambu upstream for a while; renamed **OrcaSlicer** at [1.5.0](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v1.5.0) (2023-03-17); moved from `SoftFever/` to the `OrcaSlicer` org between late 2025 and February 2026 (exact date unverified). Its repo carries both Slic3r's and Bambu's history.

| Version | Date | What arrived |
|---|---|---|
| 1.4.1 | 2023-01 | The calibration suite (flow, pressure advance; temperature tower in 1.4.5) |
| 1.6 | 2023-04 | Native Klipper exclude-object |
| 1.7 | 2023-09 | Organic supports (from Prusa) |
| [2.0](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v2.0.0) | 2024-03 | **Scarf seams** (first in a mainstream slicer) |
| 2.3.1 | 2025-10 | Input shaping and junction deviation calibration |
| [2.4](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v2.4.0) | 2026-06 | Orca Cloud (optional profile sync and sharing), Z anti-aliasing |
| [2.5](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v2.5.0) | 2026-11 | Python plugins, belt printers, the Design tab; "nearly 1,300 PRs by more than 180 contributors" |
| 2.5.3 | 2026-11-28 | What SlicerKitOrca built until 0.3.0 |
| 2.5.4 | 2026-12-14 | Latest; what SlicerKitOrca builds (through [OrcaCore](https://github.com/h3ckman/OrcaCore)) |

## The vendor forks
Most printer makers now ship a rebranded fork of Orca or Bambu Studio, with their profiles, branding and cloud.

| Fork | Parent | Since | Source | Active |
|---|---|---|---|---|
| [Creality Print](https://github.com/CrealityOfficial/CrealityPrint) 5–7 | OrcaSlicer (4.x was CuraEngine-based) | 2024 | Public, AGPL | Yes (7.3.3, Nov 2026) |
| [Snapmaker Orca](https://github.com/Snapmaker/OrcaSlicer) | OrcaSlicer | 2024 | Public | Yes (2.4.2) |
| [ElegooSlicer](https://github.com/elegooofficial/ElegooSlicer) | OrcaSlicer | 2024 | Public | Yes |
| [Orca-Flashforge](https://github.com/FlashForge/Orca-Flashforge) | OrcaSlicer | 2024 | Public | Yes |
| [Anycubic Slicer Next](https://github.com/ANYCUBIC-3D/AnycubicSlicerNext) | OrcaSlicer | repo only from 2026-01 | Late | Repo quiet |
| [QIDI Studio](https://github.com/QIDITECH/QIDIStudio) | **Bambu Studio** (a sibling of Orca) | 2024 | Public | Yes |
| [QIDISlicer](https://github.com/QIDITECH/QIDISlicer), [Flsun Slicer](https://github.com/Flsun3d/FlsunSlicer) | PrusaSlicer | 2023–24 | Public | Quiet |
| Sovol, MingDa Orca forks | OrcaSlicer | 2024–25 | Public (Sovol's has no licence file) | Mixed |

## The Cura line
- **Legacy Cura** ([daid/LegacyCura](https://github.com/daid/LegacyCura), first commit 2011-12-13, AGPLv3): David Braam's Python app, first driving a modified Skeinforge ([RepRap wiki](https://reprap.org/wiki/Cura)).
- **CuraEngine** ([Ultimaker/CuraEngine](https://github.com/Ultimaker/CuraEngine), first commit 2013-01-11): the C++ engine, AGPLv3 since May 2013 and still. Replaced Skeinforge in Cura from June 2013.
- **Ultimaker Cura** (new front end, first commit 2014-11-10, on the Uranium framework): **relicensed from AGPLv3 to LGPLv3 on 2017-09-28** (front end and Uranium; the engine stayed AGPL). UltiMaker Cura 5.0 (2022-05) brought Arachne; latest [5.14.1](https://github.com/Ultimaker/Cura/releases/tag/5.14.1) (2026-12-08).
- **Forks:** Cura LulzBot Edition → [CuraLE](https://github.com/lulzbot3d/CuraLE); Creality Slicer (Cura 4.8) and Creality Print 4.x (CuraEngine); [MatterSlice](https://github.com/MatterHackers/MatterSlice), a C# port of CuraEngine inside MatterControl.

## Others
| Tool | Facts |
|---|---|
| Skeinforge | Enrique Perez, 2008 (Art of Illusion plug-in, then Python); the RepRap-era ancestor of both Slic3r and Cura; unmaintained |
| [Kiri:Moto](https://github.com/GridSpace/grid-apps) | Stewart Allen (Grid.Space), JavaScript in the browser, MIT, active; also CNC and laser |
| [MatterControl](https://github.com/MatterHackers/MatterControl) | MatterHackers, BSD-2-Clause, open since 2014, active |
| Repetier-Host | Apache-2.0 up to 0.91, closed (still free) since 2014 |

## Patterns worth noticing
- **Every engine in the Slic3r line is still libslic3r**, a 2013 C++ port of a 2011 Perl program, grown to ~349,000 lines in Orca. Nobody in this line has rewritten the core.
- **Ideas move freely between forks because they share a licence:** Cura → Prusa (Arachne, Lightning, organic supports), ArcWelderLib → Bambu and Prusa, Orca → Bambu and Prusa (scarf seams). See [`algorithms.md`](algorithms.md).
- **Forking is the vendor strategy:** a hardware company takes Orca, adds profiles and a cloud, and ships. The AGPL keeps those forks public.
- **Git history tells the story:** Prusa keeps Slic3r's history, Bambu squashed it away, Orca has both. Our fork, OrcaCore, keeps OrcaSlicer's full history and adds small, upstream-ready commits.

# Closed, independent and cloud slicers

_Researched 2026-12-10. Part of [the slicer family](README.md). Prices and versions change; (unverified) marks claims we couldn't check against a primary source. The open family (Slic3r, PrusaSlicer, Bambu Studio, OrcaSlicer, Cura) is in [`history.md`](history.md)._

**The short version:** open source has commoditised the slicing engine. The money has moved to hardware lock-in, content, fleet management and services, and the one-time-paid independent desktop slicer has mostly faded.

## Desktop FDM, closed
| Slicer | Maker, since | Price | Known for | State (2026) |
|---|---|---|---|---|
| **Simplify3D** | Simplify3D, 2013 | Was $199 one-time; **v6 (17 Nov 2026) is subscription only, $129/yr** | Processes and per-region settings (Variable Settings Wizard, v4, 2017), manual support editing, a big printer database; v6: combined tree/fan/gusset supports edited without re-slicing, LAN control of Bambu, Creality and Snapmaker, Bambu 3MF export | Active, but four years between v5 and v6 |
| **KISSlicer** | Jonathan Dummer, ~2011 (unverified) | Free single extruder; Pro $42, Premium $82, one-time | Early arc fitting, "crowning", chain paths, a purge octagon for up to 12 extruders | Dormant: last release v23.05 (May 2023) |
| **ideaMaker** | Raise3D, ~2016 (unverified) | Free | Surface textures from greyscale images, settings by group/layer/volume, a shared material-profile library; now DLP and SLS too | Active (5.5–5.6, 2026) |
| **FlashPrint 5** | Flashforge | Free with printers | Multi-machine control; Flashforge also ships an open Orca fork | Active |
| **CraftWare Pro** | Craftbot | Free; Premium $99.99/yr | Different layer heights by region, multi-tray farm projects | Stale since Feb 2023 |
| **MakerBot Print** | MakerBot (UltiMaker), 2016 | Free | Native CAD import | Legacy; CloudPrint retired Dec 2025 |
| **Bambu's closed parts** | Bambu Lab, 2022 | Free | A closed network plugin loaded by the AGPL Bambu Studio (and Orca); since Jan 2025, Bambu Connect between third-party slicers and the printers. Software Freedom Conservancy and Josef Průša dispute that the plugin is separate; no ruling found | Active |

## Mobile slicers (closed)
| App | Where it slices | Notes |
|---|---|---|
| **Pikaslice** (iOS, iPadOS, visionOS) | On device, resin and FFF; engine not stated | Free with in-app purchases ($3.99–$49.99); 5.2.0 (Dec 2026) added multi-colour and tree supports; prints to Bambu, Elegoo, Creality, Anycubic, OctoPrint and Klipper |
| **EFUGY 3D Slicer** (iPhone) | **On device, no account or cloud** (store text); FFF | Free; 1.0 June 2026 → 4.0 Nov 2026, roughly weekly releases; Moonraker upload |
| **Print To 3D** (iOS) | Implied on device | Paid G-code export; OctoPrint and Moonraker upload |
| **AI Photo to 3D: CAD & Slicer** (Android) | Claims local FDM and resin slicing (unverified) | |

The open iOS ports of OrcaSlicer (OrcaPad, Orca Slicer Mobile) are in [Forge's market-gap analysis](https://github.com/h3ckman/forge/blob/main/docs/research/market-gaps.md).

## Resin
| Slicer | Price | What people pay for |
|---|---|---|
| **CHITUBOX** (CBD-Tech, 2017–18) | Basic free; Advanced and Pro tiers (Pro was ~$139–169/yr) | Batches of up to 100 plates, Magic supports, hollowing and drilling; the same company makes printer mainboards |
| **Lychee Slicer** (Lychee, formerly Mango 3D) | Lite free with ads; Plus €99.90/yr; **Plus & Library €199.90/yr** with 3,800+ pre-supported models | Auto and painted supports, and content bundled with the slicer |
| **Formlabs PreForm** | Free, Formlabs printers only | Validated material settings, one-click supports, SLS packing |
| **Anycubic Photon Workshop**, **Voxeldance Tango** | Free with printers / OEM editions | Printer integration |
| PrusaSlicer SLA mode (open, for reference) | AGPL | Prusa's open MSLA slicing since 2019 |

## Industrial build preparation
| Product | Model | Known for |
|---|---|---|
| **Materialise Magics** (since 1994) | Annual or perpetual licences, thousands of euros | The standard for powder bed and stereolithography: repair, supports, labels, lattices; Magics 30 (2026) |
| **Autodesk Netfabb** (Autodesk since 2015) | Subscription, bundled with Fusion | Repair, build prep, process simulation |
| **3DXpert** (3D Systems) | Enterprise | Metal AM end to end; sold with Oqton for $3.3M plus a royalty (Oct 2025) |
| **Markforged Eiger** | Digital Forge subscriptions | Continuous-fibre routing, simulation, inspection, fleets |
| **Stratasys GrabCAD Print / Print Pro** | Free with printers; Pro per user per year | CAD-native import, warp compensation from measured parts |

## Cloud and browser slicers
| Service | Engine | Model |
|---|---|---|
| **Prusa EasyPrint** | PrusaSlicer on Prusa's servers; closed web front end | Free with a daily slicing quota; ~22 printer brands |
| **Bambu MakerWorld / Handy** | Server-side re-slicing of a published profile | Free; can't slice your own files in Handy |
| **Creality Cloud** | Built-in web/app slicer (engine unstated) | Free |
| **SimplyPrint** | **Unmodified upstream CLIs** (PrusaSlicer, Orca, Bambu Studio, Cura, Kiri:Moto…) | Free tier; paid farm plans; "G-code matches the desktop app" |
| **Printago** | Unmodified OrcaSlicer and Bambu Studio, headless | Pay per production slot; 60 free cloud-slicing minutes a month |
| **UltiMaker Digital Factory** | Cura in the cloud | Free base; paid fleet tiers |
| **AstroPrint**, **3DPrinterOS** | In-house | Fleet and campus management |

## What this means for us
- **People don't pay for slicing any more; they pay for what surrounds it:** supports that just work, content, fleets, validated materials, and a workflow that saves time. Forge's paid routes (forge D-38: hosted services, kits, a store build on our own engine) match that.
- **What closed slicers did first, and our engine should know:** Simplify3D's per-region processes and support editing without re-slicing (our incremental design makes that natural); KISSlicer's arc fitting and path tricks; ideaMaker's image-based textures; resin slicers' painted supports and batching.
- **On-device mobile slicing exists in closed apps** (Pikaslice, EFUGY). None of them is a library others can build on, and none publishes its engine: the gap SlicerKit fills.

## Sources (accessed 2026-12-10)
Simplify3D: https://www.simplify3d.com/buy-now · https://www.tutkit.com/en/news/1130-simplify3d-6-subscription-supports · https://3dprint.com/182089/simplify-3d-version-4-0/ · KISSlicer: https://www.kisslicer.com/ · ideaMaker: https://raise3d.com/ideamaker/ · FlashPrint: https://flashforge.com/pages/software-flashprint · CraftWare: https://craftbot.com/craftware · MakerBot CloudPrint retirement: https://www.makerbot.com/stories/cloudprint-retirement-digital-factory-migration · Bambu: https://blog.bambulab.com/updates-and-third-party-integration-with-bambu-connect · https://blog.bambulab.com/agpl-compliance-of-bambu-studio · https://hackaday.com/2025/01/17/new-bambu-lab-firmware-update-adds-mandatory-authorization-control-system · Pikaslice: https://apps.apple.com/us/app/pikaslice/id1626109223 · EFUGY: https://apps.apple.com/us/app/id6779287190 · Print To 3D: https://apps.apple.com/app/id1614819811 · CHITUBOX: https://www.cbd-3d.com/en/home · Lychee: https://lychee.co/downloads/ · PreForm: https://formlabs.com/software/preform/ · Magics: https://help.materialise.com/release/magics-30 · Netfabb: https://adsknews.autodesk.com/en/?p=3918 · 3DXpert sale: https://3dprint.com/321081/3d-systems-refocuses-on-polymers-sells-oqton-and-3dxpert-to-hubb-global-holdings/ · Markforged: https://markforged.com/subscriptions · GrabCAD Print: https://support.stratasys.com/en/Software/GrabCAD-Print/About/Release-notes · EasyPrint: https://blog.prusa3d.com/prusa_easy_print_on_phone_tablet_110894/ · MakerWorld: https://blog.bambulab.com/makerworld-one-step-printing · SimplyPrint: https://simplyprint.io/features/slicer · Printago: https://printago.io/pricing · Digital Factory: https://ultimaker.com/software/ultimaker-digital-factory

# SlicerKit docs

Every doc in one place. Read top to bottom the first time; after that, jump to what you need.

## Start here
| Doc | Read it for |
|---|---|
| [`design.md`](design.md) | The Swift API, the products, the manifest, testing, releases |
| [`engines.md`](engines.md) | How engines plug in (the "driver" model), the C interface, common settings, adding an engine |
| [`roadmap.md`](roadmap.md) | Milestones M0–M4 and the gates (G1 = 0.1.0 published) |
| [`decisions.md`](decisions.md) | Every decision (SK-xx), its status, and why |

## Building and shipping engines
| Doc | Read it for |
|---|---|
| [`orca-ios-fork.md`](orca-ios-fork.md) | The preferred Orca build: iOS support in an OrcaSlicer fork's own CMake; branch model, CI, what the scripts taught |
| [`orca-scripts.md`](orca-scripts.md) | Running `engines/orca/scripts/build-core.sh`: steps, flags, where outputs go |
| [`orca-build-notes.md`](orca-build-notes.md) | Everything learned about building OrcaSlicer for iOS |
| [`orca-patches.md`](orca-patches.md) | The patch series and the fork workflow |
| [`prusa-build-notes.md`](prusa-build-notes.md) | The PrusaSlicer build plan (milestone M2) |
| [`ci.md`](ci.md) | GitHub Actions: engine builds, release watches, one-time setup |

## Quality and direction
| Doc | Read it for |
|---|---|
| [`on-device.md`](on-device.md) | Memory, heat, background work, budgets, benchmarks |
| [`kit-conventions.md`](kit-conventions.md) | Matching Apple's framework conventions, with a checklist for new API |
| [`upstream.md`](upstream.md) | Working with the OrcaSlicer and PrusaSlicer projects; licenses |
| [`native-engine.md`](native-engine.md) | Exploratory: our own engine in Swift |
| [`session-log.md`](session-log.md) | What happened, session by session (newest first) |

```mermaid
flowchart LR
  R["README"] --> D["design"] --> E["engines"] --> M["roadmap"]
  M --> B["orca-scripts<br/>orca-build-notes"]
  M --> Q["on-device"]
```

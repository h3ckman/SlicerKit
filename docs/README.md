# SlicerKit docs

Every doc in one place. Read top to bottom the first time; after that, jump to what you need. The layout, the doc rules and the templates are shared with every Forge repo: forge's [`docs/README.md`](https://github.com/h3ckman/forge/blob/main/docs/README.md) (D-46).

## Start here
| Doc | Read it for |
|---|---|
| [`design.md`](design.md) | The products, layers, the manifest, testing, releases |
| [`api.md`](api.md) | The Swift API: `SlicingSession`, plates, results, settings, `GCodePreview` |
| [`engines.md`](engines.md) | How engines plug in (the "driver" model), the C interface, common settings, adding an engine |
| [`roadmap.md`](roadmap.md) | Milestones M0–M4 and the gates (G1 = 0.1.0 published) |
| [`decisions.md`](decisions.md) | Every decision (SK-xx), its status, and why |

## Building and shipping engines
| Doc | Read it for |
|---|---|
| [`orca-build-notes.md`](orca-build-notes.md) | How the Orca engine is built (`engines/orca/scripts/build-engine.sh`), what the fork changes, known friction, calling libslic3r |
| [`orca-fork.md`](orca-fork.md) | The OrcaSlicer fork: Orca's core built per platform, branch model, releases, rebasing onto new Orca versions, the upstream offer |
| [`prusa-build-notes.md`](prusa-build-notes.md) | The PrusaSlicer build plan (milestone M2) |
| [`ci.md`](ci.md) | GitHub Actions: engine builds, releases, the release watch, one-time setup |

## Quality and direction
| Doc | Read it for |
|---|---|
| [`on-device.md`](on-device.md) | Memory, heat, background work, budgets, benchmarks |
| [`benchmarks.md`](benchmarks.md) | Measured numbers: the G-code preview so far; engines per device next |
| [`kit-conventions.md`](kit-conventions.md) | Matching Apple's framework conventions, with a checklist for new API |
| [`upstream.md`](upstream.md) | Working with the OrcaSlicer and PrusaSlicer projects; licenses |
| [`native-engine.md`](native-engine.md) | Our own engine (decided): AGPL-3.0 or commercial, fast everywhere, Rust favoured by benchmark |
| [`profiles.md`](profiles.md) | Our own profile library (planned): built from every open profile source, engine-neutral, exported to each engine |
| [`slicers/`](slicers/README.md) | The slicer family: history from Skeinforge to Orca's vendor forks, where the big algorithms came from, closed and cloud slicers, engines compared |
| [`log/`](log/) | What happened, session by session, one file per month (newest first) |
| [`plans/`](plans/README.md) | Plans for work spanning sessions; finished ones in `plans/done/` |

```mermaid
flowchart LR
  R["README"] --> D["design"] --> E["engines"] --> M["roadmap"]
  M --> B["orca-build-notes<br/>ci"]
  M --> Q["on-device"]
```

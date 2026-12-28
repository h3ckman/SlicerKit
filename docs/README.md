# Docs

A map of SlicerKit's docs: what each folder holds and where to start. The plan for every Forge repo and its decisions (D-nn) live in [forge](https://github.com/h3ckman/forge/blob/main/docs/README.md); the doc rules are forge's [shared ones](https://github.com/h3ckman/forge/blob/main/docs/conventions/docs.md) and this repo's [`CONVENTIONS.md`](../CONVENTIONS.md). Read top to bottom the first time; after that, jump to what you need.

## Where to start

| To find | Read |
|---|---|
| How to build and test, and how agents work here | [`../AGENTS.md`](../AGENTS.md) |
| The rules | [`../CONVENTIONS.md`](../CONVENTIONS.md), then [`conventions/`](#folders) |
| The products, layers, the manifest, testing, releases | [`design/overview.md`](design/overview.md) |
| The Swift API: `SlicingSession`, plates, results, settings, `GCodePreview` | [`design/api.md`](design/api.md) |
| How engines plug in (the "driver" model), the C interface, common settings, adding an engine | [`engines.md`](engines.md) |
| Every decision (SK-nn), its status, and why | [`decisions/`](decisions/README.md) |
| What's next: milestones M0–M4 and the gates (G1 = 0.1.0 published) | [`roadmap.md`](roadmap.md) |
| What's in progress | [`plans/`](plans/README.md) |

## Folders

| Folder | Holds |
|---|---|
| `conventions/` | The rulebooks: [`kit.md`](conventions/kit.md) (Apple's Kit pattern, with a checklist for new API), [`swift.md`](conventions/swift.md), [`engines.md`](conventions/engines.md) |
| `design/` | The design as it stands: [`overview.md`](design/overview.md), [`api.md`](design/api.md), [`upstream.md`](design/upstream.md) (working with the OrcaSlicer and PrusaSlicer projects; licenses) |
| `engines/` | Building and feeding each engine: [`orca-build-notes.md`](engines/orca-build-notes.md) (how the Orca engine is built, known friction, calling libslic3r); [`orca-fork.md`](engines/orca-fork.md) (the OrcaSlicer fork: branch model, releases, rebasing, the upstream offer); [`prusa-build-notes.md`](engines/prusa-build-notes.md) (how the PrusaSlicer engine is built, what its shim works around, and what a slice takes in memory); [`profiles.md`](engines/profiles.md) (our own profile library, planned) |
| `slicers/` | [The slicer family](slicers/README.md): history from Skeinforge to Orca's vendor forks, where the big algorithms came from, closed and cloud slicers, engines compared |
| `decisions/` | One file per decision, [indexed](decisions/README.md) |
| `plans/` | Plans for work spanning sessions; finished ones in `plans/done/` |

## Top-level docs

These stay directly in `docs/` because code, workflows and the engine folders name them by path.

| Doc | Holds |
|---|---|
| [`engines.md`](engines.md) | How engines plug in, the C interface, common settings, adding an engine |
| [`native-engine.md`](native-engine.md) | Our own engine: AGPL-3.0 or commercial, Rust |
| [`on-device.md`](on-device.md) | Memory, heat, background work, budgets |
| [`benchmarks.md`](benchmarks.md) | Measured numbers: the G-code preview so far; engines per device next |
| [`ci.md`](ci.md) | GitHub Actions: the list of engines, engine builds, releases, the release watch, one-time setup |

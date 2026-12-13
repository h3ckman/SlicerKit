---
name: kickoff
description: Start-of-session ritual for SlicerKit. Checks the engine build, reads the docs, checks the machine, and writes an interpretation and plan before anything changes.
disable-model-invocation: true
---
Start this session the way `AGENTS.md` › *Start of every session* describes.

1. **Engine build first.** If one is running (`pgrep -fl build-core.sh`), leave it alone and read its log. If `~/Development/SlicerKit-deps/orcaslicer` has no finished simulator sysroot and nothing is running, start `engines/orca/scripts/build-core.sh --slice ios-simulator` in the background now: it runs for hours. Never run two builds against the same deps folder.
2. Read `AGENTS.md`, `docs/README.md`, `docs/design.md`, `docs/api.md`, `docs/engines.md`, `docs/roadmap.md`, `docs/decisions.md`, and the open issues for the work. For engine work also read `docs/orca-build-notes.md` and `docs/orca-patches.md`.
3. Check the real environment: `swift --version`, `xcodebuild -version`, `cmake --version`, `git status`, disk space, `engines/*/engine.lock.json`, and whether `../forge` exists beside this repo.
4. In plan mode, write: your reading of the task ($ARGUMENTS if given, otherwise the next unchecked item in `docs/roadmap.md`); a step-by-step plan; risks; anything in the docs or scripts that looks wrong, missing, or contradictory, with evidence; questions only Alex can answer.
5. Keep the core engine-neutral and portable: no engine code outside `engines/`, no Apple-only frameworks outside the `*UI` products. PrusaSlicer work waits for gate G1 unless Alex says otherwise.
6. After the plan is approved, build in small verified steps. Before ending: roadmap boxes and decisions updated, the issue closed with what you learned (`track.py close`).

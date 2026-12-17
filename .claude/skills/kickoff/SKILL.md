---
name: kickoff
description: Start-of-session ritual for SlicerKit. Checks the engine build, reads the docs, checks the machine, and writes an interpretation and plan before anything changes.
disable-model-invocation: true
---
Start this session the way `AGENTS.md` › *Start of every session* describes.

1. **Engine build first, if the work needs the real Orca engine.** If one is running (`pgrep -fl build-engine.sh` outside the sandbox, which hides other processes, or files in `engines/orca/build/` still changing), leave it alone and wait for it. If `engines/orca/build/OrcaEngineCore.xcframework` is missing, start `engines/orca/scripts/build-engine.sh` in the background: about a minute on the Orca core release in `engines/orca/engine.lock.json`, or about 15 minutes per slice the first time with `--source <fork checkout>`. Never run two builds into the same `engines/orca/build/`.
2. Read `AGENTS.md`, `docs/README.md`, `docs/design.md`, `docs/api.md`, `docs/engines.md`, `docs/kit-conventions.md`, `docs/decisions.md`, `docs/roadmap.md`, and the open issues for the work. For Orca engine work also read `docs/orca-build-notes.md` and `docs/orca-fork.md`; for PrusaSlicer, `docs/prusa-build-notes.md`; for our own engine, `docs/native-engine.md` and `engines/native/README.md`.
3. Check the real environment: `swift --version`, `xcodebuild -version`, `cmake --version` (source builds only), `cargo --version` (our own engine), `git status`, disk space, `engines/*/engine.lock.json`, `viewportkit.lock.json`, and whether forge is cloned beside the main checkout (the docs check and `track.py` need it).
4. In plan mode, write: your reading of the task ($ARGUMENTS if given, otherwise the next unchecked item in `docs/roadmap.md`); a step-by-step plan; risks; anything in the docs or scripts that looks wrong, missing, or contradictory, with evidence; questions only Alex can answer.
5. Keep the core engine-neutral and portable: no engine code outside `engines/`, no Apple-only frameworks outside the `*UI` products. Keep to the roadmap's order and its gates (G1, G2) unless Alex says otherwise.
6. After the plan is approved, build in small verified steps. Before ending: a docs pass on what you touched, roadmap boxes and decisions updated, finished plans moved to `docs/plans/done/` (never deleted), and the issue closed with what you learned (`track.py close`).

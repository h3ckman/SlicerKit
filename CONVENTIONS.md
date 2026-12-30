# Conventions

The rules for SlicerKit, for people and agents. [`AGENTS.md`](AGENTS.md) is the front door; this page is the index of rulebooks and holds the repo-wide rules no rulebook owns. One rule, one place: where another page owns a rule, the line here links it. Cite these as `CONV-n`. Numbers never change: a retired rule keeps its number and says so, and a new rule takes the next number. Each rule ends with the check that covers it; "Review" means a person looks in the PR.

## The rulebooks

| Prefix | Rulebook | Read it when you touch |
|---|---|---|
| `KIT` | [`docs/conventions/kit.md`](docs/conventions/kit.md) | any public API, its names, its DocC |
| `SWIFT` | [`docs/conventions/swift.md`](docs/conventions/swift.md) | `Sources/`, `Tests/`, an engine's Swift adapter |
| `ENG` | [`docs/conventions/engines.md`](docs/conventions/engines.md) | `engines/<id>/`, `abi/`, the conformance kit |

Docs follow forge's shared [doc rules](https://github.com/h3ckman/forge/blob/main/docs/conventions/docs.md) (forge DOC-n). A prefix alone means this repo's rulebook; another repo's rules are cited with its name first: "forge DOC-n", as with "forge D-46" (forge DOC-16).

## Repos and architecture

### 1. Slicing and its G-code, nothing else
SlicerKit holds engines and their ABI, profiles and settings, G-code reading, checking (GCodeGuard) and previewing (GCodeKitUI), conformance and the scoreboard (Alex, 2026-12-11). 3D viewing is ViewportKit's (forge D-52, D-55, D-56). The plan for every Forge repo lives in forge (forge D-02).
**Check:** Review.

### 2. Use as much or as little as you want
Each product is usable alone: the core with any engine, an engine package without the others, `GCodeKit` without slicing, the `*UI` products optional. Never make one product require another that an app may not use (forge D-36).
**Check:** Review.

### 3. App-agnostic
No printer networking, project folders, or app UI. SlicerKit never touches the network.
**Check:** Review.

### 4. Decisions first
Check [`docs/decisions/`](docs/decisions/README.md) (SK-nn) before architectural choices; a change updates the decision's file and its index row together.
**Check:** the docs check (`index`, `drift`); Review.

### 5. Keep the repos in sync
When a change here affects another repo (forge, forge-ios, forge-android, ViewportKit: docs, decisions, paths, shared settings), update that repo in the same session and say so in the issue's closing comment.
**Check:** Review.

## Licensing and hygiene

### 6. SPDX lines and licenses
This repo is MPL-2.0 (core, `abi/`, GCodeKit, GCodeKitUI, the test engine); each engine folder is AGPL-3.0 with its own `LICENSE` (SK-20, forge D-23). Every source file starts with its SPDX line. Check every new dependency, snippet or asset against forge D-23 before it lands; `ENG-8` keeps AGPL code out of the core.
**Check:** Review.

### 7. Public-repo hygiene
No secrets, no signing identity (the sample's Team ID goes in a gitignored local config), no personal paths. Never commit build outputs (`build/`, `.build/`, `*.xcframework`) or downloaded sources.
**Check:** `scripts/check.sh` (gitleaks); gitleaks in CI.

### 8. Comments say how it is and why, or nothing
No history, status, plans or "changed from X" in code; those go in commits, issues, `docs/plans/` and decisions. A comment may link the issue or decision behind a non-obvious why.
**Check:** Review.

### 9. No Claude attribution, a DCO sign-off
No `Co-Authored-By: Claude` or similar lines in commits or pull requests (Alex, 2026-12-09). Contributions carry a DCO sign-off ([`CONTRIBUTING.md`](CONTRIBUTING.md)).
**Check:** Review.

## Ask first

### 10. What needs Alex first
Anything that ships an app to the public (App Store, TestFlight or Google Play builds and submissions, store listings, public app downloads, announcements); contacting the OrcaSlicer or PrusaSlicer maintainers; changing licenses or public API names after 0.1.0. Library and asset releases (SlicerKit, ViewportKit, OrcaCore cores, engine and Rust binaries, the AI model) are routine once their tests pass (Alex, 2026-12-11).
**Check:** Review.

## Git, issues, pull requests and CI

### 11. Forge's rules for the work
Issues, branches, pull requests, release notes, docs passes and changes across repos follow forge's session rules, forge D-37, D-46 and D-57: an issue before the work, `Refs`/`Fixes h3ckman/SlicerKit#N` in commits, a closing comment instead of a session log, a release note in every PR.
**Check:** the `release-note / check` job; Review.

### 12. Apps consume published versions
Apps pin releases (SK-11, SK-26), so keep `main` releasable and tag when a change is done.
**Check:** Review.

### 13. CI on GitHub-hosted runners
GitHub-hosted runners, never a standing self-hosted one (public repo); Alex's Mac runs one hand-started job at a time, never a pull request's (forge D-70); actions pinned by SHA; least-privilege `permissions` ([`docs/ci.md`](docs/ci.md)).
**Check:** actionlint in `scripts/check.sh`; Review.

## Agents

### 14. Find the owner, link it
Find a doc with `rg -l <term> docs`, read its first lines, then open one to three files; the map is [`docs/README.md`](docs/README.md). State a fact once, in its owner, and link it everywhere else (forge DOC-1).
**Check:** Review.

## Done

### 15. Definition of done
Tests pass on Linux and the simulator; the conformance kit passes (`ENG-2`); DocC and `CHANGELOG.md` updated (`SWIFT-6`); the sample still builds against SlicerKitOrca and SlicerKitPrusa; no build outputs or secrets in the diff; ABI changes reflected in schemas, conformance and the engines doc (`ENG-4`).
**Check:** `scripts/check.sh`; the PR's checks.

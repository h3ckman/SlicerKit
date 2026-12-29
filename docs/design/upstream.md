# Built to be adopted

SlicerKit and its engines are independent, but they're shaped so the slicer projects could take pieces in (an iOS build, the ABI shim, a fix) or a whole repo, without a rewrite, and so the parts that don't need an engine can be used by anyone. Forge is a separate app with the same vision; it uses SlicerKit the way any other app would.

## What we know about the other side (2026-12-09)
- **OrcaSlicer** is run by SoftFever and hundreds of volunteer contributors; no company is named behind it. Its Partner Program is for printer and filament vendors. Releases are desktop only; a SimplyPrint article reports that the maintainers closed mobile-app requests, citing maintenance cost. Its repo is agent-friendly (`AGENTS.md`, with `CLAUDE.md` importing it), runs a nightly G-code parity harness, builds Linux arm64, and asks for one-topic, tested PRs ("AI tools are welcome"; the contributor stays responsible).
- **PrusaSlicer** is developed by Prusa Research, AGPL-3.0, desktop only. The base for our engine is 3.0, a rewrite of its architecture and interface, whose first beta (3.0.0-beta1) shipped on 2026-12-16. It takes community pull requests, with Prusa's own team setting the pace; keep anything we offer small and desktop-relevant.
- **Licenses:** both are AGPL-3.0 with copyright spread across Slic3r, PrusaSlicer, Bambu Studio, and Orca contributors. **Nobody can buy or relicense either engine for proprietary use.** What could change hands is maintainership, repos and names, and our own code.
- So the realistic pitch to either project is "nothing for you to build or maintain": we keep the iOS ports healthy and send upstream only small changes that also help desktop.

## Forks as workshops, not products
Each upstream gets a GitHub fork that adds a core-only build, platform by platform (iOS first), to the upstream's own build (SK-21, `../engines/orca-fork.md`): `core/<tag>` branches, one commit per topic, which the engine folder builds from. The same commits rebased on upstream `main` are the upstream offer: a Discussion first, then a PR if they want it; bug fixes as their own small PRs. The product repos (SlicerKit, SlicerKitOrca, SlicerKitPrusa) aren't forks: Swift Package Manager clones a package's whole repo, GitHub leaves forks out of repository search by default, and one repo can't fork two parents. Merged upstream PRs and a credit in release notes are the visibility worth having; the fork list is incidental.

## Mirror each upstream's conventions
| Area | OrcaSlicer | SlicerKitOrca |
|---|---|---|
| Agent docs | `AGENTS.md`; `CLAUDE.md` contains `@AGENTS.md` | Same (all our repos) |
| C++ style | C++17 (some C++20), PascalCase classes, snake_case functions, `#pragma once`, include-what-you-use (clang-tidy CI), `.clang-format` | Same rules and files for `shim/` |
| Tests | Catch2 suites under `tests/`, run with ctest | Shim tests in Catch2, runnable on the Mac against desktop libslic3r so they could move upstream unchanged |
| Builds | CMake + `deps/` superbuild with per-platform files; options such as `SLIC3R_GUI`, `SLIC3R_STATIC` | M0 uses shell scripts to get going; M3 re-expresses the iOS build as Orca-style CMake: `deps-ios.cmake`, an iOS toolchain, `SLIC3R_GUI=OFF`, `SLIC3R_STATIC=ON` |
| CI | GitHub Actions: `build_deps`, `build_all` matrix, `unit_tests`, `clang_tidy`, `parity_nightly` | macOS runners, per-slice jobs with cached dependencies, converging on their job names so an `ios` entry could join their matrix. Golden tests use flattened presets, like their parity harness's "flat" lane |
| Docs | `docs/` describes the design as it stands | `docs/` likewise; `../decisions/README.md`, `roadmap.md`, and `log/` are working notes that move out if a repo is transferred |
| Contributing | One topic per PR, tested, not many open at once | Same rules in our `CONTRIBUTING.md`; DCO sign-off, no CLA |

SlicerKitPrusa follows PrusaSlicer's equivalents the same way (its CMake options, `deps/`, test layout).

## Keep upstream changes small and separate
- Every change to an upstream's sources is one commit per topic on the fork's `core/<tag>` branch, in the upstream's message style, saying why, what it touches and how it was tested. Desktop builds must be unaffected (guard on `CMAKE_SYSTEM_NAME STREQUAL "iOS"`, `TARGET_OS_IPHONE`, or an off-by-default option).
- The goal is a shrinking set of commits: when an upstream merges something, it drops out at the next rebase.
- The ABI shim is written in each upstream's style with Catch2 tests. It's what we'd offer first ("a platform-neutral C interface to libslic3r"), and the same shape works for both projects.

## License boundaries
- **MPL-2.0 (SK-20), written from scratch, no AGPL-derived code:** SlicerKit's core (the Swift API, `sk_engine.h`, the conformance kit) and GCodeKit. In Forge: CaptureKit, PrinterKit, and the project-folder format. These are what Apple-platform developers or companies could adopt without AGPL obligations.
- **AGPL-3.0:** each engine package (its shim, its binary, its build scripts) and any app that links one, Forge included.
- Never copy code from AGPL sources, including archived iOS ports, into an MPL-2.0 package.

## Following the engines where they go
OrcaSlicer 2.5 added an experimental **Design tab**: sketch-first parametric CAD inside the slicer, built on OCCT and the SolveSpace solver (`SLIC3R_CAD`), with the feature recipe stored in the 3MF so a part reopens as an editable model. SlicerKitOrca builds with it off for now. Bringing that kernel to iOS (a roadmap spike) would let apps open and edit the same designs desktop Orca makes. PrusaSlicer 3.0 is the other one to watch: SlicerKitPrusa ships its first beta (3.0.0-beta1), so with each newer version, check what its libslic3r changes mean for the shim.

## Transfer-ready checklist
- The core has a neutral name. Engine packages name the engine they wrap (nominative use) and say plainly they're independent, not affiliated with or endorsed by the OrcaSlicer project or Prusa Research. Check Prusa Research's trademark guidance before publishing SlicerKitPrusa; rename if a project objects.
- No personal paths, secrets, or Forge-specific code in any repo; history kept clean (gitleaks).
- `NOTICE.md` (engines), `CONTRIBUTING.md`, `SECURITY.md`, and a code of conduct in place.
- Reproducible builds from tags, with binaries attached to releases. GitHub's repo transfer redirects old URLs, so existing `Package.swift` URLs should keep resolving (verify when it happens). An organization makes moving a set of repos simpler.

## Reaching out (after G1)
1. Send fixes we find along the way as normal, small PRs (headless/CLI, GUI-free build, tests) that help desktop too.
2. Once SlicerKit 0.1.0 works on device with golden parity, open a GitHub Discussion in OrcaSlicer's repo: what it is, the parity results, what we'd like to upstream (iOS deps/toolchain bits, the ABI shim), and an open offer to move the repo under their organization if they ever want it. The same for PrusaSlicer after G2, scaled to what Prusa Research wants.
3. Don't ask them to maintain anything. "Keep it independent" is a likely answer, and it still works.

## Apple
Apple won't ship AGPL code, and neither engine can be relicensed. What could interest Apple, or any company on Apple platforms, are the MPL-2.0 pieces (SlicerKit's core and ABI, G-code preview, Object Capture to printable mesh, a native Moonraker client) and the craft: Swift 6, DocC, sample apps, privacy manifests, iPhone/iPad/Mac/visionOS support. Keep those exemplary. This isn't legal advice; get a lawyer before any commercial arrangement.

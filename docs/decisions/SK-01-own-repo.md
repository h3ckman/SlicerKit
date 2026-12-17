# SK-01 · Own repo

**Status:** **Decided** (Alex; Forge D-21; one repo for core and engines since SK-30), engine split Proposed · **Date:** 2026-12-09

**Decision:** One public repo with app-agnostic APIs: **SlicerKit** (core) plus one folder per engine (**SlicerKitOrca**, **SlicerKitPrusa** products, SK-30); Forge is the first consumer

The engine has nothing app-specific in it and is the heaviest build in the project. As separate packages they get clean APIs, their own tests and releases, and other apps can use them. Rev 3 splits it further: the engine-neutral core (SlicerKit) and one folder per engine, because SwiftPM downloads every binary target in a package's graph (so an Orca-only app shouldn't carry PrusaSlicer's binary), because the core can then be permissively licensed (SK-20), and because each engine follows its own upstream. A GitHub organization can hold them all in one place. Cost: more repos, and a cross-repo change means tagging packages.

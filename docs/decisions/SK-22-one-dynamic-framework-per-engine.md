# SK-22 · One dynamic framework per engine

**Status:** **Decided** (Alex, 2026-12-10) · **Updated:** 2026-12-10

**Decision:** **One dynamic framework per engine**, exporting only its entry symbol, so two libslic3r forks can share an app; prelinked static as fallback. Built by CMake from the fork's libslic3r target since 2026-12-10, with the bundled profiles inside

Two libslic3r forks define the same C++ symbols; linked as plain static libraries into one app they collide (an earlier iOS port ruled out shipping both for this reason). Each engine's merged static libraries are linked into its own dynamic framework that exports only its entry symbol: each image binds its own internal symbols, so engines coexist, and only the C entry is visible. iOS apps embed and sign their own frameworks; what they can't do is download code. Fallback: a single-object prelink (`ld -r` with an exported-symbols list) per engine. M0's first light stops at the static library; M1 packages the framework; M2 proves two engines in one app.

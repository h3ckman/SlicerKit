# SK-24 · PrusaSlicer as the second engine

**Status:** Proposed (Alex's direction) · **Updated:** 2026-12-09

**Decision:** **PrusaSlicer is the second official engine** (SlicerKitPrusa), from the archived 2.9.6 iOS recipe, targeting the latest stable 2.9.x (2.9.7); 3.0 after it's stable

SlicerKitPrusa starts from the archived PrusaSlicer 2.9.6 iOS recipe (its patch touches four CMake files plus two stub sources and stub headers; extra dependencies heatshrink and libbgcode; CURL, OpenGL, GLEW, NLopt, OpenVDB, and the Z3-based sequential arrange stubbed out) and targets the latest stable 2.9.x (2.9.7, released 2026-11-02). PrusaSlicer 3.0 is in alpha; adopt it after it's stable. Starts after G1 (milestone M2).

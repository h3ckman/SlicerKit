# Notices: OrcaEngineCore

OrcaEngineCore (the binary inside SlicerKitOrca) contains OrcaSlicer's slicing core, the libraries it links, and SlicerKit's ABI shim. Inside the framework:

| Path | What |
|---|---|
| `LICENSE` | This engine package: AGPL-3.0 |
| `Licenses/OrcaSlicer/LICENSE.txt` | OrcaSlicer: AGPL-3.0 |
| `Licenses/<library>/` | Each dependency's licence files, as its source ships them, from the OrcaCore release the engine is built on (Boost, CGAL, Eigen, GMP, MPFR, OpenCASCADE, OpenCV, OpenVDB, TBB and the others) |
| `Licenses/source-notices/<library>.txt` | The copyright and licence notice of each library below, which keeps its licence only in its source files (from `engines/orca/licenses/`) |

| Library (in OrcaSlicer's sources) | Licence | Full licence text |
|---|---|---|
| admesh | GPL-2.0-or-later | `Licenses/GMP/COPYINGv2` |
| ankerl::unordered_dense | MIT | In its notice |
| Clipper2 | BSL-1.0 | `Licenses/Boost/LICENSE_1_0.txt` |
| fast_float | MIT (or Apache-2.0 or BSL-1.0) | In its notice |
| glu-libtess | SGI Free Software License B 2.0 | In its notice |
| libigl | MPL-2.0 | `Licenses/Eigen/COPYING.MPL2` |
| libnoise | LGPL-2.1-or-later | `Licenses/OCCT/LICENSE_LGPL_21.txt` |
| nanosvg | Zlib | In its notice |
| nlohmann/json | MIT | In its notice |
| qoi | MIT | In its notice |
| semver | MIT | In its notice |
| Shiny | MIT | In its notice |

An app reads every notice, each with its full text, from `SlicerKitOrcaLicenses.notices()` in SlicerKitOrca. Its index is `engines/orca/Sources/SlicerKitOrca/LicenseIndex.swift`, and these texts, which `Licenses/` lacks, are SlicerKitOrca's own resources (`engines/orca/Sources/SlicerKitOrca/Licenses/`):

| File | From |
|---|---|
| `agg.txt` | Anti-Grain Geometry: `deps_src/agg/copying` in h3ckman/OrcaCore at `03285e70`; SlicerKit takes its Modified BSD license |
| `stb_dxt.txt` | stb_dxt: the header of `deps_src/stb_dxt/stb_dxt.h` there |
| `OCCT_LGPL_EXCEPTION.txt` | Open CASCADE Technology 8.0.1's source, the file of that name |
| `libjpeg-turbo-README.ijg` | libjpeg-turbo 3.2.0's `README.ijg`: the IJG license its `LICENSE.md` points to |
| `libjpeg-turbo-neon.txt` | libjpeg-turbo 3.2.0: the zlib license in the header of `simd/arm/jidctint-neon.c` |

`Licenses/` can include a few libraries the engine doesn't link (they come with OrcaSlicer's sources); listing them does no harm. An app that ships this engine takes on the AGPL-3.0 and must pass these notices on, for example on an acknowledgements screen.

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

`Licenses/` can include a few libraries the engine doesn't link (they come with OrcaSlicer's sources); listing them does no harm. An app that ships this engine takes on the AGPL-3.0 and must pass these notices on, for example on an acknowledgements screen.

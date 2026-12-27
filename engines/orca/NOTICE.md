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
| nlohmann/json | MIT (parts: MIT, Apache-2.0 and CC0-1.0) | In its notice; `Licenses/TBB/LICENSE.txt` and `Licenses/CGAL/LICENSES/CC0-1.0.txt` for the parts |
| qoi | MIT | In its notice |
| semver | MIT | In its notice |
| Shiny | MIT | In its notice |

An app reads every notice, each with its full text, from `SlicerKitOrcaLicenses.notices()` in SlicerKitOrca. Its index is `engines/orca/Sources/SlicerKitOrca/LicenseIndex.swift`, and these texts, which `Licenses/` lacks, are SlicerKitOrca's own resources (`engines/orca/Sources/SlicerKitOrca/Licenses/`):

| File | From |
|---|---|
| `OrcaSlicer-credit.txt` | Our own words, ahead of OrcaSlicer's license: what it's built on, from its `README.md` at v2.5.4, and the code from elsewhere in its sources: the copyleft code with its copyright lines, from those files' headers (or, for Math-PlanePath, VisiLibity, Marlin, Grbl and Klipper, the originals'; QIDI's slicer states none), and the names of four projects under MIT and BSD, whose texts are files of their own below. It also names the page that `enum_bitmask.hpp` is adapted from, which states no license ([#143](https://github.com/h3ckman/SlicerKit/issues/143)) |
| `agg.txt` | Anti-Grain Geometry: `deps_src/agg/copying` in h3ckman/OrcaCore at `03285e70`; SlicerKit takes its Modified BSD license |
| `stb_dxt.txt` | stb_dxt: the header of `deps_src/stb_dxt/stb_dxt.h` there |
| `OCCT_LGPL_EXCEPTION.txt` | Open CASCADE Technology 8.0.1's source, the file of that name |
| `libjpeg-turbo-README.ijg` | libjpeg-turbo 3.2.0's `README.ijg`: the IJG license its `LICENSE.md` points to |
| `libjpeg-turbo-neon.txt` | libjpeg-turbo 3.2.0: the zlib license in the header of `simd/arm/jidctint-neon.c` |
| `boost-polygon.txt`, `clipper-int128.txt`, `filament-mixer.txt` | The headers of `Geometry/MedialAxis.cpp`, `Int128.hpp` and `FilamentMixerModel.hpp` in OrcaCore's `src/libslic3r/` at `03285e70` |
| `fast-quadric-mesh-simplification.txt` | The header of `src.cmd/Simplify.h`, and `LICENSE.md`, of https://github.com/sp4cerat/Fast-Quadric-Mesh-Simplification |
| `moller-ray-triangle.txt` | The header of `Volume_02/Number_1/Moller1997a/raytri.c`, which states no terms, and `LICENSE`, of https://github.com/erich666/jgt-code, whose README has its code under MIT |
| `rgb-hsv-conversion.txt` | The header of https://gist.github.com/fairlight1337/4935ae72bcbcc1ba5c72 |
| `smallvcm.txt` | The header of `src/frame.hxx` in https://github.com/SmallVCM/SmallVCM |
| `stb-truetype.txt` | OrcaCore's `deps_src/imgui/imstb_truetype.h` there |
| `shared-ptr.txt` | The header of OrcaCore's `src/libslic3r/clonable_ptr.hpp`, and `LICENSE.txt` of https://github.com/SRombauts/shared_ptr |
| `geometric-tools.txt` | `GTE/Mathematics/Polynomial1.h` of https://github.com/davideberly/GeometricTools at `961c680d`, the version of August 2023; OrcaSlicer's `MeasureUtils.hpp` links to the project |
| `gnuplot-colorbrewer.txt` | `README.md` of https://github.com/aschn/gnuplot-colorbrewer, which has no license file |
| `llvm.txt` | LLVM 9.0.0's `llvm/LICENSE.TXT` |
| `mathgeolib.txt` | The header of `src/Geometry/Triangle.cpp` in https://github.com/juj/MathGeoLib |
| `prio-queue.txt` | The header of `prio_queue.hpp` in https://github.com/rollbear/prio_queue |
| `visvalingam-simplify.txt` | `LICENSE` of https://github.com/shortsleeves/visvalingam_simplify |
| `clipper.txt`, `openddl-parser.txt`, `poly2tri.txt`, `rapidjson.txt` | assimp 5.4.3's `contrib/`: each one's license file, with the copyright line of its sources |
| `pugixml.txt`, `stb-image.txt`, `utf8cpp.txt` | assimp 5.4.3's `contrib/`: the notices in the headers |
| `minizip.txt` | assimp 5.4.3's `contrib/unzip/`: the headers of `unzip.h` and `unzip.c`, and the Info-ZIP license `unzip.c` names, which assimp leaves out: version 2009-Jan-02, from `LICENSE` of https://github.com/madler/unzip |
| `irrxml.txt`, `pstdint.txt` | assimp 5.4.3's `include/assimp/fast_atof.h` and `Compiler/pstdint.h`: their headers, and the license in `contrib/irrXML/irrXML.h` of assimp 5.0.1, the file that `fast_atof.h` names and 5.4.3 no longer has |
| `superfasthash.txt` | assimp 5.4.3's `include/assimp/Hash.h`: its header. Paul Hsieh offers the code under his own license or the LGPL 2.1 (http://www.azillionmonkeys.com/qed/hash.html); SlicerKit takes the LGPL |

These have the notices of single files in a library, whose copyright others hold and which the library's own license files leave out. Each says which files, and follows the library's own license files in its notice:

| File | From |
|---|---|
| `boost-parts.txt`, `cereal-optional.txt`, `cgal-polyhedral-envelope.txt`, `eigen-parts.txt`, `openvdb-half.txt` | The headers of Boost 1.84.0, cereal 1.3.0, CGAL 6.2.1, Eigen 5.0.1 and OpenVDB in the Orca core's archive. Two of Boost's texts are from the projects the files name: LLVM 8.0.0's `libcxx/LICENSE.TXT` and GeographicLib 1.49's `LICENSE.txt` |
| `miniz-zip.txt`, `nlohmann-json-parts.txt` | OrcaCore's `deps_src/miniz/miniz.c` and `deps_src/nlohmann/` at `03285e70`, and the header of the Abseil file that `detail/meta/cpp_future.hpp` names |
| `assimp-create-anim-mesh.txt`, `draco-authors.txt`, `expat-authors.txt`, `libjpeg-turbo-parts.txt`, `nlopt-mersenne-twister.txt`, `occt-parts.txt`, `onetbb-header.txt` | The source files of assimp 5.4.3, Draco 1.5.7, Expat 2.10.0, libjpeg-turbo 3.2.0, NLopt 2.5.0, Open CASCADE Technology 8.0.1 and oneTBB 2021.5.0. Open CASCADE's UTF-8 converter is under Unicode, Inc.'s own terms (`LicenseRef-Unicode-converter`), and is to be replaced ([OrcaCore#24](https://github.com/h3ckman/OrcaCore/issues/24)) |

`Licenses/` can include a few libraries the engine doesn't link (they come with OrcaSlicer's sources); listing them does no harm. An app that ships this engine takes on the AGPL-3.0 and must pass these notices on, for example on an acknowledgements screen.

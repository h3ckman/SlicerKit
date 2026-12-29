# Notices: PrusaEngineCore

PrusaEngineCore (the binary inside SlicerKitPrusa) contains PrusaSlicer's slicing core, the libraries it links, and SlicerKit's ABI shim. Inside the framework:

| Path | What |
|---|---|
| `LICENSE` | This engine package: AGPL-3.0 |
| `Licenses/` | The licenses of PrusaSlicer, of each library, and of the code from elsewhere inside their sources: PrusaCore's `share/licenses`, as its release has it |

An app reads every notice, each with its full text, from `SlicerKitPrusaLicenses.notices()` in SlicerKitPrusa. Its index is `engines/prusa/Sources/SlicerKitPrusa/LicenseIndex.swift`, which this table repeats. An app that ships this engine takes on the AGPL-3.0 and must pass these notices on, for example on an acknowledgements screen.

## What's in the engine

The licenses are SPDX expressions, read from the texts themselves. "PrusaSlicer 3.0.0-beta1" as a version means code inside PrusaSlicer's own sources that names no version of its own. A file in several rows holds the license that each of them names, or the notices of several of them.

| Name | Version | License | Files in `Licenses/` | Source |
|---|---|---|---|---|
| PrusaSlicer | 3.0.0-beta1 (PrusaCore core-v3.0.0-beta1-r2) | AGPL-3.0-only | `PrusaSlicer/AUTHORS.md`, `PrusaSlicer/LICENSE` | https://github.com/h3ckman/PrusaCore/tree/dcf2f60810141e04472ff1f8e4e87f3adf174b67 |
| ADMesh | PrusaSlicer 3.0.0-beta1 | GPL-2.0-or-later | `admesh.txt`, `GMP/COPYINGv2` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/admesh |
| ankerl::unordered_dense | 3.1.1 | MIT | `ankerl.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/ankerl |
| Anti-Grain Geometry | 2.4 | BSD-3-Clause OR LicenseRef-AGG | `agg/copying` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/agg/agg |
| Arc Welder | PrusaSlicer 3.0.0-beta1 | AGPL-3.0-or-later | `prusaslicer-arc-welder.txt`, `PrusaSlicer/LICENSE` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/Geometry/ArcWelder.cpp |
| Bambu Studio | PrusaSlicer 3.0.0-beta1 | AGPL-3.0-only | `prusaslicer-bambu-studio.txt`, `PrusaSlicer/LICENSE` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/GCode/ConflictChecker.cpp |
| Boost | 1.86.0 | BSL-1.0 AND MIT AND Zlib AND LicenseRef-boost-parts | `Boost/LICENSE_1_0.txt`, `boost-parts.txt` | https://github.com/boostorg/boost/releases/download/boost-1.86.0/boost-1.86.0-cmake.zip |
| Boost.Polygon (Voronoi utilities) | PrusaSlicer 3.0.0-beta1 | BSL-1.0 | `prusaslicer-boost-licensed.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-biz-cgal-algorithms/include/Slic3r/Biz/CGAL/Algorithms/VoronoiVisualUtils.hpp |
| Boost.PropertyTree (parser error) | PrusaSlicer 3.0.0-beta1 | BSL-1.0 | `prusaslicer-boost-licensed.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/FileParserError.hpp |
| c-blosc | 1.21.6 | BSD-3-Clause AND BSD-2-Clause AND MIT AND Zlib | `Blosc/LICENSE.txt`, `Blosc/LICENSES/BITSHUFFLE.txt`, `Blosc/LICENSES/FASTLZ.txt`, `Blosc/LICENSES/LZ4.txt`, `Blosc/LICENSES/SNAPPY.txt`, `Blosc/LICENSES/STDINT.txt`, `Blosc/LICENSES/ZLIB-NG.txt`, `Blosc/LICENSES/ZLIB.txt` | https://github.com/Blosc/c-blosc/archive/refs/tags/v1.21.6.zip |
| Catch2 (timer) | PrusaSlicer 3.0.0-beta1 | BSL-1.0 | `prusaslicer-boost-licensed.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-base/include/Slic3r/Timer.hpp |
| cereal | 1.3.2 | BSD-3-Clause AND MIT AND Zlib AND (BSL-1.0 OR MIT) | `Cereal/LICENSE`, `cereal-parts.txt`, `Cereal/include/cereal/external/LICENSE`, `Cereal/include/cereal/external/rapidjson/LICENSE`, `Cereal/include/cereal/external/rapidjson/msinttypes/LICENSE`, `Cereal/include/cereal/external/rapidxml/license.txt` | https://github.com/USCiLab/cereal/archive/refs/tags/v1.3.2.zip |
| CGAL | 5.6.2 | GPL-3.0-or-later AND LGPL-3.0-or-later AND BSL-1.0 AND MIT AND LicenseRef-RFL | `CGAL/LICENSE.md`, `CGAL/Installation/LICENSE`, `CGAL/Installation/LICENSE.GPL`, `CGAL/Installation/LICENSE.LGPL`, `CGAL/Installation/LICENSE.BSL`, `CGAL/Installation/LICENSE.RFL`, `cgal-polyhedral-envelope.txt` | https://github.com/CGAL/cgal/archive/refs/tags/v5.6.2.zip |
| Clipper | 6.4.2 | BSL-1.0 | `clipper.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/clipper |
| Clipper (128-bit integers) | 6.2.9 | BSL-1.0 | `int128.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/int128/Int128.hpp |
| cppreference.com (binary search) | PrusaSlicer 3.0.0-beta1 | CC-BY-SA-3.0 | `prusaslicer-cppreference.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/libslic3r.h |
| cpptrace | 1.0.4 | MIT | `cpptrace/LICENSE` | https://github.com/jeremy-rifkin/cpptrace/archive/refs/tags/v1.0.4.zip |
| Creality Ender-3 Pro profiles | prusa3d/PrusaSlicer-settings@fbd674184d8569ccbdaf3a05d836223909a1b9b8 | AGPL-3.0-only | `PrusaSlicer/LICENSE` | https://github.com/prusa3d/PrusaSlicer-settings/blob/fbd674184d8569ccbdaf3a05d836223909a1b9b8/live/Creality/0.3.0.ini |
| CuraEngine | PrusaSlicer 3.0.0-beta1 | AGPL-3.0-or-later | `prusaslicer-curaengine.txt`, `PrusaSlicer/LICENSE` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r |
| Eigen | 3.4.0 | MPL-2.0 AND Apache-2.0 AND BSD-3-Clause AND Minpack AND LicenseRef-eigen-parts | `Eigen/COPYING.README`, `Eigen/COPYING.MPL2`, `Eigen/COPYING.APACHE`, `Eigen/COPYING.BSD`, `Eigen/COPYING.MINPACK`, `Eigen/COPYING.LGPL`, `Eigen/COPYING.GPL`, `eigen-parts.txt` | https://gitlab.com/libeigen/eigen/-/archive/3.4.0/eigen-3.4.0.zip |
| Fast-Quadric-Mesh-Simplification | PrusaSlicer 3.0.0-beta1 | MIT | `prusaslicer-mesh-simplification.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-biz-algorithms/src/Slic3r/Biz/Algorithms/QuadricEdgeCollapse.cpp |
| fast_float | 2.0.0 | MIT | `fast_float.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/fast_float |
| fmt | 12.1.0 | MIT AND BSL-1.0 | `fmt/LICENSE`, `fmt-parts.txt`, `Boost/LICENSE_1_0.txt` | https://github.com/fmtlib/fmt/releases/download/12.1.0/fmt-12.1.0.zip |
| GLU libtess | mesa/glu@0bf42e41c8b63fc2488dd8d41f696310b5a5a6a7 | SGI-B-2.0 | `glu-libtess.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/glu-libtess |
| GMP | 6.3.0 | LGPL-3.0-or-later OR GPL-2.0-or-later | `GMP/AUTHORS`, `GMP/COPYING.LESSERv3`, `GMP/COPYINGv3`, `GMP/COPYINGv2`, `GMP/COPYING` | https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz |
| Grbl | PrusaSlicer 3.0.0-beta1 | GPL-3.0-or-later | `prusaslicer-grbl.txt`, `GMP/COPYINGv3` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libpgcode/src/Slic3r/Biz/libpgcode/ProcessorImpl.cpp |
| heatshrink | 0.4.1 | ISC | `heatshrink/LICENSE` | https://github.com/atomicobject/heatshrink/archive/refs/tags/v0.4.1.zip |
| JSON for Modern C++ | 3.12.0 | MIT AND Apache-2.0 AND CC0-1.0 | `json/LICENSE.MIT`, `json-parts.txt`, `json/LICENSES/Apache-2.0.txt`, `json/LICENSES/BSD-3-Clause.txt`, `expected/COPYING` | https://github.com/nlohmann/json/archive/refs/tags/v3.12.0.zip |
| libassert | 2.2.1 | MIT | `LibAssert/LICENSE` | https://github.com/jeremy-rifkin/libassert/archive/refs/tags/v2.2.1.zip |
| libbgcode | prusa3d/libbgcode@167c8e19a26e74de42bbb3622480ee04a9420394 | AGPL-3.0-only AND BSD-3-Clause | `LibBGCode/LICENSE`, `libbgcode-meatpack.txt` | https://github.com/prusa3d/libbgcode/archive/167c8e19a26e74de42bbb3622480ee04a9420394.zip |
| libdeflate | 1.26 | MIT | `libdeflate/COPYING` | https://github.com/ebiggers/libdeflate/archive/refs/tags/v1.26.zip |
| libigl | PrusaSlicer 3.0.0-beta1 | MPL-2.0 | `libigl.txt`, `OpenVDB/LICENSE` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/libigl |
| libjpeg-turbo | 3.0.1 | IJG AND BSD-3-Clause AND Zlib AND LicenseRef-libjpeg-turbo-parts | `JPEG/LICENSE.md`, `JPEG/README.ijg`, `libjpeg-turbo-neon.txt`, `libjpeg-turbo-parts.txt` | https://github.com/libjpeg-turbo/libjpeg-turbo/archive/refs/tags/3.0.1.zip |
| libpng | 1.6.58 | libpng-2.0 | `PNG/LICENSE`, `PNG/AUTHORS` | https://github.com/pnggroup/libpng/archive/refs/tags/v1.6.58.zip |
| magic_enum | 0.9.7 | MIT | `magic_enum/LICENSE` | https://github.com/Neargye/magic_enum/archive/refs/tags/v0.9.7.zip |
| Marlin | PrusaSlicer 3.0.0-beta1 | GPL-3.0-or-later | `prusaslicer-marlin.txt`, `GMP/COPYINGv3` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libpgcode/src/Slic3r/Biz/libpgcode |
| Math-PlanePath | PrusaSlicer 3.0.0-beta1 | GPL-3.0-or-later | `prusaslicer-math-planepath.txt`, `GMP/COPYINGv3` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/Fill/FillPlanePath.cpp |
| MathGeoLib | PrusaSlicer 3.0.0-beta1 | Apache-2.0 | `prusaslicer-mathgeolib.txt`, `TBB/LICENSE.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/Fill/FillAdaptive.cpp |
| miniz | 2.1.0 | MIT | `miniz/LICENSE`, `miniz-parts.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/miniz |
| MPFR | 4.2.1 | LGPL-3.0-or-later | `MPFR/AUTHORS`, `MPFR/COPYING.LESSER`, `MPFR/COPYING` | https://www.mpfr.org/mpfr-4.2.1/mpfr-4.2.1.tar.bz2 |
| NanoSVG | fltk/nanosvg@abcd277ea45e9098bed752cf9c6875b533c0892f | Zlib AND MIT AND LicenseRef-AGG | `NanoSVG/LICENSE.txt`, `nanosvg-parts.txt` | https://github.com/fltk/nanosvg/archive/abcd277ea45e9098bed752cf9c6875b533c0892f.zip |
| NLopt | 2.5.0 | LGPL-2.1-or-later AND MIT AND BSD-3-Clause | `NLopt/COPYING`, `NLopt/COPYRIGHT`, `NLopt/AUTHORS`, `NLopt/src/algs/ags/COPYRIGHT`, `NLopt/src/algs/bobyqa/COPYRIGHT`, `NLopt/src/algs/cobyla/COPYRIGHT`, `NLopt/src/algs/direct/COPYING`, `NLopt/src/algs/esch/COPYRIGHT`, `NLopt/src/algs/luksan/COPYRIGHT`, `NLopt/src/algs/newuoa/COPYRIGHT`, `NLopt/src/algs/praxis/README`, `NLopt/src/algs/slsqp/COPYRIGHT`, `NLopt/src/algs/stogo/COPYRIGHT`, `NLopt/src/algs/subplex/README`, `nlopt-parts.txt`, `Eigen/COPYING.LGPL` | https://github.com/stevengj/nlopt/archive/v2.5.0.tar.gz |
| oneTBB | 2021.12.0 | Apache-2.0 AND BSD-3-Clause AND MIT AND GPL-3.0-only WITH GCC-exception-3.1 | `TBB/LICENSE.txt`, `TBB/third-party-programs.txt` | https://github.com/oneapi-src/oneTBB/archive/refs/tags/v2021.12.0.zip |
| OpenVDB | 11.0.0 | MPL-2.0 AND BSD-3-Clause | `OpenVDB/openvdb/openvdb/COPYRIGHT`, `OpenVDB/LICENSE`, `openvdb-half.txt` | https://github.com/AcademySoftwareFoundation/openvdb/archive/refs/tags/v11.0.0.zip |
| prio_queue | PrusaSlicer 3.0.0-beta1 | BSL-1.0 | `prusaslicer-boost-licensed.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-biz-algorithms/include/Slic3r/Biz/Algorithms/MutablePriorityQueue.hpp |
| prusa-fdm-mixer | prusa3d/prusa-fdm-mixer@09d372aeccb4f7b9a0efbe59d99d70dba196814a | MIT | `prusa_fdm_mixer/LICENSE` | https://github.com/prusa3d/prusa-fdm-mixer/archive/09d372aeccb4f7b9a0efbe59d99d70dba196814a.zip |
| Qhull | 8.1-alpha3 | Qhull | `Qhull/COPYING.txt` | https://github.com/qhull/qhull/archive/refs/tags/v8.1-alpha3.zip |
| QOI | phoboslab/qoi@6c0831f91ffde5dfe2ceef32cbaff91d62b0e0ee | MIT | `qoi.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/qoi |
| Rapid YAML | 0.10.0 | MIT AND BSL-1.0 AND BSD-2-Clause AND (Apache-2.0 OR BSL-1.0 OR MIT) | `ryml/LICENSE.txt`, `ryml/ext/c4core/LICENSE.txt`, `ryml/ext/c4core/LICENSE-BOOST.txt`, `ryml/ext/c4core/src/c4/ext/debugbreak/COPYING`, `ryml/ext/c4core/src/c4/ext/fast_float/LICENSE-APACHE`, `ryml/ext/c4core/src/c4/ext/fast_float/LICENSE-BOOST`, `ryml/ext/c4core/src/c4/ext/fast_float/LICENSE-MIT`, `ryml-parts.txt` | https://github.com/biojppm/rapidyaml/releases/download/v0.10.0/rapidyaml-0.10.0-src.tgz |
| Ray-triangle intersection by Tomas Moller | PrusaSlicer 3.0.0-beta1 | MIT | `prusaslicer-ray-triangle.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-biz-algorithms/include/Slic3r/Biz/Algorithms/AABBTreeIndirect.hpp |
| RGB and HSV conversion by Jan Winkler | PrusaSlicer 3.0.0-beta1 | BSD-3-Clause | `prusaslicer-color-conversion.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-biz-algorithms/src/Slic3r/Biz/Algorithms/Color.cpp |
| semver.c | 0.2.0 | MIT | `semver.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/semver |
| shared_ptr | PrusaSlicer 3.0.0-beta1 | MIT | `prusaslicer-clonable-ptr.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/slic3r-shared/src/Slic3r/Biz/Config/Legacy/clonable_ptr.hpp |
| SmallVCM | PrusaSlicer 3.0.0-beta1 | MIT | `prusaslicer-smallvcm.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src/libslic3r/src/libslic3r/GCode/ModelVisibility.cpp |
| spdlog | 1.15.3 | MIT | `spdlog/LICENSE` | https://github.com/gabime/spdlog/archive/refs/tags/v1.15.3.zip |
| stb_dxt | PrusaSlicer 3.0.0-beta1 | BSD-2-Clause | `stb_dxt.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/stb_dxt/stb_dxt.h |
| stb_image | stb_image_resize2 2.12, stb_image_write 1.16 | MIT OR Unlicense | `stb_image.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/bundled_deps/stb_image |
| tl::expected | 1.1.0 | CC0-1.0 | `expected/COPYING` | https://github.com/TartanLlama/expected/archive/refs/tags/v1.1.0.zip |
| Web pages (code examples) | PrusaSlicer 3.0.0-beta1 | CC-BY-SA-4.0 AND LicenseRef-web-pages | `prusaslicer-web-pages.txt` | https://github.com/prusa3d/PrusaSlicer/tree/version_3.0.0-beta1/src |
| Zstandard | 1.5.6 | (BSD-3-Clause OR GPL-2.0-only) AND MIT | `zstd/LICENSE`, `zstd/COPYING`, `zstd-parts.txt` | https://github.com/facebook/zstd/releases/download/v1.5.6/zstd-1.5.6.tar.gz |

- **`LicenseRef-…`:** terms with no SPDX id here. `LicenseRef-AGG` is Anti-Grain Geometry's own public license, `LicenseRef-RFL` is CGAL's name for its `LICENSE.RFL`, and `LicenseRef-boost-parts`, `LicenseRef-eigen-parts` and `LicenseRef-libjpeg-turbo-parts` are the short permissive terms of single files, in the text of that name.
- **`LicenseRef-web-pages`:** the code that PrusaSlicer adapted from web pages. `prusaslicer-web-pages.txt` has what each page states. A page without terms gives no permission to use its code, and a credit isn't a license. Of the code that's in the engine, that's so for the text formatter and the bitmask class, which https://github.com/h3ckman/PrusaCore/issues/4 replaces, and for the polynomial for the arcsine.
- **Not in the engine:** the texts cover PrusaSlicer's sources, and four pieces of their code aren't in the binary, because nothing in the slicing core uses them: cppreference's binary search (CC BY-SA 3.0), the regular expression from Stack Overflow (CC BY-SA 4.0), the sphere by Song Ho Ahn, and the writer of PNG files by Ben Bullock.
- **Choices:** a row with "OR" keeps the choice as the project offers it. In three places this engine takes one, and the table names that one. fmt's conversion of durations is offered under the Boost Software License 1.0 or the GPL 2.0 or later, and this engine takes the Boost Software License. Boost's files from libc++ are offered under the MIT license or the University of Illinois license, and this engine takes the MIT license. NanoSVG's parser is based on an example of Anti-Grain Geometry 2.4, which is offered under the BSD 3-Clause license or its own public license, and this engine takes the public license there.
- **More than the engine has:** `TBB/third-party-programs.txt` covers all of oneTBB's sources, its tests and tools too, and `NLopt/src/algs/` has the notices of `ags`, `stogo` and `subplex`, which aren't compiled.

// SPDX-License-Identifier: AGPL-3.0-only

/// One entry of the index behind ``SlicerKitPrusaLicenses/notices()``: what a notice says, and the
/// files that hold its text, in order.
struct LicenseEntry {
    let id: String
    let name: String
    let version: String
    let license: String
    let source: String
    /// Paths in the engine framework's `Licenses/` folder.
    let files: [String]

    /// The PrusaSlicer release whose sources the engine is built from (engine.lock.json, `upstream.tag`).
    private static let prusaSlicer = "3.0.0-beta1"

    /// The commit of h3ckman/PrusaCore the engine is built from (engine.lock.json, `fork.commit`).
    private static let prusaCore = "dcf2f60810141e04472ff1f8e4e87f3adf174b67"

    /// Code from elsewhere inside PrusaSlicer's own sources, at `path`: a file or a folder (GitHub
    /// sends a file's `tree` link to the file). Without a version of its own, it has PrusaSlicer's.
    private static func inPrusaSlicer(_ id: String, _ name: String, _ license: String,
                                      version: String = "PrusaSlicer \(prusaSlicer)", path: String,
                                      files: [String]) -> LicenseEntry {
        LicenseEntry(id: id, name: name, version: version, license: license,
                     source: "https://github.com/prusa3d/PrusaSlicer/tree/version_\(prusaSlicer)/\(path)", files: files)
    }

    /// PrusaSlicer first, then the rest by name. The sources of the libraries are the archives that
    /// PrusaCore's `deps/` downloads. A `LicenseRef-…-parts` is our name for short permissive terms
    /// that have no SPDX id here; the file of that name in the entry has them.
    static let all: [LicenseEntry] = [
        LicenseEntry(id: "prusaslicer", name: "PrusaSlicer", version: "\(prusaSlicer) (PrusaCore core-v3.0.0-beta1-r2)",
                     license: "AGPL-3.0-only", source: "https://github.com/h3ckman/PrusaCore/tree/\(prusaCore)",
                     files: ["PrusaSlicer/AUTHORS.md", "PrusaSlicer/LICENSE"]),
        inPrusaSlicer("admesh", "ADMesh", "GPL-2.0-or-later", path: "bundled_deps/admesh",
                      files: ["admesh.txt", "GMP/COPYINGv2"]),
        inPrusaSlicer("ankerl-unordered-dense", "ankerl::unordered_dense", "MIT", version: "3.1.1", path: "bundled_deps/ankerl",
                      files: ["ankerl.txt"]),
        // Its `copying` file offers its own public license or the Modified BSD license.
        inPrusaSlicer("agg", "Anti-Grain Geometry", "BSD-3-Clause OR LicenseRef-AGG", version: "2.4", path: "bundled_deps/agg/agg",
                      files: ["agg/copying"]),
        inPrusaSlicer("arc-welder", "Arc Welder", "AGPL-3.0-or-later",
                      path: "src/libslic3r/src/libslic3r/Geometry/ArcWelder.cpp",
                      files: ["prusaslicer-arc-welder.txt", "PrusaSlicer/LICENSE"]),
        inPrusaSlicer("bambu-studio", "Bambu Studio", "AGPL-3.0-only",
                      path: "src/libslic3r/src/libslic3r/GCode/ConflictChecker.cpp",
                      files: ["prusaslicer-bambu-studio.txt", "PrusaSlicer/LICENSE"]),
        // Its files from libc++ offer MIT or the University of Illinois license; MIT is the one taken.
        LicenseEntry(id: "boost", name: "Boost", version: "1.86.0",
                     license: "BSL-1.0 AND MIT AND Zlib AND LicenseRef-boost-parts",
                     source: "https://github.com/boostorg/boost/releases/download/boost-1.86.0/boost-1.86.0-cmake.zip",
                     files: ["Boost/LICENSE_1_0.txt", "boost-parts.txt"]),
        // prusaslicer-boost-licensed.txt has the notices of four pieces of code, each an entry here.
        inPrusaSlicer("boost-polygon", "Boost.Polygon (Voronoi utilities)", "BSL-1.0",
                      path: "src/slic3r-biz-cgal-algorithms/include/Slic3r/Biz/CGAL/Algorithms/VoronoiVisualUtils.hpp",
                      files: ["prusaslicer-boost-licensed.txt"]),
        inPrusaSlicer("boost-property-tree", "Boost.PropertyTree (parser error)", "BSL-1.0",
                      path: "src/libslic3r/src/libslic3r/FileParserError.hpp",
                      files: ["prusaslicer-boost-licensed.txt"]),
        LicenseEntry(id: "blosc", name: "c-blosc", version: "1.21.6",
                     license: "BSD-3-Clause AND BSD-2-Clause AND MIT AND Zlib",
                     source: "https://github.com/Blosc/c-blosc/archive/refs/tags/v1.21.6.zip",
                     files: ["Blosc/LICENSE.txt", "Blosc/LICENSES/BITSHUFFLE.txt", "Blosc/LICENSES/FASTLZ.txt",
                             "Blosc/LICENSES/LZ4.txt", "Blosc/LICENSES/SNAPPY.txt", "Blosc/LICENSES/STDINT.txt",
                             "Blosc/LICENSES/ZLIB-NG.txt", "Blosc/LICENSES/ZLIB.txt"]),
        inPrusaSlicer("catch2", "Catch2 (timer)", "BSL-1.0", path: "src/slic3r-base/include/Slic3r/Timer.hpp",
                      files: ["prusaslicer-boost-licensed.txt"]),
        // The parts are its base64 code (Zlib), RapidJSON (MIT, with a BSD header) and RapidXml
        // (Boost or MIT). RapidJSON's file only names the MIT license; RapidXml's has its text.
        LicenseEntry(id: "cereal", name: "cereal", version: "1.3.2",
                     license: "BSD-3-Clause AND MIT AND Zlib AND (BSL-1.0 OR MIT)",
                     source: "https://github.com/USCiLab/cereal/archive/refs/tags/v1.3.2.zip",
                     files: ["Cereal/LICENSE", "cereal-parts.txt", "Cereal/include/cereal/external/LICENSE",
                             "Cereal/include/cereal/external/rapidjson/LICENSE",
                             "Cereal/include/cereal/external/rapidjson/msinttypes/LICENSE",
                             "Cereal/include/cereal/external/rapidxml/license.txt"]),
        // The licenses its own LICENSE file names for the library, without the commercial one, and
        // the MIT license of Polyhedral_envelope.h.
        LicenseEntry(id: "cgal", name: "CGAL", version: "5.6.2",
                     license: "GPL-3.0-or-later AND LGPL-3.0-or-later AND BSL-1.0 AND MIT AND LicenseRef-RFL",
                     source: "https://github.com/CGAL/cgal/archive/refs/tags/v5.6.2.zip",
                     files: ["CGAL/LICENSE.md", "CGAL/Installation/LICENSE", "CGAL/Installation/LICENSE.GPL",
                             "CGAL/Installation/LICENSE.LGPL", "CGAL/Installation/LICENSE.BSL",
                             "CGAL/Installation/LICENSE.RFL", "cgal-polyhedral-envelope.txt"]),
        inPrusaSlicer("clipper", "Clipper", "BSL-1.0", version: "6.4.2", path: "bundled_deps/clipper", files: ["clipper.txt"]),
        inPrusaSlicer("clipper-int128", "Clipper (128-bit integers)", "BSL-1.0", version: "6.2.9",
                      path: "bundled_deps/int128/Int128.hpp", files: ["int128.txt"]),
        // The notice links to its license, whose text the framework doesn't have.
        inPrusaSlicer("cppreference", "cppreference.com (binary search)", "CC-BY-SA-3.0",
                      path: "src/libslic3r/src/libslic3r/libslic3r.h", files: ["prusaslicer-cppreference.txt"]),
        LicenseEntry(id: "cpptrace", name: "cpptrace", version: "1.0.4", license: "MIT",
                     source: "https://github.com/jeremy-rifkin/cpptrace/archive/refs/tags/v1.0.4.zip",
                     files: ["cpptrace/LICENSE"]),
        // Prusa's profiles for PrusaSlicer 2, which PrusaCore converted (tools/creality/convert.py). The
        // License file of their repository is the AGPL's text, as PrusaSlicer's is.
        LicenseEntry(id: "creality-profiles", name: "Creality Ender-3 Pro profiles",
                     version: "prusa3d/PrusaSlicer-settings@fbd674184d8569ccbdaf3a05d836223909a1b9b8", license: "AGPL-3.0-only",
                     source: "https://github.com/prusa3d/PrusaSlicer-settings/blob/fbd674184d8569ccbdaf3a05d836223909a1b9b8/live/Creality/0.3.0.ini",
                     files: ["PrusaSlicer/LICENSE"]),
        inPrusaSlicer("curaengine", "CuraEngine", "AGPL-3.0-or-later", path: "src/libslic3r/src/libslic3r",
                      files: ["prusaslicer-curaengine.txt", "PrusaSlicer/LICENSE"]),
        // Its COPYING files include the LGPL 2.1 and the GPL 3; no header in the engine's Eigen is under either.
        LicenseEntry(id: "eigen", name: "Eigen", version: "3.4.0",
                     license: "MPL-2.0 AND Apache-2.0 AND BSD-3-Clause AND Minpack AND LicenseRef-eigen-parts",
                     source: "https://gitlab.com/libeigen/eigen/-/archive/3.4.0/eigen-3.4.0.zip",
                     files: ["Eigen/COPYING.README", "Eigen/COPYING.MPL2", "Eigen/COPYING.APACHE", "Eigen/COPYING.BSD",
                             "Eigen/COPYING.MINPACK", "Eigen/COPYING.LGPL", "Eigen/COPYING.GPL", "eigen-parts.txt"]),
        inPrusaSlicer("fast-quadric-mesh-simplification", "Fast-Quadric-Mesh-Simplification", "MIT",
                      path: "src/slic3r-biz-algorithms/src/Slic3r/Biz/Algorithms/QuadricEdgeCollapse.cpp",
                      files: ["prusaslicer-mesh-simplification.txt"]),
        inPrusaSlicer("fast-float", "fast_float", "MIT", version: "2.0.0", path: "bundled_deps/fast_float", files: ["fast_float.txt"]),
        // Its conversion of durations is offered under the Boost license or the GPL 2; Boost's is the one taken.
        LicenseEntry(id: "fmt", name: "fmt", version: "12.1.0", license: "MIT AND BSL-1.0",
                     source: "https://github.com/fmtlib/fmt/releases/download/12.1.0/fmt-12.1.0.zip",
                     files: ["fmt/LICENSE", "fmt-parts.txt", "Boost/LICENSE_1_0.txt"]),
        // Its README names the commit it's derived from.
        inPrusaSlicer("glu-libtess", "GLU libtess", "SGI-B-2.0", version: "mesa/glu@0bf42e41c8b63fc2488dd8d41f696310b5a5a6a7",
                      path: "bundled_deps/glu-libtess", files: ["glu-libtess.txt"]),
        // GMP's sources offer either license, "or both in parallel".
        LicenseEntry(id: "gmp", name: "GMP", version: "6.3.0", license: "LGPL-3.0-or-later OR GPL-2.0-or-later",
                     source: "https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz",
                     files: ["GMP/AUTHORS", "GMP/COPYING.LESSERv3", "GMP/COPYINGv3", "GMP/COPYINGv2", "GMP/COPYING"]),
        inPrusaSlicer("grbl", "Grbl", "GPL-3.0-or-later", path: "src/libpgcode/src/Slic3r/Biz/libpgcode/ProcessorImpl.cpp",
                      files: ["prusaslicer-grbl.txt", "GMP/COPYINGv3"]),
        LicenseEntry(id: "heatshrink", name: "heatshrink", version: "0.4.1", license: "ISC",
                     source: "https://github.com/atomicobject/heatshrink/archive/refs/tags/v0.4.1.zip",
                     files: ["heatshrink/LICENSE"]),
        // Its LICENSES folder also has the BSD license's form, which none of its headers names.
        LicenseEntry(id: "nlohmann-json", name: "JSON for Modern C++", version: "3.12.0",
                     license: "MIT AND Apache-2.0 AND CC0-1.0",
                     source: "https://github.com/nlohmann/json/archive/refs/tags/v3.12.0.zip",
                     files: ["json/LICENSE.MIT", "json-parts.txt", "json/LICENSES/Apache-2.0.txt",
                             "json/LICENSES/BSD-3-Clause.txt", "expected/COPYING"]),
        LicenseEntry(id: "libassert", name: "libassert", version: "2.2.1", license: "MIT",
                     source: "https://github.com/jeremy-rifkin/libassert/archive/refs/tags/v2.2.1.zip",
                     files: ["LibAssert/LICENSE"]),
        // The BSD license is that of MeatPack, inside it.
        LicenseEntry(id: "libbgcode", name: "libbgcode", version: "prusa3d/libbgcode@167c8e19a26e74de42bbb3622480ee04a9420394",
                     license: "AGPL-3.0-only AND BSD-3-Clause",
                     source: "https://github.com/prusa3d/libbgcode/archive/167c8e19a26e74de42bbb3622480ee04a9420394.zip",
                     files: ["LibBGCode/LICENSE", "libbgcode-meatpack.txt"]),
        LicenseEntry(id: "libdeflate", name: "libdeflate", version: "1.26", license: "MIT",
                     source: "https://github.com/ebiggers/libdeflate/archive/refs/tags/v1.26.zip",
                     files: ["libdeflate/COPYING"]),
        inPrusaSlicer("libigl", "libigl", "MPL-2.0", path: "bundled_deps/libigl", files: ["libigl.txt", "OpenVDB/LICENSE"]),
        LicenseEntry(id: "libjpeg-turbo", name: "libjpeg-turbo", version: "3.0.1",
                     license: "IJG AND BSD-3-Clause AND Zlib AND LicenseRef-libjpeg-turbo-parts",
                     source: "https://github.com/libjpeg-turbo/libjpeg-turbo/archive/refs/tags/3.0.1.zip",
                     files: ["JPEG/LICENSE.md", "JPEG/README.ijg", "libjpeg-turbo-neon.txt", "libjpeg-turbo-parts.txt"]),
        LicenseEntry(id: "libpng", name: "libpng", version: "1.6.58", license: "libpng-2.0",
                     source: "https://github.com/pnggroup/libpng/archive/refs/tags/v1.6.58.zip",
                     files: ["PNG/LICENSE", "PNG/AUTHORS"]),
        LicenseEntry(id: "magic-enum", name: "magic_enum", version: "0.9.7", license: "MIT",
                     source: "https://github.com/Neargye/magic_enum/archive/refs/tags/v0.9.7.zip",
                     files: ["magic_enum/LICENSE"]),
        inPrusaSlicer("marlin", "Marlin", "GPL-3.0-or-later", path: "src/libpgcode/src/Slic3r/Biz/libpgcode",
                      files: ["prusaslicer-marlin.txt", "GMP/COPYINGv3"]),
        inPrusaSlicer("math-planepath", "Math-PlanePath", "GPL-3.0-or-later",
                      path: "src/libslic3r/src/libslic3r/Fill/FillPlanePath.cpp",
                      files: ["prusaslicer-math-planepath.txt", "GMP/COPYINGv3"]),
        inPrusaSlicer("mathgeolib", "MathGeoLib", "Apache-2.0", path: "src/libslic3r/src/libslic3r/Fill/FillAdaptive.cpp",
                      files: ["prusaslicer-mathgeolib.txt", "TBB/LICENSE.txt"]),
        // Its README-Prusa.txt says what PrusaSlicer changed.
        inPrusaSlicer("miniz", "miniz", "MIT", version: "2.1.0", path: "bundled_deps/miniz", files: ["miniz/LICENSE", "miniz-parts.txt"]),
        LicenseEntry(id: "mpfr", name: "MPFR", version: "4.2.1", license: "LGPL-3.0-or-later",
                     source: "https://www.mpfr.org/mpfr-4.2.1/mpfr-4.2.1.tar.bz2",
                     files: ["MPFR/AUTHORS", "MPFR/COPYING.LESSER", "MPFR/COPYING"]),
        // Its parser is based on Anti-Grain Geometry (that library's own license) and canvg (MIT).
        LicenseEntry(id: "nanosvg", name: "NanoSVG", version: "fltk/nanosvg@abcd277ea45e9098bed752cf9c6875b533c0892f",
                     license: "Zlib AND MIT AND LicenseRef-AGG",
                     source: "https://github.com/fltk/nanosvg/archive/abcd277ea45e9098bed752cf9c6875b533c0892f.zip",
                     files: ["NanoSVG/LICENSE.txt", "nanosvg-parts.txt"]),
        // Its COPYING names the LGPL 2.1 without its text, which Eigen's file has.
        LicenseEntry(id: "nlopt", name: "NLopt", version: "2.5.0", license: "LGPL-2.1-or-later AND MIT AND BSD-3-Clause",
                     source: "https://github.com/stevengj/nlopt/archive/v2.5.0.tar.gz",
                     files: ["NLopt/COPYING", "NLopt/COPYRIGHT", "NLopt/AUTHORS", "NLopt/src/algs/ags/COPYRIGHT",
                             "NLopt/src/algs/bobyqa/COPYRIGHT", "NLopt/src/algs/cobyla/COPYRIGHT",
                             "NLopt/src/algs/direct/COPYING", "NLopt/src/algs/esch/COPYRIGHT",
                             "NLopt/src/algs/luksan/COPYRIGHT", "NLopt/src/algs/newuoa/COPYRIGHT",
                             "NLopt/src/algs/praxis/README", "NLopt/src/algs/slsqp/COPYRIGHT",
                             "NLopt/src/algs/stogo/COPYRIGHT", "NLopt/src/algs/subplex/README", "nlopt-parts.txt",
                             "Eigen/COPYING.LGPL"]),
        // third-party-programs.txt covers all of oneTBB's sources, its tests and tools too.
        LicenseEntry(id: "onetbb", name: "oneTBB", version: "2021.12.0",
                     license: "Apache-2.0 AND BSD-3-Clause AND MIT AND GPL-3.0-only WITH GCC-exception-3.1",
                     source: "https://github.com/oneapi-src/oneTBB/archive/refs/tags/v2021.12.0.zip",
                     files: ["TBB/LICENSE.txt", "TBB/third-party-programs.txt"]),
        LicenseEntry(id: "openvdb", name: "OpenVDB", version: "11.0.0", license: "MPL-2.0 AND BSD-3-Clause",
                     source: "https://github.com/AcademySoftwareFoundation/openvdb/archive/refs/tags/v11.0.0.zip",
                     files: ["OpenVDB/openvdb/openvdb/COPYRIGHT", "OpenVDB/LICENSE", "openvdb-half.txt"]),
        inPrusaSlicer("prio-queue", "prio_queue", "BSL-1.0",
                      path: "src/slic3r-biz-algorithms/include/Slic3r/Biz/Algorithms/MutablePriorityQueue.hpp",
                      files: ["prusaslicer-boost-licensed.txt"]),
        LicenseEntry(id: "prusa-fdm-mixer", name: "prusa-fdm-mixer",
                     version: "prusa3d/prusa-fdm-mixer@09d372aeccb4f7b9a0efbe59d99d70dba196814a", license: "MIT",
                     source: "https://github.com/prusa3d/prusa-fdm-mixer/archive/09d372aeccb4f7b9a0efbe59d99d70dba196814a.zip",
                     files: ["prusa_fdm_mixer/LICENSE"]),
        LicenseEntry(id: "qhull", name: "Qhull", version: "8.1-alpha3", license: "Qhull",
                     source: "https://github.com/qhull/qhull/archive/refs/tags/v8.1-alpha3.zip", files: ["Qhull/COPYING.txt"]),
        inPrusaSlicer("qoi", "QOI", "MIT", version: "phoboslab/qoi@6c0831f91ffde5dfe2ceef32cbaff91d62b0e0ee",
                      path: "bundled_deps/qoi", files: ["qoi.txt"]),
        // The parts are c4core's: inplace_function (Boost), debugbreak (BSD), random numbers (MIT) and
        // fast_float (any of three).
        LicenseEntry(id: "rapidyaml", name: "Rapid YAML", version: "0.10.0",
                     license: "MIT AND BSL-1.0 AND BSD-2-Clause AND (Apache-2.0 OR BSL-1.0 OR MIT)",
                     source: "https://github.com/biojppm/rapidyaml/releases/download/v0.10.0/rapidyaml-0.10.0-src.tgz",
                     files: ["ryml/LICENSE.txt", "ryml/ext/c4core/LICENSE.txt", "ryml/ext/c4core/LICENSE-BOOST.txt",
                             "ryml/ext/c4core/src/c4/ext/debugbreak/COPYING",
                             "ryml/ext/c4core/src/c4/ext/fast_float/LICENSE-APACHE",
                             "ryml/ext/c4core/src/c4/ext/fast_float/LICENSE-BOOST",
                             "ryml/ext/c4core/src/c4/ext/fast_float/LICENSE-MIT", "ryml-parts.txt"]),
        inPrusaSlicer("moller-ray-triangle", "Ray-triangle intersection by Tomas Moller", "MIT",
                      path: "src/slic3r-biz-algorithms/include/Slic3r/Biz/Algorithms/AABBTreeIndirect.hpp",
                      files: ["prusaslicer-ray-triangle.txt"]),
        inPrusaSlicer("rgb-hsv-conversion", "RGB and HSV conversion by Jan Winkler", "BSD-3-Clause",
                      path: "src/slic3r-biz-algorithms/src/Slic3r/Biz/Algorithms/Color.cpp",
                      files: ["prusaslicer-color-conversion.txt"]),
        inPrusaSlicer("semver", "semver.c", "MIT", version: "0.2.0", path: "bundled_deps/semver", files: ["semver.txt"]),
        inPrusaSlicer("shared-ptr", "shared_ptr", "MIT",
                      path: "src/slic3r-shared/src/Slic3r/Biz/Config/Legacy/clonable_ptr.hpp",
                      files: ["prusaslicer-clonable-ptr.txt"]),
        inPrusaSlicer("smallvcm", "SmallVCM", "MIT", path: "src/libslic3r/src/libslic3r/GCode/ModelVisibility.cpp",
                      files: ["prusaslicer-smallvcm.txt"]),
        LicenseEntry(id: "spdlog", name: "spdlog", version: "1.15.3", license: "MIT",
                     source: "https://github.com/gabime/spdlog/archive/refs/tags/v1.15.3.zip", files: ["spdlog/LICENSE"]),
        inPrusaSlicer("stb-dxt", "stb_dxt", "BSD-2-Clause", path: "bundled_deps/stb_dxt/stb_dxt.h", files: ["stb_dxt.txt"]),
        inPrusaSlicer("stb-image", "stb_image", "MIT OR Unlicense", version: "stb_image_resize2 2.12, stb_image_write 1.16",
                      path: "bundled_deps/stb_image", files: ["stb_image.txt"]),
        LicenseEntry(id: "tl-expected", name: "tl::expected", version: "1.1.0", license: "CC0-1.0",
                     source: "https://github.com/TartanLlama/expected/archive/refs/tags/v1.1.0.zip",
                     files: ["expected/COPYING"]),
        // Seven pages. One is under CC BY-SA 4.0; the LicenseRef is our name for what the others state,
        // which for some is nothing.
        inPrusaSlicer("web-pages", "Web pages (code examples)", "CC-BY-SA-4.0 AND LicenseRef-web-pages", path: "src",
                      files: ["prusaslicer-web-pages.txt"]),
        // zstd's sources offer either license; the MIT license is that of its divsufsort.
        LicenseEntry(id: "zstd", name: "Zstandard", version: "1.5.6", license: "(BSD-3-Clause OR GPL-2.0-only) AND MIT",
                     source: "https://github.com/facebook/zstd/releases/download/v1.5.6/zstd-1.5.6.tar.gz",
                     files: ["zstd/LICENSE", "zstd/COPYING", "zstd-parts.txt"]),
    ]
}

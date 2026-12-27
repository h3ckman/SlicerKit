// SPDX-License-Identifier: AGPL-3.0-only

/// One entry of the index behind ``SlicerKitOrcaLicenses/notices()``: what a notice says, and the
/// files that hold its text, in order.
struct LicenseEntry {
    enum File {
        /// A file in the engine framework's `Licenses/` folder.
        case engine(String)
        /// A file in this target's `Licenses/` resources: a text the framework lacks.
        case package(String)
    }

    let id: String
    let name: String
    let version: String
    let license: String
    let source: String
    let files: [File]

    /// The commit of h3ckman/OrcaCore the engine is built from (engine.lock.json, `fork.commit`),
    /// the version of what lives in OrcaSlicer's own sources.
    private static let orcaCore = "03285e70cd5ec5d17ed8307e62c610f9d2f2f5e6"

    /// A library in OrcaSlicer's `deps_src/`.
    private static func inOrcaSlicer(_ id: String, _ name: String, _ license: String, folder: String,
                                     files: [File]) -> LicenseEntry {
        inOrcaSlicer(id, name, license, path: "deps_src/\(folder)", files: files)
    }

    /// Code inside OrcaSlicer's own sources, at `path`: a file or a folder (GitHub sends a file's
    /// `tree` link to the file).
    private static func inOrcaSlicer(_ id: String, _ name: String, _ license: String, path: String,
                                     files: [File]) -> LicenseEntry {
        LicenseEntry(id: id, name: name, version: "h3ckman/OrcaCore@\(orcaCore)", license: license,
                     source: "https://github.com/h3ckman/OrcaCore/tree/\(orcaCore)/\(path)", files: files)
    }

    /// Code inside assimp's `contrib/`, which the assimp the engine links compiles or includes.
    private static func inAssimp(_ id: String, _ name: String, _ version: String, _ license: String, folder: String,
                                 files: [File]) -> LicenseEntry {
        inAssimp(id, name, version, license, path: "contrib/\(folder)", files: files)
    }

    /// Code from elsewhere inside assimp's own sources, at `path`.
    private static func inAssimp(_ id: String, _ name: String, _ version: String, _ license: String, path: String,
                                 files: [File]) -> LicenseEntry {
        LicenseEntry(id: id, name: name, version: version, license: license,
                     source: "https://github.com/assimp/assimp/tree/v5.4.3/\(path)", files: files)
    }

    /// OrcaSlicer first, then the rest by name. An entry says what its row in third-party.json
    /// says (`SlicerKitOrcaLicensesTests`). A library's last package file has the notices and the
    /// copyright holders of its source files that its own license files leave out.
    static let all: [LicenseEntry] = [
        LicenseEntry(id: "orcacore", name: "OrcaCore (OrcaSlicer's slicing core)", version: "core-v2.5.4-r1",
                     license: "AGPL-3.0-only",
                     source: "https://github.com/h3ckman/OrcaCore/releases/tag/core-v2.5.4-r1",
                     files: [.package("OrcaSlicer-credit.txt"), .engine("OrcaSlicer/LICENSE.txt")]),
        inOrcaSlicer("admesh", "ADMesh", "GPL-2.0-or-later", folder: "admesh",
                     files: [.engine("source-notices/admesh.txt"), .engine("GMP/COPYINGv2")]),
        inOrcaSlicer("ankerl-unordered-dense", "ankerl::unordered_dense", "MIT", folder: "ankerl",
                     files: [.engine("source-notices/ankerl-unordered_dense.txt")]),
        // Of the two licenses its `copying` file offers, the Modified BSD license is the one taken.
        inOrcaSlicer("agg", "Anti-Grain Geometry", "BSD-3-Clause", folder: "agg", files: [.package("agg.txt")]),
        // A few of its files are under short permissive terms that the kit's table has no id for
        // (h3ckman/forge#412): Silicon Graphics', Hewlett-Packard's, Alexandre Courpron's, Paul Moore's.
        LicenseEntry(id: "boost", name: "Boost", version: "1.84.0", license: "BSL-1.0 AND MIT AND Zlib",
                     source: "https://github.com/boostorg/boost/releases/tag/boost-1.84.0",
                     files: [.engine("Boost/LICENSE_1_0.txt"), .package("boost-parts.txt")]),
        inOrcaSlicer("boost-polygon", "Boost.Polygon (Voronoi utilities)", "BSL-1.0", path: "src/libslic3r/Geometry",
                     files: [.package("boost-polygon.txt"), .engine("Boost/LICENSE_1_0.txt")]),
        LicenseEntry(id: "blosc", name: "c-blosc", version: "v1.17.0_tm",
                     license: "BSD-3-Clause AND MIT AND BSD-2-Clause AND Zlib",
                     source: "https://github.com/tamasmeszaros/c-blosc/tree/v1.17.0_tm",
                     files: [.engine("Blosc/LICENSES/BLOSC.txt"), .engine("Blosc/LICENSES/BITSHUFFLE.txt"),
                             .engine("Blosc/LICENSES/FASTLZ.txt"), .engine("Blosc/LICENSES/LZ4.txt"),
                             .engine("Blosc/LICENSES/SNAPPY.txt"), .engine("Blosc/LICENSES/STDINT.txt"),
                             .engine("Blosc/LICENSES/ZLIB.txt")]),
        LicenseEntry(id: "cereal", name: "cereal", version: "1.3.0", license: "BSD-3-Clause",
                     source: "https://github.com/USCiLab/cereal/tree/v1.3.0",
                     files: [.engine("Cereal/LICENSE"), .package("cereal-optional.txt")]),
        // The licenses CGAL's headers (include/) name, file by file, without the commercial one
        // most of them offer instead.
        LicenseEntry(id: "cgal", name: "CGAL", version: "6.2.1",
                     license: "GPL-3.0-or-later AND GPL-3.0-only AND GPL-2.0-or-later AND LGPL-3.0-or-later"
                         + " AND BSL-1.0 AND MIT AND CC0-1.0 AND LicenseRef-RFL",
                     source: "https://github.com/CGAL/cgal/releases/tag/v6.2.1",
                     files: [.engine("CGAL/LICENSE"), .engine("CGAL/LICENSE.GPL"),
                             .engine("CGAL/LICENSES/GPL-2.0-or-later.txt"), .engine("CGAL/LICENSE.LGPL"),
                             .engine("CGAL/LICENSE.BSL"), .engine("CGAL/LICENSES/MIT.txt"),
                             .engine("CGAL/LICENSES/CC0-1.0.txt"), .engine("CGAL/LICENSE.RFL"),
                             .package("cgal-parts.txt")]),
        inAssimp("clipper", "Clipper", "6.4.2", "BSL-1.0", folder: "clipper",
                 files: [.package("clipper.txt")]),
        inOrcaSlicer("clipper-int128", "Clipper (128-bit integers)", "BSL-1.0", path: "src/libslic3r/Int128.hpp",
                     files: [.package("clipper-int128.txt"), .engine("Boost/LICENSE_1_0.txt")]),
        inOrcaSlicer("clipper2", "Clipper2", "BSL-1.0", folder: "clipper2",
                     files: [.engine("source-notices/Clipper2.txt"), .engine("Boost/LICENSE_1_0.txt")]),
        inOrcaSlicer("imgui", "Dear ImGui", "MIT", folder: "imgui", files: [.engine("imgui/LICENSE.txt")]),
        LicenseEntry(id: "draco", name: "Draco", version: "1.5.7", license: "Apache-2.0",
                     source: "https://github.com/google/draco/tree/1.5.7",
                     files: [.engine("Draco/LICENSE"), .package("draco-authors.txt")]),
        inOrcaSlicer("earcut", "earcut.hpp", "ISC", folder: "earcut", files: [.engine("earcut/LICENSE")]),
        LicenseEntry(id: "eigen", name: "Eigen", version: "5.0.1",
                     license: "MPL-2.0 AND Apache-2.0 AND BSD-3-Clause AND Minpack",
                     source: "https://gitlab.com/libeigen/eigen/-/tree/5.0.1",
                     files: [.engine("Eigen/COPYING.README"), .engine("Eigen/COPYING.MPL2"),
                             .engine("Eigen/COPYING.APACHE"), .engine("Eigen/COPYING.BSD"),
                             .engine("Eigen/COPYING.MINPACK"), .package("eigen-parts.txt")]),
        LicenseEntry(id: "expat", name: "Expat", version: "2.10.0", license: "MIT AND CC0-1.0",
                     source: "https://github.com/libexpat/libexpat/releases/tag/R_2_10_0",
                     files: [.engine("EXPAT/COPYING"), .package("expat-authors.txt"),
                             .engine("CGAL/LICENSES/CC0-1.0.txt")]),
        inOrcaSlicer("fast-float", "fast_float", "MIT", folder: "fast_float",
                     files: [.engine("source-notices/fast_float.txt")]),
        // PrusaSlicer deleted the file that carried its notice, and kept the code.
        inOrcaSlicer("fast-quadric-mesh-simplification", "Fast-Quadric-Mesh-Simplification", "MIT",
                     path: "src/libslic3r/QuadricEdgeCollapse.cpp",
                     files: [.package("fast-quadric-mesh-simplification.txt")]),
        inOrcaSlicer("filament-mixer", "FilamentMixer", "MIT", path: "src/libslic3r/FilamentMixerModel.hpp",
                     files: [.package("filament-mixer.txt")]),
        inOrcaSlicer("geometric-tools", "Geometric Tools", "BSL-1.0", path: "src/libslic3r/MeasureUtils.hpp",
                     files: [.package("geometric-tools.txt"), .engine("Boost/LICENSE_1_0.txt")]),
        inOrcaSlicer("glu-libtess", "GLU libtess", "SGI-B-2.0", folder: "glu-libtess",
                     files: [.engine("source-notices/glu-libtess.txt")]),
        // GMP's sources offer either license, "or both in parallel".
        LicenseEntry(id: "gmp", name: "GMP", version: "6.3.0", license: "LGPL-3.0-or-later OR GPL-2.0-or-later",
                     source: "https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz",
                     files: [.engine("GMP/COPYING.LESSERv3"), .engine("GMP/COPYINGv3"), .engine("GMP/COPYINGv2")]),
        inOrcaSlicer("gnuplot-colorbrewer", "gnuplot-colorbrewer", "Apache-2.0", path: "src/libslic3r/Slicing.cpp",
                     files: [.package("gnuplot-colorbrewer.txt"), .engine("TBB/LICENSE.txt")]),
        inOrcaSlicer("imguizmo", "ImGuizmo", "MIT", folder: "imguizmo", files: [.engine("imguizmo/LICENSE")]),
        inAssimp("irrxml", "irrXML", "assimp 5.4.3", "Zlib", path: "include/assimp/fast_atof.h",
                 files: [.package("irrxml.txt")]),
        inOrcaSlicer("nlohmann-json", "JSON for Modern C++", "MIT AND Apache-2.0 AND CC0-1.0", folder: "nlohmann",
                     files: [.engine("source-notices/nlohmann-json.txt"), .package("nlohmann-json-parts.txt"),
                             .engine("TBB/LICENSE.txt"), .engine("CGAL/LICENSES/CC0-1.0.txt")]),
        inOrcaSlicer("libigl", "libigl", "MPL-2.0", folder: "libigl",
                     files: [.engine("source-notices/libigl.txt"), .engine("Eigen/COPYING.MPL2")]),
        // Its LICENSE.md leaves the IJG license to README.ijg and its Neon code's zlib license to the
        // sources; the framework has neither.
        LicenseEntry(id: "libjpeg-turbo", name: "libjpeg-turbo", version: "3.2.0",
                     license: "IJG AND BSD-3-Clause AND Zlib",
                     source: "https://github.com/libjpeg-turbo/libjpeg-turbo/tree/3.2.0",
                     files: [.engine("JPEG/LICENSE.md"), .package("libjpeg-turbo-README.ijg"),
                             .package("libjpeg-turbo-neon.txt"), .package("libjpeg-turbo-parts.txt")]),
        // Nothing in its sources says "or later". The LGPL 3 adds to the GPL 3, so both are here.
        inOrcaSlicer("libnest2d", "libnest2d", "LGPL-3.0-only", folder: "libnest2d",
                     files: [.engine("libnest2d/LICENSE.txt"), .engine("GMP/COPYINGv3")]),
        LicenseEntry(id: "libnoise", name: "libnoise", version: "1.0", license: "LGPL-2.1-or-later",
                     source: "https://github.com/SoftFever/Orca-deps-libnoise/tree/1.0",
                     files: [.engine("source-notices/libnoise.txt"), .engine("OCCT/LICENSE_LGPL_21.txt")]),
        LicenseEntry(id: "libpng", name: "libpng", version: "1.6.59", license: "libpng-2.0",
                     source: "https://github.com/glennrp/libpng/tree/v1.6.59", files: [.engine("PNG/LICENSE")]),
        // The code came into PrusaSlicer in August 2019, between LLVM 8 and 9; LLVM 9's file holds its
        // new license and the old one.
        inOrcaSlicer("llvm", "LLVM", "Apache-2.0 WITH LLVM-exception AND NCSA", path: "src/libslic3r/utils.cpp",
                     files: [.package("llvm.txt")]),
        inOrcaSlicer("mathgeolib", "MathGeoLib", "Apache-2.0", path: "src/libslic3r/Fill/FillAdaptive.cpp",
                     files: [.package("mathgeolib.txt"), .engine("TBB/LICENSE.txt")]),
        inOrcaSlicer("mcut", "MCUT", "GPL-3.0-only", folder: "mcut",
                     files: [.engine("mcut/LICENSE.txt"), .engine("mcut/LICENSE.GPL.txt")]),
        inOrcaSlicer("md4c", "MD4C", "MIT", folder: "md4c", files: [.engine("md4c/LICENSE.md")]),
        // mdns is in the public domain; cxmdns, its C++ wrapper, is under OrcaSlicer's license.
        inOrcaSlicer("mdns", "mdns and cxmdns", "LicenseRef-mdns-public-domain AND AGPL-3.0-only", folder: "mdns",
                     files: [.engine("mdns/NOTICE.md"), .engine("OrcaSlicer/LICENSE.txt")]),
        inOrcaSlicer("minilzo", "miniLZO", "GPL-2.0-or-later", folder: "minilzo", files: [.engine("minilzo/COPYING")]),
        inOrcaSlicer("miniz", "miniz", "MIT", folder: "miniz",
                     files: [.engine("miniz/LICENSE"), .package("miniz-zip.txt")]),
        // Its decryption code is Info-ZIP's.
        inAssimp("minizip", "minizip", "1.1", "Zlib AND Info-ZIP", folder: "unzip",
                 files: [.package("minizip.txt")]),
        LicenseEntry(id: "mpfr", name: "MPFR", version: "4.2.2", license: "LGPL-3.0-or-later",
                     source: "https://ftp.gnu.org/gnu/mpfr/mpfr-4.2.2.tar.bz2",
                     files: [.engine("MPFR/COPYING.LESSER"), .engine("MPFR/COPYING")]),
        inOrcaSlicer("nanosvg", "NanoSVG", "Zlib", folder: "nanosvg", files: [.engine("source-notices/nanosvg.txt")]),
        // Its COPYING names the LGPL 2.1 without its text.
        LicenseEntry(id: "nlopt", name: "NLopt", version: "2.5.0",
                     license: "LGPL-2.1-or-later AND MIT AND BSD-3-Clause",
                     source: "https://github.com/stevengj/nlopt/tree/v2.5.0",
                     files: [.engine("NLopt/COPYING"), .engine("NLopt/COPYRIGHT"),
                             .engine("OCCT/LICENSE_LGPL_21.txt"), .package("nlopt-mersenne-twister.txt")]),
        LicenseEntry(id: "onetbb", name: "oneTBB", version: "2021.5.0", license: "Apache-2.0",
                     source: "https://github.com/oneapi-src/oneTBB/tree/v2021.5.0",
                     files: [.engine("TBB/LICENSE.txt"), .package("onetbb-header.txt")]),
        LicenseEntry(id: "assimp", name: "Open Asset Import Library (assimp)", version: "5.4.3",
                     license: "BSD-3-Clause", source: "https://github.com/assimp/assimp/tree/v5.4.3",
                     files: [.engine("Assimp/LICENSE"), .package("assimp-create-anim-mesh.txt")]),
        // Its UTF-8 converter is under Unicode, Inc.'s own terms: a LicenseRef, our name for the text
        // that occt-parts.txt has (h3ckman/OrcaCore#24).
        LicenseEntry(id: "occt", name: "Open CASCADE Technology", version: "8.0.1",
                     license: "LGPL-2.1-only WITH OCCT-exception-1.0 AND MIT AND LicenseRef-Unicode-converter",
                     source: "https://github.com/Open-Cascade-SAS/OCCT/tree/V8_0_1",
                     files: [.engine("OCCT/LICENSE_LGPL_21.txt"), .package("OCCT_LGPL_EXCEPTION.txt"),
                             .package("occt-parts.txt")]),
        LicenseEntry(id: "opencv", name: "OpenCV", version: "4.14.0", license: "Apache-2.0 AND BSD-3-Clause",
                     source: "https://github.com/opencv/opencv/tree/4.14.0",
                     files: [.engine("OpenCV/LICENSE"), .engine("OpenCV/COPYRIGHT"),
                             .engine("opencv4/SoftFloat-COPYING.txt"), .engine("opencv4/flatbuffers-LICENSE.txt")]),
        inAssimp("openddl-parser", "OpenDDL Parser", "assimp 5.4.3", "MIT", folder: "openddlparser",
                 files: [.package("openddl-parser.txt")]),
        LicenseEntry(id: "openexr", name: "OpenEXR", version: "2.5.5", license: "BSD-3-Clause",
                     source: "https://github.com/AcademySoftwareFoundation/openexr/tree/v2.5.5",
                     files: [.engine("OpenEXR/LICENSE.md")]),
        LicenseEntry(id: "openvdb", name: "OpenVDB", version: "a68fd58d0e2b85f01adeb8b13d7555183ab10aa5",
                     license: "MPL-2.0 AND BSD-3-Clause",
                     source: "https://github.com/tamasmeszaros/openvdb/tree/a68fd58d0e2b85f01adeb8b13d7555183ab10aa5",
                     files: [.engine("OpenVDB/LICENSE"), .package("openvdb-half.txt")]),
        inAssimp("poly2tri", "Poly2Tri", "assimp 5.4.3", "BSD-3-Clause", folder: "poly2tri",
                 files: [.package("poly2tri.txt")]),
        inOrcaSlicer("prio-queue", "prio_queue", "BSL-1.0", path: "src/libslic3r/MutablePriorityQueue.hpp",
                     files: [.package("prio-queue.txt"), .engine("Boost/LICENSE_1_0.txt")]),
        inAssimp("pstdint", "pstdint.h", "0.1.15.4", "BSD-3-Clause", path: "include/assimp/Compiler/pstdint.h",
                 files: [.package("pstdint.txt")]),
        inAssimp("pugixml", "pugixml", "1.13", "MIT", folder: "pugixml",
                 files: [.package("pugixml.txt")]),
        inOrcaSlicer("pybind11", "pybind11", "BSD-3-Clause", folder: "pybind11", files: [.engine("pybind11/LICENSE")]),
        LicenseEntry(id: "qhull", name: "Qhull", version: "8.0.2", license: "Qhull",
                     source: "https://github.com/qhull/qhull/tree/v8.0.2", files: [.engine("Qhull/COPYING.txt")]),
        inOrcaSlicer("qoi", "QOI", "MIT", folder: "qoi", files: [.engine("source-notices/qoi.txt")]),
        // Its license file also covers parts of its source tree that aren't here (bin/jsonchecker).
        inAssimp("rapidjson", "RapidJSON", "assimp 5.4.3", "MIT AND BSD-3-Clause", folder: "rapidjson",
                 files: [.package("rapidjson.txt")]),
        // Its file states no terms; the journal's archive has it under MIT.
        inOrcaSlicer("moller-ray-triangle", "Ray-triangle intersection by Tomas Möller", "MIT",
                     path: "src/libslic3r/AABBTreeIndirect.hpp", files: [.package("moller-ray-triangle.txt")]),
        inOrcaSlicer("rgb-hsv-conversion", "RGB and HSV conversion by Jan Winkler", "BSD-3-Clause",
                     path: "src/libslic3r/Color.cpp", files: [.package("rgb-hsv-conversion.txt")]),
        inOrcaSlicer("semver", "semver.c", "MIT", folder: "semver", files: [.engine("source-notices/semver.txt")]),
        inOrcaSlicer("shared-ptr", "shared_ptr", "MIT", path: "src/libslic3r/clonable_ptr.hpp",
                     files: [.package("shared-ptr.txt")]),
        inOrcaSlicer("shiny", "Shiny", "MIT", folder: "Shiny", files: [.engine("source-notices/Shiny.txt")]),
        inOrcaSlicer("smallvcm", "SmallVCM", "MIT", path: "src/libslic3r/GCode/SeamPlacer.cpp",
                     files: [.package("smallvcm.txt")]),
        inOrcaSlicer("stb-dxt", "stb_dxt", "BSD-2-Clause", folder: "stb_dxt", files: [.package("stb_dxt.txt")]),
        inAssimp("stb-image", "stb_image", "2.29", "MIT OR Unlicense", folder: "stb",
                 files: [.package("stb-image.txt")]),
        inOrcaSlicer("stb-truetype", "stb_truetype", "MIT OR Unlicense", path: "deps_src/imgui/imstb_truetype.h",
                     files: [.package("stb-truetype.txt")]),
        // Paul Hsieh offers it under his own derivative license or the LGPL 2.1; the LGPL is the one taken.
        inAssimp("superfasthash", "SuperFastHash", "assimp 5.4.3", "LGPL-2.1-only", path: "include/assimp/Hash.h",
                 files: [.package("superfasthash.txt"), .engine("OCCT/LICENSE_LGPL_21.txt")]),
        inAssimp("utf8cpp", "UTF8-CPP", "assimp 5.4.3", "BSL-1.0", folder: "utf8cpp",
                 files: [.package("utf8cpp.txt")]),
        inOrcaSlicer("visvalingam-simplify", "visvalingam_simplify", "BSD-2-Clause", path: "src/libslic3r/MultiPoint.cpp",
                     files: [.package("visvalingam-simplify.txt")]),
    ]
}

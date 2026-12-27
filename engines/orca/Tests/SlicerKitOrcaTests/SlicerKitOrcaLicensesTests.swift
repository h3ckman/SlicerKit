// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SlicerKitOrca
import Testing

/// The license notices an app shows, read from the built package: the engine framework's own
/// `Licenses/` folder and SlicerKitOrca's resources.
@Suite("SlicerKitOrca's license notices")
struct SlicerKitOrcaLicensesTests {
    #if os(iOS)
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The built framework's license files, by path under `Licenses/`.
    static func bundledTexts() throws -> [String: String] {
        let bundle = try #require(Bundle(identifier: "io.github.h3ckman.slicerkit.OrcaEngineCore"))
        let folder = try #require(bundle.url(forResource: "Licenses", withExtension: nil)).resolvingSymlinksInPath()
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
        var texts: [String: String] = [:]
        for case let file as URL in files where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            let path = file.resolvingSymlinksInPath().path.dropFirst(folder.path.count + 1)
            texts[String(path)] = try String(contentsOf: file, encoding: .utf8)
        }
        return texts
    }

    struct List: Decodable {
        struct Row: Decodable {
            let id, name, version, license, use: String
            let source: String?
            let `in`: [String]?
        }
        let components: [Row]
    }

    static func shippedRows() throws -> [List.Row] {
        let data = try Data(contentsOf: repository.appendingPathComponent("third-party.json"))
        return try JSONDecoder().decode(List.self, from: data).components
            .filter { $0.use == "shipped" && $0.in?.contains("SlicerKitOrca") == true }
    }

    /// Notices third-party.json has no row for: the kit can't name their licenses yet
    /// (h3ckman/forge#412), or the engine may not link them though their files ship.
    static let withoutRow = Set([
        "agg", "cgal", "eigen", "gmp", "imgui", "imguizmo", "libjpeg-turbo", "libnest2d", "libpng", "mdns", "mpfr",
        "occt", "pybind11", "qhull", "stb-dxt",
    ] + embedded.map(\.id))

    /// Code under another license inside OrcaSlicer's `src/libslic3r/` and assimp's `contrib/`: what
    /// the engine's libraries compile or include. No list of theirs names it, so this one does.
    struct Embedded: CustomTestStringConvertible {
        let id: String
        let license: String
        /// Where its files are, in the notice's `source`.
        let path: String
        let copyrights: [String]
        var testDescription: String { id }
    }

    static let embedded: [Embedded] = [
        // OrcaSlicer's
        Embedded(id: "boost-polygon", license: "BSL-1.0", path: "src/libslic3r/Geometry",
                 copyrights: ["Copyright Andrii Sydorchuk 2010-2012."]),
        Embedded(id: "clipper-int128", license: "BSL-1.0", path: "src/libslic3r/Int128.hpp",
                 copyrights: ["Copyright : Angus Johnson 2010-2015"]),
        Embedded(id: "fast-quadric-mesh-simplification", license: "MIT", path: "src/libslic3r/QuadricEdgeCollapse.cpp",
                 copyrights: ["(C) by Sven Forstmann in 2014"]),
        Embedded(id: "filament-mixer", license: "MIT", path: "src/libslic3r/FilamentMixerModel.hpp",
                 copyrights: ["Copyright (c) 2026 Justin Hayes"]),
        Embedded(id: "geometric-tools", license: "BSL-1.0", path: "src/libslic3r/MeasureUtils.hpp",
                 copyrights: ["David Eberly, Geometric Tools"]),
        Embedded(id: "gnuplot-colorbrewer", license: "Apache-2.0", path: "src/libslic3r/Slicing.cpp",
                 copyrights: ["Copyright 2013 Anna Schneider", "Cynthia Brewer, Mark Harrower"]),
        Embedded(id: "llvm", license: "Apache-2.0 WITH LLVM-exception AND NCSA", path: "src/libslic3r/utils.cpp",
                 copyrights: ["Copyright (c) 2003-2019 University of Illinois at Urbana-Champaign."]),
        Embedded(id: "mathgeolib", license: "Apache-2.0", path: "src/libslic3r/Fill/FillAdaptive.cpp",
                 copyrights: ["Copyright Jukka Jylänki"]),
        Embedded(id: "moller-ray-triangle", license: "MIT", path: "src/libslic3r/AABBTreeIndirect.hpp",
                 copyrights: ["by Tomas Moller, May 2000", "Copyright (c) 2015 Eric Haines"]),
        Embedded(id: "prio-queue", license: "BSL-1.0", path: "src/libslic3r/MutablePriorityQueue.hpp",
                 copyrights: ["Copyright Björn Fahller 2015"]),
        Embedded(id: "rgb-hsv-conversion", license: "BSD-3-Clause", path: "src/libslic3r/Color.cpp",
                 copyrights: ["Copyright (c) 2014, Jan Winkler", "Universität Bremen"]),
        Embedded(id: "shared-ptr", license: "MIT", path: "src/libslic3r/clonable_ptr.hpp",
                 copyrights: ["Copyright (c) 2014-2019 Sebastien Rombauts"]),
        Embedded(id: "smallvcm", license: "MIT", path: "src/libslic3r/GCode/SeamPlacer.cpp",
                 copyrights: ["Copyright (C) 2012, Tomas Davidovic (http://www.davidovic.cz)"]),
        Embedded(id: "stb-truetype", license: "MIT OR Unlicense", path: "deps_src/imgui/imstb_truetype.h",
                 copyrights: ["Copyright (c) 2017 Sean Barrett"]),
        Embedded(id: "visvalingam-simplify", license: "BSD-2-Clause", path: "src/libslic3r/MultiPoint.cpp",
                 copyrights: ["Copyright (c) 2013, Mathieu Courtemanche"]),
        // assimp's
        Embedded(id: "clipper", license: "BSL-1.0", path: "contrib/clipper",
                 copyrights: ["Copyright : Angus Johnson 2010-2017"]),
        Embedded(id: "irrxml", license: "Zlib", path: "include/assimp/fast_atof.h",
                 copyrights: ["Copyright (C) 2002-2007 Nikolaus Gebhardt", "Copyright (C) 2002-2005 Nikolaus Gebhardt"]),
        Embedded(id: "minizip", license: "Zlib AND Info-ZIP", path: "contrib/unzip",
                 copyrights: ["Copyright (C) 1998-2010 Gilles Vollant", "Copyright (C) 2007-2008 Even Rouault",
                              "Copyright (C) 2009-2010 Mathias Svensson", "Copyright (c) 1990-2000 Info-ZIP."]),
        Embedded(id: "openddl-parser", license: "MIT", path: "contrib/openddlparser",
                 copyrights: ["Copyright (c) 2014-2020 Kim Kulling"]),
        Embedded(id: "poly2tri", license: "BSD-3-Clause", path: "contrib/poly2tri",
                 copyrights: ["Copyright (c) 2009-2022, Poly2Tri Contributors"]),
        Embedded(id: "pstdint", license: "BSD-3-Clause", path: "include/assimp/Compiler/pstdint.h",
                 copyrights: ["Copyright (c) 2005-2016 Paul Hsieh"]),
        Embedded(id: "pugixml", license: "MIT", path: "contrib/pugixml",
                 copyrights: ["Copyright (c) 2006-2024 Arseny Kapoulkine", "Copyright (C) 2003, by Kristen Wegner"]),
        Embedded(id: "rapidjson", license: "MIT AND BSD-3-Clause", path: "contrib/rapidjson",
                 copyrights: ["THL A29 Limited, a Tencent company, and Milo Yip", "Alexander Chemeris",
                              "Copyright IBM Corporation 2021"]),
        Embedded(id: "stb-image", license: "MIT OR Unlicense", path: "contrib/stb",
                 copyrights: ["Copyright (c) 2017 Sean Barrett"]),
        Embedded(id: "superfasthash", license: "LGPL-2.1-only", path: "include/assimp/Hash.h",
                 copyrights: ["This code is Copyright 2004-2008 by Paul Hsieh."]),
        Embedded(id: "utf8cpp", license: "BSL-1.0", path: "contrib/utf8cpp",
                 copyrights: ["Copyright 2006 Nemanja Trifunovic", "Copyright 2018 Nemanja Trifunovic"]),
    ]

    /// A library whose own license files leave out copyright holders that its source files name.
    struct Borrowed: CustomTestStringConvertible {
        let id: String
        let license: String
        /// The copyright lines of those files, and words from the terms no other text of the notice has.
        let lines: [String]
        var testDescription: String { id }
    }

    static let borrowed: [Borrowed] = [
        Borrowed(id: "assimp", license: "BSD-3-Clause", lines: ["Copyright (C) 2016 The Qt Company Ltd."]),
        // The terms of Silicon Graphics, Hewlett-Packard, Alexandre Courpron and Paul Moore have no
        // id in the kit's table (h3ckman/forge#412), so the expression can't name them.
        Borrowed(id: "boost", license: "BSL-1.0 AND MIT AND Zlib", lines: [
            "Copyright (c) 1996,1997 Silicon Graphics Computer Systems, Inc.",
            "Copyright (c) 1996-1998 Silicon Graphics Computer Systems, Inc.",
            "Silicon Graphics makes no representations about the suitability of this software",
            "Copyright (c) 1994 Hewlett-Packard Company",
            "Hewlett-Packard Company makes no representations about the suitability of this software",
            "Copyright 2007 Alexandre Courpron Permission to use, copy, modify, redistribute and sell this software",
            "Copyright (c) 2015 Orson Peters",
            "Copyright (C) 2004-2008 Rene Nyffenegger",
            "must not be misrepresented as being the original source code",
            "(C) Copyright Paul Moore 1999. Permission to copy, use, modify, sell and distribute this software",
            "Copyright (c) 2009-2014 by the contributors listed in CREDITS.TXT",
            "Copyright (c) Charles Karney (2008-2017)", "Copyright (c) 2008-2017, Charles Karney",
        ]),
        Borrowed(id: "cereal", license: "BSD-3-Clause", lines: ["Copyright (c) 2017, Juan Pedro Bolivar Puente"]),
        Borrowed(id: "cgal",
                 license: "GPL-3.0-or-later AND GPL-3.0-only AND GPL-2.0-or-later AND LGPL-3.0-or-later"
                     + " AND BSL-1.0 AND MIT AND CC0-1.0 AND LicenseRef-RFL",
                 lines: ["Copyright (c) 2019 Bolun Wang, Teseo Schneider, Yixin Hu, Marco Attene, and Daniele Panozzo",
                         "Copyright (c) 2001 Yuri Boykov", "Vladimir Kolmogorov (v.kolmogorov@cs.ucl.ac.uk)",
                         "Copyright UCL Business PLC"]),
        Borrowed(id: "draco", license: "Apache-2.0", lines: ["Copyright 2016 The Draco Authors."]),
        Borrowed(id: "eigen", license: "MPL-2.0 AND Apache-2.0 AND BSD-3-Clause AND Minpack", lines: [
            "Copyright (C) 2006-2011 Benoit Jacob", "Copyright (C) 2008-2019 Gael Guennebaud",
            "Copyright (C) 2010-2013 Jitse Niesen", "Copyright (C) 2020 Arm Limited and Contributors",
            "Copyright (C) 2005, the Regents of the University of Minnesota",
            "Copyright (c) 2011-2014, Willow Garage, Inc.",
            "Copyright (c) 2014-2015, Open Source Robotics Foundation",
            "Neither the name of Open Source Robotics Foundation nor the names of its contributors",
            "Copyright (c) Fabian Giesen, 2016",
            "Copyright (c) 1994 by Xerox Corporation. All rights reserved.",
            "a notice that the code was modified is included with the above copyright notice",
            "Copyright (c) 1998-2003 by the University of Florida.",
            "accessible to the end-user of any code or package that includes COLAMD",
            "Copyright 2017 The TensorFlow Authors. All Rights Reserved.",
            "Copyright (c) 2001 Intel Corporation.",
            "Intel makes no representations about the suitability of this software",
        ]),
        Borrowed(id: "expat", license: "MIT AND CC0-1.0", lines: [
            "Derived by William Ahern from the reference implementation",
            "Copyright (c) 2000-2006 Fred L. Drake, Jr.", "Copyright (c) 2002-2016 Karl Waclawek",
            "Copyright (c) 2016-2026 Sebastian Pipping", "Copyright (c) 2017-2022 Rhodri James",
            "Copyright (c) 2023-2024 Sony Corporation / Snild Dolkow", "Copyright (c) 2024-2025 Berkay Eren Ürün",
        ]),
        Borrowed(id: "libjpeg-turbo", license: "IJG AND BSD-3-Clause AND Zlib", lines: [
            "Copyright 2009 Pierre Ossman <ossman@cendio.se> for Cendio AB", "Copyright (C) 1999-2006, MIYASAKA Masaru.",
            "Copyright (C) 1999, Ken Murchison.", "Copyright (C) 2015, Matthieu Darbois.",
            "Copyright (C) 2018, Matthias Räncker.", "Copyright (C) 2022, Felix Hanau.",
            "Copyright (C) 2021, Alex Richardson.", "Copyright (C) 2014, Olle Liljenzin.",
            "Copyright (C) 2015, Google, Inc.", "Copyright (C) 2019, Google LLC.",
            "Copyright (C) 2011, Nokia Corporation and/or its subsidiary(-ies).",
            "Copyright (C) 2016-2018, Loongson Technology Corporation Limited, BeiJing.",
            "Copyright (C) 2025, Samsung Electronics Co., Ltd.", "Copyright (C) 2014, Linaro Limited.",
            "Copyright (C) 2022, Institute of Software, Chinese Academy of Sciences.",
        ]),
        Borrowed(id: "miniz", license: "MIT", lines: ["Copyright 2016 Martin Raiber"]),
        Borrowed(id: "nlohmann-json", license: "MIT AND Apache-2.0 AND CC0-1.0", lines: [
            "Copyright (c) 2009 Florian Loitsch.", "Copyright (c) 2008-2009 Bjoern Hoehrmann",
            "Created by Evan Nemerson", "Copyright 2017 The Abseil Authors.",
        ]),
        Borrowed(id: "nlopt", license: "LGPL-2.1-or-later AND MIT AND BSD-3-Clause",
                 lines: ["Copyright (C) 1997 - 2002, Makoto Matsumoto and Takuji Nishimura,"]),
        Borrowed(id: "occt", license: "LGPL-2.1-only WITH OCCT-exception-1.0 AND MIT AND LicenseRef-Unicode-converter",
                 lines: ["Copyright (c) 1990-1999 Matra Datavision", "Copyright (c) 1999-2026 OPEN CASCADE SAS",
                         "Original implementation copyright (c) RINA S.p.A.",
                         "Copyright (C) 2018 GUMIX - Marcin Sokalski", "Copyright (c) 2001-2004 Unicode, Inc."]),
        Borrowed(id: "onetbb", license: "Apache-2.0", lines: ["Copyright (c) 2005-2021 Intel Corporation"]),
        Borrowed(id: "openvdb", license: "MPL-2.0 AND BSD-3-Clause",
                 lines: ["Copyright (c) 2002, Industrial Light & Magic, a division of Lucas Digital Ltd. LLC"]),
    ]

    /// A package file with the notices of single files, and the line it ends with. The library's own
    /// text can have the same terms, so only its end shows that nothing is cut off.
    struct PartsFile: CustomTestStringConvertible {
        let id: String
        let file: String
        let lastLine: String
        var testDescription: String { file }
    }

    static let partsFiles: [PartsFile] = [
        PartsFile(id: "assimp", file: "assimp-create-anim-mesh.txt", lastLine: "Copyright (c) 2006-2024, assimp team"),
        PartsFile(id: "boost", file: "boost-parts.txt", lastLine: "DEALINGS IN THE SOFTWARE."),
        PartsFile(id: "cereal", file: "cereal-optional.txt",
                  lastLine: "SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE."),
        PartsFile(id: "cgal", file: "cgal-parts.txt", lastLine: "SOFTWARE."),
        PartsFile(id: "draco", file: "draco-authors.txt", lastLine: "limitations under the License."),
        PartsFile(id: "eigen", file: "eigen-parts.txt", lastLine: "See LEGAL.TXT for all the legal information."),
        PartsFile(id: "expat", file: "expat-authors.txt", lastLine: "USE OR OTHER DEALINGS IN THE SOFTWARE."),
        PartsFile(id: "irrxml", file: "irrxml.txt",
                  lastLine: "3. This notice may not be removed or altered from any source distribution."),
        PartsFile(id: "libjpeg-turbo", file: "libjpeg-turbo-parts.txt",
                  lastLine: "Copyright (C) 2022, Institute of Software, Chinese Academy of Sciences."),
        PartsFile(id: "miniz", file: "miniz-zip.txt", lastLine: "THE SOFTWARE."),
        PartsFile(id: "nlohmann-json", file: "nlohmann-json-parts.txt", lastLine: "limitations under the License."),
        PartsFile(id: "nlopt", file: "nlopt-mersenne-twister.txt", lastLine: "OF THE POSSIBILITY OF SUCH DAMAGE."),
        PartsFile(id: "occt", file: "occt-parts.txt", lastLine: "remains attached."),
        PartsFile(id: "onetbb", file: "onetbb-header.txt", lastLine: "limitations under the License."),
        PartsFile(id: "openvdb", file: "openvdb-half.txt",
                  lastLine: "OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE."),
        PartsFile(id: "pstdint", file: "pstdint.txt",
                  lastLine: "THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE."),
        PartsFile(id: "superfasthash", file: "superfasthash.txt",
                  lastLine: "That page also gives the code \"under the LGPL 2.1 license\" (read on 2026-12-27)."
                      + " That is the license SlicerKit takes, and its text follows."),
    ]

    /// Words only the full text of each license has, not a header that points to it.
    static let fullText: [String: String] = [
        "AGPL-3.0-only": "13. Remote Network Interaction; Use with the GNU General Public License.",
        "Apache-2.0": "8. Limitation of Liability.",
        "BSD-2-Clause": "Redistributions in binary form must reproduce the above",
        "BSD-3-Clause": "endorse or promote",
        "BSL-1.0": "must be included in all copies of the Software, in whole or in part",
        "CC0-1.0": "Affirmer",
        "GPL-2.0-or-later": "GNU GENERAL PUBLIC LICENSE Version 2, June 1991",
        "GPL-3.0-only": "15. Disclaimer of Warranty.",
        "GPL-3.0-or-later": "15. Disclaimer of Warranty.",
        "IJG": "the Independent JPEG Group\".",
        "Info-ZIP": "For the purposes of this copyright and license, \"Info-ZIP\" is defined as",
        "ISC": "Permission to use, copy, modify, and/or distribute this software for any purpose",
        "LGPL-2.1-only": "GNU LESSER GENERAL PUBLIC LICENSE Version 2.1, February 1999",
        "LGPL-2.1-or-later": "GNU LESSER GENERAL PUBLIC LICENSE Version 2.1, February 1999",
        "LGPL-3.0-only": "4. Combined Works.",
        "LGPL-3.0-or-later": "4. Combined Works.",
        "libpng-2.0": "PNG Reference Library License version 2",
        "LLVM-exception": "---- LLVM Exceptions to the Apache 2.0 License ----",
        "LicenseRef-RFL": "Copyright (c) 2014 Stefan Walk",
        "LicenseRef-Unicode-converter": "in the creation of products supporting the Unicode Standard",
        "LicenseRef-mdns-public-domain": "License: Public domain (no restrictions on use)",
        "Minpack": "Minpack Copyright Notice (1999) University of Chicago",
        "MIT": "to deal in the Software without restriction",
        "MPL-2.0": "3.3. Distribution of a Larger Work",
        "NCSA": "to deal with the Software without restriction",
        "OCCT-exception-1.0": "Open CASCADE exception (version 1.0) to GNU LGPL version 2.1.",
        "Qhull": "Qhull, Copyright (c) 1993-2015",
        "SGI-B-2.0": "SILICON GRAPHICS, INC. BE LIABLE",
        "Unlicense": "This is free and unencumbered software released into the public domain.",
        "Zlib": "must not be misrepresented as being the original software",
    ]

    /// Text without its line breaks, indentation and comment marks.
    static func words(_ text: String) -> String {
        text.split { $0.isWhitespace || $0 == "*" || $0 == "/" }.joined(separator: " ")
    }

    static func notice(_ id: String) throws -> SlicerKitOrcaLicenses.Notice {
        try #require(try SlicerKitOrcaLicenses.notices().first { $0.id == id }, "no notice for \(id)")
    }

    @Test("Every shipped row has a notice that says what the row says, and only the known ones have no row")
    func rows() throws {
        let notices = try SlicerKitOrcaLicenses.notices()
        let ids = notices.map(\.id)
        #expect(Set(ids).count == ids.count, "an id appears twice")
        let rows = try Self.shippedRows()
        #expect(!rows.isEmpty)
        for row in rows {
            let notice = try #require(notices.first { $0.id == row.id }, "no notice for the row \(row.id)")
            #expect(notice.name == row.name)
            #expect(notice.version == row.version)
            #expect(notice.license == row.license)
            #expect(notice.source.absoluteString == row.source)
        }
        #expect(Set(ids).subtracting(rows.map(\.id)) == Self.withoutRow)
    }

    @Test("OrcaSlicer's notice comes first")
    func orcaFirst() throws {
        #expect(try SlicerKitOrcaLicenses.notices().first?.id == "orcacore")
    }

    @Test("OrcaSlicer's notice credits what it's built on, then gives its license")
    func orcaCredit() throws {
        let text = Self.words(try Self.notice("orcacore").text)
        let license = try #require(text.range(of: "GNU AFFERO GENERAL PUBLIC LICENSE Version 3, 19 November 2007"))
        let credit = text[..<license.lowerBound]
        for name in [
            "Slic3r", "Alessandro Ranellucci", "RepRap", "PrusaSlicer", "Prusa Research", "Bambu Studio", "SuperSlicer",
            "Andrew Ellis", "Sineos",
            // Copyleft code from elsewhere, by the lines its files or their sources carry.
            "Ultimaker B.V.", "Copyright (c) 2016 Scott Lenser", "Thomas Rahm", "Copyright(C) 2021 - Brad Hochgesang",
            "Copyright 2010, 2011, 2012, 2013, 2014, 2015 Kevin Ryde", "Alexander Þór", "Karl J. Obermeyer",
            "Marlin", "Copyright (c) 2020 MarlinFirmware", "Copyright (c) 2011 Camiel Gubbels / Erik van der Zalm",
            "Grbl", "Copyright (c) 2009-2011 Simen Svale Skogsrud", "Copyright (c) 2011 Sungeun K. Jeon",
            "Copyright (c) 2020 Brad Hochgesang", "Klipper", "Copyright (C) 2016-2025 Kevin O'Connor",
            "QIDI", "https://github.com/QIDITECH/QIDIStudio", "https://github.com/QIDITECH/QIDISlicer",
            // Code under MIT and BSD, whose texts are notices of their own.
            "Fast-Quadric-Mesh-Simplification", "Sven Forstmann", "SmallVCM", "Tomas Davidovic", "Jan Winkler",
            "Tomas Möller",
            // Code from a page that states no license.
            "https://gpfault.net/posts/typesafe-bitmasks.txt.html",
        ] {
            #expect(credit.contains(Self.words(name)), "the credit doesn't name \(name)")
        }
    }

    @Test("Code embedded in OrcaSlicer's and assimp's sources has a notice of its own", arguments: embedded)
    func embeddedCode(_ piece: Embedded) throws {
        let notice = try Self.notice(piece.id)
        #expect(notice.license == piece.license)
        #expect(notice.source.absoluteString.contains(piece.path))
        for line in piece.copyrights {
            #expect(Self.words(notice.text).contains(Self.words(line)), "\(piece.id) lacks \(line)")
        }
    }

    @Test("A library's notice names the copyright holders its own license files leave out", arguments: borrowed)
    func borrowedFiles(_ library: Borrowed) throws {
        let notice = try Self.notice(library.id)
        #expect(notice.license == library.license)
        for line in library.lines {
            #expect(Self.words(notice.text).contains(Self.words(line)), "\(library.id) lacks \(line)")
        }
    }

    @Test("The notices of single files are whole, to their last line", arguments: partsFiles)
    func wholePartsFiles(_ parts: PartsFile) throws {
        let folder = Self.repository.appendingPathComponent("engines/orca/Sources/SlicerKitOrca/Licenses")
        let text = try String(contentsOf: folder.appendingPathComponent(parts.file), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(text.components(separatedBy: .newlines).last == parts.lastLine)
        #expect(try Self.notice(parts.id).text.contains(text))
    }

    @Test("Each text holds the full text of every license its notice names")
    func fullTexts() throws {
        for notice in try SlicerKitOrcaLicenses.notices() {
            let text = Self.words(notice.text)
            let licenses = notice.license.components(separatedBy: CharacterSet(charactersIn: " ()"))
                .filter { !["", "AND", "OR", "WITH"].contains($0) }
            #expect(!licenses.isEmpty)
            for license in licenses {
                let words = try #require(Self.fullText[license], "\(notice.id): no words to check \(license) by")
                #expect(text.contains(Self.words(words)), "\(notice.id) lacks the full text of \(license)")
            }
        }
    }

    @Test("A notice covers every file in the framework's Licenses folder")
    func everyBundledFile() throws {
        // What no notice repeats, and why.
        let left: Set<String> = [
            // CGAL's offers of a commercial license, which SlicerKit doesn't take.
            "CGAL/LICENSE.COMMERCIAL", "CGAL/LICENSES/LicenseRef-Commercial.txt",
            // Second copies of texts CGAL's notice has.
            "CGAL/LICENSES/BSL-1.0.txt", "CGAL/LICENSES/GPL-3.0-only.txt", "CGAL/LICENSES/GPL-3.0-or-later.txt",
            "CGAL/LICENSES/LGPL-3.0-or-later.txt", "CGAL/LICENSES/LicenseRef-RFL.txt",
            // For CGAL's files outside the headers the engine is built from.
            "CGAL/LICENSES/LGPL-2.1-only.txt",
            // Second copies of the MPL and the GPL.
            "Eigen/LICENSE", "GMP/COPYING",
            // For libpng's build scripts, which no binary holds.
            "PNG/LICENSES/MIT.txt", "PNG/LICENSES/MIT-0.txt",
        ]
        let texts = try SlicerKitOrcaLicenses.notices().map(\.text)
        let bundled = try Self.bundledTexts()
        #expect(left.isSubset(of: bundled.keys))
        for (path, text) in bundled where !left.contains(path) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(!trimmed.isEmpty, "\(path) is empty")
            #expect(texts.contains { $0.contains(trimmed) }, "no notice has \(path)")
        }
        #expect(try Self.notice("opencv").text.contains(#require(bundled["opencv4/SoftFloat-COPYING.txt"])
            .trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    @Test("A library that ships only a header has its header and the full license",
          arguments: ["admesh": "admesh", "clipper2": "Clipper2", "libigl": "libigl", "libnoise": "libnoise"])
    func headerOnly(id: String, file: String) throws {
        let header = try #require(try Self.bundledTexts()["source-notices/\(file).txt"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let notice = try Self.notice(id)
        #expect(notice.text.contains(header))
        let words = try #require(Self.fullText[notice.license])
        #expect(!Self.words(header).contains(Self.words(words)))
        #expect(Self.words(notice.text).contains(Self.words(words)))
    }

    @Test("What the framework lacks is there: agg, stb_dxt, Open CASCADE's exception, libjpeg-turbo's IJG and zlib licenses")
    func textsTheFrameworkLacks() throws {
        #expect(try Self.notice("agg").text.contains("Copyright (C) 2002-2005 Maxim Shemanarev (McSeem)"))
        #expect(try Self.notice("stb-dxt").text.contains("modified by Yann Collet"))
        #expect(try Self.notice("occt").text.contains("Open CASCADE exception (version 1.0) to GNU LGPL version 2.1."))
        #expect(try Self.notice("libjpeg-turbo").text.contains("This software is copyright (C) 1991-2020, Thomas G. Lane, Guido Vollbeding."))
        #expect(try Self.notice("libjpeg-turbo").text.contains("Copyright (C) 2020, Arm Limited."))
    }
    #else
    @Test("Where there's no engine binary, asking for its notices fails and says so")
    func noEngine() {
        #expect(throws: SlicerKitOrcaLicenses.Error.engineUnavailable) { try SlicerKitOrcaLicenses.notices() }
    }
    #endif

    @Test("The errors' texts are in SlicerKitOrca's String Catalog",
          arguments: [SlicerKitOrcaLicenses.Error.engineUnavailable, .missingText("%@")])
    func localizedErrors(error: SlicerKitOrcaLicenses.Error) throws {
        struct Catalog: Decodable {
            struct Entry: Decodable {}
            let sourceLanguage: String
            let strings: [String: Entry]
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SlicerKitOrca/Resources/Localizable.xcstrings")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        #expect(catalog.sourceLanguage == "en")
        for text in [error.errorDescription, error.recoverySuggestion] {
            #expect(catalog.strings[try #require(text)] != nil, "the catalog lacks \(text ?? "")")
        }
    }
}

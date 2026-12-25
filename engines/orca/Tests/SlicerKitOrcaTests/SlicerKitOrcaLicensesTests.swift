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
    static let withoutRow: Set<String> = [
        "agg", "cgal", "eigen", "gmp", "imgui", "imguizmo", "libjpeg-turbo", "libnest2d", "libpng", "mdns", "mpfr",
        "occt", "pybind11", "qhull", "stb-dxt",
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
        "ISC": "Permission to use, copy, modify, and/or distribute this software for any purpose",
        "LGPL-2.1-only": "GNU LESSER GENERAL PUBLIC LICENSE Version 2.1, February 1999",
        "LGPL-2.1-or-later": "GNU LESSER GENERAL PUBLIC LICENSE Version 2.1, February 1999",
        "LGPL-3.0-only": "4. Combined Works.",
        "LGPL-3.0-or-later": "4. Combined Works.",
        "libpng-2.0": "PNG Reference Library License version 2",
        "LicenseRef-RFL": "Copyright (c) 2014 Stefan Walk",
        "LicenseRef-mdns-public-domain": "License: Public domain (no restrictions on use)",
        "Minpack": "Minpack Copyright Notice (1999) University of Chicago",
        "MIT": "to deal in the Software without restriction",
        "MPL-2.0": "3.3. Distribution of a Larger Work",
        "OCCT-exception-1.0": "Open CASCADE exception (version 1.0) to GNU LGPL version 2.1.",
        "Qhull": "Qhull, Copyright (c) 1993-2015",
        "SGI-B-2.0": "SILICON GRAPHICS, INC. BE LIABLE",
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
}

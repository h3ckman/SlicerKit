// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
@testable import SlicerKitPrusa
import Testing

/// The license notices an app shows, read from the built engine's own `Licenses/` folder.
@Suite("SlicerKitPrusa's license notices")
struct SlicerKitPrusaLicensesTests {
    /// Every text in a folder, by path. TBB's isn't UTF-8, for one letter in a name.
    static func texts(in folder: URL) throws -> [String: String] {
        let folder = folder.resolvingSymlinksInPath()
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
        var texts: [String: String] = [:]
        for case let file as URL in files where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            let text = try (try? String(contentsOf: file, encoding: .utf8)) ?? String(contentsOf: file, encoding: .windowsCP1252)
            texts[String(file.resolvingSymlinksInPath().path.dropFirst(folder.path.count + 1))] = text
        }
        return texts
    }

    static func bundledTexts() throws -> [String: String] {
        let bundle = try #require(Bundle(identifier: "io.github.h3ckman.slicerkit.PrusaEngineCore"))
        return try texts(in: try #require(bundle.url(forResource: "Licenses", withExtension: nil)))
    }

    @Test("The index names every license text in the engine, and no other")
    func nothingMissing() throws {
        let bundled = try Self.bundledTexts()
        #expect(bundled.count > 50)
        #expect(Set(LicenseEntry.all.flatMap(\.files)) == Set(bundled.keys))
        #expect(bundled.filter { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.isEmpty)
    }

    @Test("Each notice has the texts of its own files, in order, and nothing else")
    func ownTexts() throws {
        let bundled = try Self.bundledTexts()
        let notices = try SlicerKitPrusaLicenses.notices()
        #expect(notices.map(\.id) == LicenseEntry.all.map(\.id))
        for (notice, entry) in zip(notices, LicenseEntry.all) {
            var rest = Substring(notice.text)
            for path in entry.files {
                let text = try #require(bundled[path], "\(path)").trimmingCharacters(in: .whitespacesAndNewlines)
                let found = try #require(rest.range(of: text), "\(notice.id) hasn't \(path) in its place")
                #expect(!rest[..<found.lowerBound].contains { $0.isLetter }, "\(notice.id) has something else before \(path)")
                rest = rest[found.upperBound...]
            }
            #expect(!rest.contains { $0.isLetter }, "\(notice.id) has something else at its end")
        }
    }

    #if os(macOS)
    @Test("NOTICE.md lists what the index has: names, versions, licenses, files and sources")
    func noticeFile() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("NOTICE.md")
        let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .drop { !$0.hasPrefix("| Name |") }.dropFirst(2).prefix { $0.hasPrefix("|") }
        #expect(rows.map(String.init) == LicenseEntry.all.map { entry in
            "| \(entry.name) | \(entry.version) | \(entry.license) | \(entry.files.map { "`\($0)`" }.joined(separator: ", ")) | \(entry.source) |"
        })
    }

    /// The repository's list of what it ships, as far as this test reads it.
    struct ShippedList: Decodable {
        struct Row: Decodable {
            let id, version, license, use: String
            let `in`: [String]?
            let source: String
            let notes: String?
        }
        let components: [Row]

        /// The rows of this engine.
        static func engine() throws -> [Row] {
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("third-party.json")
            return try JSONDecoder().decode(ShippedList.self, from: Data(contentsOf: file)).components
                .filter { $0.use == "shipped" && $0.in?.contains("SlicerKitPrusa") == true }
        }
    }

    /// What the engine is built from, as far as this test reads the lock file.
    struct Lock: Decodable {
        struct Fork: Decodable {
            struct Core: Decodable { let release: String }
            let repo, commit: String
            let core: Core
        }
        let fork: Fork
    }

    /// Notices that `third-party.json` has no row for. The kit can't name the licenses of seven libraries yet
    /// (https://github.com/h3ckman/forge/issues/412), and the code from web pages isn't under one license: PrusaCore's
    /// row names those. cppreference.com's code is in PrusaSlicer's sources and not in the engine.
    static let withoutRow: Set = [
        "cgal", "cppreference", "eigen", "gmp", "libjpeg-turbo", "libpng", "mpfr", "qhull", "web-pages",
    ]
    /// The part of a license that the kit can name, where a notice has more. The row's notes name the rest.
    static let named = [
        "agg": "BSD-3-Clause", "boost": "BSL-1.0 AND MIT AND Zlib", "nanosvg": "Zlib AND MIT",
        "onetbb": "Apache-2.0 AND BSD-3-Clause AND MIT",
    ]

    @Test("third-party.json has a row for each notice, or this test says why not")
    func shippedList() throws {
        let rows = try ShippedList.engine()
        let core = try #require(rows.first)
        #expect(core.id == "prusacore" && core.license == "AGPL-3.0-only")
        // OrcaSlicer's engine has rows for some of the same libraries, at other versions.
        let entries = LicenseEntry.all.dropFirst().filter { !Self.withoutRow.contains($0.id) }
        #expect(rows.dropFirst().map(\.id) == entries.map { "prusa-\($0.id)" })
        for (row, entry) in zip(rows.dropFirst(), entries) {
            #expect(row.version == entry.version && row.source == entry.source, "\(row.id)")
            #expect(row.license == Self.named[entry.id] ?? entry.license, "\(row.id)")
        }
    }

    @Test("The notices and third-party.json name the core that the lock file builds from, and no other")
    func shippedCore() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("engine.lock.json")
        let fork = try JSONDecoder().decode(Lock.self, from: Data(contentsOf: file)).fork
        let notice = try #require(LicenseEntry.all.first)
        #expect(notice.version.hasSuffix(" (PrusaCore \(fork.core.release))"))
        #expect(notice.source == "https://github.com/\(fork.repo)/tree/\(fork.commit)")
        let rows = try ShippedList.engine()
        let core = try #require(rows.first)
        #expect(core.version == fork.core.release)
        #expect(core.source == "https://github.com/\(fork.repo)/releases/tag/\(fork.core.release)")
        let notes = rows.compactMap(\.notes).joined(separator: "\n")
        #expect(Set(notes.matches(of: /core-v[0-9a-z.-]+-r[0-9]+/).map { String($0.output) }) == [fork.core.release])
        let commits = notes.matches(of: /PrusaCore(?:'s deps\/ builds at)? ([0-9a-f]{8})\b/).map { String($0.output.1) }
        #expect(Set(commits) == [String(fork.commit.prefix(8))])
    }

    @Test("The engine carries every license of the core it's built on",
          .enabled(if: FileManager.default.fileExists(atPath: coreLicenses.path)))
    func everyLicenseOfTheCore() throws {
        let core = try Self.texts(in: Self.coreLicenses)
        #expect(core.count > 50)
        #expect(try Self.bundledTexts() == core)
    }

    /// In the core's package, where the engine was built on this Mac.
    static let coreLicenses = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("build/prusa-core/macos/share/licenses")
    #endif

    @Test("PrusaSlicer comes first, and each notice says what, which version, which license, and where from")
    func complete() throws {
        let notices = try SlicerKitPrusaLicenses.notices()
        #expect(notices.first?.id == "prusaslicer")
        #expect(notices.first?.license == "AGPL-3.0-only")
        #expect(notices.first?.text.contains("GNU AFFERO GENERAL PUBLIC LICENSE") == true)
        #expect(Set(notices.map(\.id)).count == notices.count)
        #expect(notices.dropFirst().map { $0.name.lowercased() } == notices.dropFirst().map { $0.name.lowercased() }.sorted())
        for notice in notices {
            #expect(!notice.name.isEmpty && !notice.version.isEmpty && !notice.license.isEmpty, "\(notice.id)")
            #expect(notice.source.scheme == "https", "\(notice.id)")
        }
    }

    @Test("A notice has the version and the source that PrusaCore's own files state", arguments: [
        // bundled_deps/fast_float/README.md, bundled_deps/qoi/README.md and tools/creality/convert.py
        ("fast-float", "2.0.0", "bundled_deps/fast_float"),
        ("qoi", "phoboslab/qoi@6c0831f91ffde5dfe2ceef32cbaff91d62b0e0ee", "bundled_deps/qoi"),
        ("creality-profiles", "prusa3d/PrusaSlicer-settings@fbd674184d8569ccbdaf3a05d836223909a1b9b8",
         "fbd674184d8569ccbdaf3a05d836223909a1b9b8/live/Creality/0.3.0.ini"),
    ])
    func statedVersions(id: String, version: String, source: String) throws {
        let notice = try #require(try SlicerKitPrusaLicenses.notices().first { $0.id == id })
        #expect(notice.version == version)
        #expect(notice.source.absoluteString.hasSuffix(source))
    }

    /// Words that only the license's own text has.
    static let words = [
        "AGPL-3.0-only": "GNU AFFERO GENERAL PUBLIC LICENSE", "Apache-2.0": "Apache License", "BSL-1.0": "Boost Software License",
        "GPL-3.0-or-later": "GNU GENERAL PUBLIC LICENSE", "LGPL-3.0-or-later": "GNU LESSER GENERAL PUBLIC LICENSE",
        "LGPL-2.1-or-later": "GNU LESSER GENERAL PUBLIC LICENSE", "MPL-2.0": "Mozilla Public License",
        "MIT": "Permission is hereby granted, free of charge", "BSD-3-Clause": "Redistribution and use in source and binary forms",
        "BSD-2-Clause": "Redistribution and use in source and binary forms", "Zlib": "freely, subject to the following restrictions",
    ]

    @Test("A notice has the terms of every license it names")
    func terms() throws {
        let notices = try SlicerKitPrusaLicenses.notices()
        #expect(notices.count > 30)
        for notice in notices {
            let text = notice.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            let ids = notice.license.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
                .replacingOccurrences(of: " OR ", with: " AND ").components(separatedBy: " AND ")
            for id in ids {
                guard let words = Self.words[id] else { continue }
                #expect(text.contains(words.lowercased()), "\(notice.id) names \(id)")
            }
        }
    }
}

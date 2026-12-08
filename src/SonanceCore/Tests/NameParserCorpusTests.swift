import Foundation
import SonanceCore
import XCTest

/// Parser accuracy on the synthetic corpus `tests/fixtures/filenames.tsv` (SPEC 9.2 part a, ADR 0031 #3): invented
/// names only, adversarial on purpose. Columns: name, expected artists (" | " between names, primary first, empty
/// when the name has no artist), expected title, expected version text (empty when none).
///
/// A row passes when some split pair has the expected title (alone, or followed by its version words) and its artist
/// text splits (`NameParser.splitArtists`) into the expected artists. A few rows are band names a parser cannot know
/// ("A & B" as one act): they fail by design, which is why the floors are below 100%.
final class NameParserCorpusTests: XCTestCase {
    private struct Row {
        let name: String
        let artists: [String]
        let title: String
        let version: String
    }

    private func loadCorpus() -> [Row] {
        var root: URL = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root = root.deletingLastPathComponent() }  // file, Tests, SonanceCore, src
        let url: URL = root.appendingPathComponent("tests").appendingPathComponent("fixtures")
            .appendingPathComponent("filenames.tsv")
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            XCTFail("cannot read the corpus at tests/fixtures/filenames.tsv: \(error)")
            return []
        }
        var rows: [Row] = []
        var isHeader: Bool = true
        for rawLine: String in text.components(separatedBy: "\n") {
            var line: String = rawLine
            if line.hasSuffix("\r") { line.removeLast() }
            if line.isEmpty { continue }
            let columns: [String] = line.components(separatedBy: "\t")
            if isHeader {
                isHeader = false
                XCTAssertEqual(columns, ["name", "artists", "title", "version"], "unexpected header")
                continue
            }
            guard columns.count == 4 else {
                XCTFail("malformed corpus row (\(columns.count) columns)")
                continue
            }
            let artists: [String] = columns[1].isEmpty ? [] : columns[1].components(separatedBy: " | ")
            rows.append(Row(name: columns[0], artists: artists, title: columns[2], version: columns[3]))
        }
        return rows
    }

    private func versionWords(_ text: String, config: RecognitionConfig) -> [String] {
        var words: [String] = []
        for token: String in NameFold.tokens(text) where config.versionTokens.contains(token) && !words.contains(token) {
            words.append(token)
        }
        return words
    }

    func testCorpusAccuracy() {
        let rows: [Row] = loadCorpus()
        XCTAssertGreaterThanOrEqual(rows.count, 500, "SPEC 9.2: at least 500 names")

        let config: RecognitionConfig = RecognitionConfig()
        let parser: NameParser = NameParser(config: config)
        var withArtist: Int = 0
        var strictOK: Int = 0
        var primaryOK: Int = 0
        var withoutArtist: Int = 0
        var withoutArtistOK: Int = 0
        var versionOK: Int = 0
        var liveRows: Int = 0
        var liveOK: Int = 0
        var failures: [String] = []

        for row: Row in rows {
            let parsed: ParsedName = parser.parse(row.name)
            let title: String = NameFold.fold(row.title)
            let titleWithVersion: String = NameFold.fold(row.title + " " + row.version)
            let expectedArtists: [String] = row.artists.map { NameFold.fold($0) }

            if row.artists.isEmpty {
                withoutArtist += 1
                let shown: String = NameFold.fold(parsed.provisional.title)
                if parsed.splitPairs.isEmpty && parsed.provisional.artist.isEmpty
                    && (shown == title || shown == titleWithVersion)
                {
                    withoutArtistOK += 1
                } else {
                    failures.append("no-artist: \(row.name.debugDescription) -> \(parsed.cleaned.debugDescription)")
                }
            } else {
                withArtist += 1
                var strict: Bool = false
                var primary: Bool = false
                for pair: NameSplit in parsed.splitPairs {
                    let pairTitle: String = NameFold.fold(pair.title)
                    if pairTitle != title && pairTitle != titleWithVersion { continue }
                    let artists: [String] = NameParser.splitArtists(pair.artist).map { NameFold.fold($0) }
                    if artists.first == expectedArtists.first { primary = true }
                    if artists == expectedArtists { strict = true }
                }
                if strict { strictOK += 1 } else {
                    failures.append("artists: \(row.name.debugDescription) -> \(parsed.cleaned.debugDescription)")
                }
                if primary { primaryOK += 1 }
            }

            let expectedVersions: [String] = versionWords(row.version, config: config)
            if parsed.versions == expectedVersions {
                versionOK += 1
            } else {
                failures.append("version: \(row.name.debugDescription) -> \(parsed.versions)")
            }
            if expectedVersions.contains("live") || expectedVersions.contains("unplugged") {
                liveRows += 1
                if parsed.isLive { liveOK += 1 }
            }
        }

        print(
            "Corpus: \(rows.count) names; with artist \(withArtist): artists+title \(strictOK), primary+title \(primaryOK); "
                + "without artist \(withoutArtist): title \(withoutArtistOK); versions \(versionOK)/\(rows.count); "
                + "live flag \(liveOK)/\(liveRows); failures \(failures.count)"
        )
        for failure: String in failures.prefix(40) { print("  \(failure)") }

        XCTAssertGreaterThan(withArtist, 400)
        XCTAssertGreaterThan(withoutArtist, 20)
        XCTAssertGreaterThanOrEqual(Double(strictOK), 0.95 * Double(withArtist), "artists + title")
        XCTAssertGreaterThanOrEqual(Double(primaryOK), 0.95 * Double(withArtist), "primary artist + title")
        XCTAssertGreaterThanOrEqual(Double(withoutArtistOK), 0.95 * Double(withoutArtist), "no-artist titles")
        XCTAssertGreaterThanOrEqual(Double(versionOK), 0.95 * Double(rows.count), "version words")
        XCTAssertEqual(liveOK, liveRows, "every live version must set isLive")
    }

    func testCorpusRowsAreWellFormed() {
        let rows: [Row] = loadCorpus()
        var names: Set<String> = []
        for row: Row in rows {
            XCTAssertFalse(row.name.isEmpty)
            XCTAssertFalse(row.title.isEmpty)
            XCTAssertTrue(names.insert(row.name).inserted, "duplicate name \(row.name.debugDescription)")
            XCTAssertFalse(row.name.contains("\t"))
        }
    }

    func testParsingTheCorpusIsDeterministic() {
        let parser: NameParser = NameParser()
        for row: Row in loadCorpus().prefix(200) {
            XCTAssertEqual(parser.parse(row.name), parser.parse(row.name))
        }
    }
}

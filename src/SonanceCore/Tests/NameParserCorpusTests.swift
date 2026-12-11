import Foundation
import SonanceCore
import XCTest

/// Parser accuracy on the synthetic corpus `tests/fixtures/filenames.tsv` (SPEC 9.2 part a, ADR 0031 #3): invented
/// names only, adversarial on purpose. Columns: name, expected artists (" | " between names, primary first, empty
/// when the name has no artist), expected title, expected version text (empty when none).
///
/// A row passes when some split pair has the expected title (alone, or followed by its version words) and its artist
/// text splits (`NameParser.splitArtists`) into the expected artists. A few rows are band names a parser cannot know
/// ("A & B" as one act): they fail by design, which is why the floors are below 100%. The rule itself lives in
/// `NameParserEvaluation` (SonanceCore), which the Diagnostics measurement on the real library names also runs.
final class NameParserCorpusTests: XCTestCase {
    private func loadCorpus() -> [NameCorpusRow] {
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
        let parsed: NameCorpusParse = NameParserEvaluation.parseTSV(text)
        XCTAssertTrue(parsed.headerOK, "unexpected header")
        XCTAssertEqual(parsed.malformedLines, 0, "malformed corpus rows")
        return parsed.rows
    }

    func testCorpusAccuracy() {
        let rows: [NameCorpusRow] = loadCorpus()
        XCTAssertGreaterThanOrEqual(rows.count, 500, "SPEC 9.2: at least 500 names")

        let config: RecognitionConfig = RecognitionConfig()
        let parser: NameParser = NameParser(config: config)
        let result: NameParserEvaluationResult = NameParserEvaluation.evaluate(rows: rows, config: config)

        print(
            "Corpus: \(rows.count) names; with artist \(result.withArtist): artists+title \(result.strictOK), "
                + "primary+title \(result.primaryOK); without artist \(result.withoutArtist): title "
                + "\(result.withoutArtistOK); versions \(result.versionOK)/\(rows.count); "
                + "live flag \(result.liveOK)/\(result.liveRows); failures \(result.failures.count)"
        )
        for failure: NameParserFailure in result.failures.prefix(40) {
            let row: NameCorpusRow = rows[failure.rowIndex]
            let parsed: ParsedName = parser.parse(row.name)
            print("  \(failure.kind.rawValue): \(row.name.debugDescription) -> \(parsed.cleaned.debugDescription)")
        }

        XCTAssertGreaterThan(result.withArtist, 400)
        XCTAssertGreaterThan(result.withoutArtist, 20)
        XCTAssertGreaterThanOrEqual(Double(result.strictOK), 0.95 * Double(result.withArtist), "artists + title")
        XCTAssertGreaterThanOrEqual(Double(result.primaryOK), 0.95 * Double(result.withArtist), "primary artist + title")
        XCTAssertGreaterThanOrEqual(
            Double(result.withoutArtistOK), 0.95 * Double(result.withoutArtist), "no-artist titles")
        XCTAssertGreaterThanOrEqual(Double(result.versionOK), 0.95 * Double(rows.count), "version words")
        XCTAssertEqual(result.liveOK, result.liveRows, "every live version must set isLive")
    }

    func testCorpusRowsAreWellFormed() {
        let rows: [NameCorpusRow] = loadCorpus()
        var names: Set<String> = []
        for row: NameCorpusRow in rows {
            XCTAssertFalse(row.name.isEmpty)
            XCTAssertFalse(row.title.isEmpty)
            XCTAssertTrue(names.insert(row.name).inserted, "duplicate name \(row.name.debugDescription)")
            XCTAssertFalse(row.name.contains("\t"))
        }
    }

    func testParsingTheCorpusIsDeterministic() {
        let parser: NameParser = NameParser()
        for row: NameCorpusRow in loadCorpus().prefix(200) {
            XCTAssertEqual(parser.parse(row.name), parser.parse(row.name))
        }
    }
}

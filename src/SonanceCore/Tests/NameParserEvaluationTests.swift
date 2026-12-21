import SonanceCore
import XCTest

/// `NameParserEvaluation` (TSV reader and pass rule) and `RecognitionPrecision` (slice 4.5, SPEC 19 #5). Every name,
/// artist and title here is invented.
final class NameParserEvaluationTests: XCTestCase {
    private let headerLine: String = "name\tartists\ttitle\tversion"

    // MARK: - TSV

    func testParsesRowsWithArtistsAndVersions() {
        let text: String = headerLine + "\n"
            + "Alpha Trio - Night Road\tAlpha Trio\tNight Road\t\n"
            + "Beta Duo & Gamma Solo - Glass Tower (Live)\tBeta Duo | Gamma Solo\tGlass Tower\tLive\n"
            + "just a title\t\tjust a title\t\n"
        let parsed: NameCorpusParse = NameParserEvaluation.parseTSV(text)
        XCTAssertTrue(parsed.headerOK)
        XCTAssertEqual(parsed.malformedLines, 0)
        XCTAssertEqual(parsed.rows.count, 3)
        XCTAssertEqual(parsed.rows[1].artists, ["Beta Duo", "Gamma Solo"])
        XCTAssertEqual(parsed.rows[1].version, "Live")
        XCTAssertEqual(parsed.rows[2].artists, [])
        XCTAssertEqual(parsed.rows[0].version, "")
    }

    func testToleratesCRLFBOMAndBlankLines() {
        let text: String = "\u{FEFF}" + headerLine + "\r\n\r\nAlpha Trio - Night Road\tAlpha Trio\tNight Road\t\r\n\r\n"
        let parsed: NameCorpusParse = NameParserEvaluation.parseTSV(text)
        XCTAssertTrue(parsed.headerOK)
        XCTAssertEqual(parsed.rows.count, 1)
        XCTAssertEqual(parsed.rows[0].name, "Alpha Trio - Night Road")
        XCTAssertEqual(parsed.rows[0].version, "", "the CR of a CRLF line is not part of the last column")
    }

    func testTheHeaderIsRequired() {
        XCTAssertFalse(NameParserEvaluation.parseTSV("").headerOK)
        XCTAssertFalse(NameParserEvaluation.parseTSV("\n\n").headerOK)
        let noHeader: NameCorpusParse = NameParserEvaluation.parseTSV("Alpha Trio - Night Road\tAlpha Trio\tNight Road\t\n")
        XCTAssertFalse(noHeader.headerOK)
        XCTAssertTrue(noHeader.rows.isEmpty, "nothing is read without the header")
        let wrong: NameCorpusParse = NameParserEvaluation.parseTSV("name\tartist\ttitle\tversion\nA\tB\tC\t\n")
        XCTAssertFalse(wrong.headerOK)
        XCTAssertTrue(wrong.rows.isEmpty)
    }

    func testMalformedLinesAreCountedAndSkipped() {
        let text: String = headerLine + "\nonly two\tcolumns\nA - B\tA\tB\t\nfive\ta\tb\tc\td\n"
        let parsed: NameCorpusParse = NameParserEvaluation.parseTSV(text)
        XCTAssertEqual(parsed.malformedLines, 2)
        XCTAssertEqual(parsed.rows.count, 1)
    }

    func testRandomTextNeverTraps() {
        var state: UInt64 = 0xC0FF_EE12_3456_789A
        let alphabet: [Character] = Array("ab \t\n\r|-&()\u{FEFF}\u{00E9}\u{1F3B5}")
        for _ in 0..<500 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let length: Int = Int((state >> 33) % 120)
            var text: String = ""
            for _ in 0..<length {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                text.append(alphabet[Int((state >> 33) % UInt64(alphabet.count))])
            }
            _ = NameParserEvaluation.parseTSV(text)
            _ = NameParserEvaluation.parseTSV(headerLine + "\n" + text)
        }
    }

    // MARK: - Evaluation

    func testEvaluationCountsPassesAndFailures() {
        let rows: [NameCorpusRow] = [
            NameCorpusRow(name: "Alpha Trio - Night Road", artists: ["Alpha Trio"], title: "Night Road", version: ""),
            NameCorpusRow(name: "Beta Duo - Glass Tower (Live)", artists: ["Beta Duo"], title: "Glass Tower", version: "Live"),
            NameCorpusRow(name: "Solo Title Only", artists: [], title: "Solo Title Only", version: ""),
            // Fails on purpose: the parser cannot know the act is "Delta & Echo", so the artists differ.
            NameCorpusRow(name: "Delta & Echo - Quiet Hours", artists: ["Delta & Echo"], title: "Quiet Hours", version: ""),
            // Fails on purpose: a version that the name does not carry.
            NameCorpusRow(name: "Gamma Solo - Plain Song", artists: ["Gamma Solo"], title: "Plain Song", version: "Remix"),
        ]
        let result: NameParserEvaluationResult = NameParserEvaluation.evaluate(rows: rows)
        XCTAssertEqual(result.rows, 5)
        XCTAssertEqual(result.withArtist, 4)
        XCTAssertEqual(result.withoutArtist, 1)
        XCTAssertEqual(result.withoutArtistOK, 1)
        XCTAssertEqual(result.liveRows, 1)
        XCTAssertEqual(result.liveOK, 1)
        XCTAssertGreaterThanOrEqual(result.strictOK, 3)
        XCTAssertTrue(result.failedRowIndices.contains(4), "the missing version is a failure")
        XCTAssertEqual(result.failedRowIndices, result.failedRowIndices.sorted())
        XCTAssertEqual(Set(result.failedRowIndices).count, result.failedRowIndices.count, "each row once")
        XCTAssertEqual(result.versionOK, 4)
        XCTAssertEqual(result.strictRate, Double(result.strictOK) / 4)
    }

    func testEvaluationOfNothingIsAllZero() {
        let result: NameParserEvaluationResult = NameParserEvaluation.evaluate(rows: [])
        XCTAssertEqual(result, NameParserEvaluationResult())
        XCTAssertEqual(result.strictRate, 0)
        XCTAssertEqual(result.versionRate, 0)
        XCTAssertTrue(result.failedRowIndices.isEmpty)
    }

    // MARK: - Precision

    private let truth: [NameCorpusRow] = [
        NameCorpusRow(name: "Alpha Trio - Night Road", artists: ["Alpha Trio"], title: "Night Road", version: ""),
        NameCorpusRow(name: "Beta Duo - Glass Tower (Live)", artists: ["Beta Duo"], title: "Glass Tower", version: "Live"),
        NameCorpusRow(name: "Gamma Solo - Plain Song", artists: ["Gamma Solo", "Delta Band"], title: "Plain Song", version: ""),
        NameCorpusRow(name: "Untitled Jam", artists: [], title: "Untitled Jam", version: ""),
    ]

    private func entry(
        _ name: String,
        _ state: RecognitionKind,
        _ score: Double?,
        title: String,
        version: String? = nil,
        artist: String?,
        confirmation: RecognitionConfirmation? = nil
    ) -> RecognitionAuditEntry {
        return RecognitionAuditEntry(
            baseName: name, state: state, score: score, title: title, version: version, primaryArtist: artist,
            confirmation: confirmation)
    }

    func testEndToEndCountsWhatNeededNothingOrOneTapOnTheFirstCandidate() {
        let name: String = "Alpha Trio - Night Road"
        func right(_ state: RecognitionKind, _ how: RecognitionConfirmation? = nil) -> RecognitionAuditEntry {
            return entry(name, state, nil, title: "Night Road", artist: "Alpha Trio", confirmation: how)
        }
        let entries: [RecognitionAuditEntry] = [
            right(.tagged), right(.autoAccepted), right(.toVerify), right(.userConfirmed, .topCandidate),
            right(.userConfirmed, .otherCandidate), right(.userConfirmed, .typed), right(.userConfirmed, .folder),
            right(.userConfirmed, .alias), right(.userConfirmed), right(.inbox), right(.pending),
            entry(name, .userConfirmed, nil, title: "Another", artist: "Alpha Trio", confirmation: .topCandidate),
            entry("Not In The Corpus", .tagged, nil, title: "X", artist: "Y"),
        ]
        let result: RecognitionPrecisionResult = RecognitionPrecision.audit(truth: truth, entries: entries)
        XCTAssertEqual(result.matchedTracks, 12)
        XCTAssertEqual(result.endToEndRight, 4)
        XCTAssertEqual(result.confirmedUnrecorded, 1)
    }

    func testPrecisionOfTheAutomaticAccepts() {
        let entries: [RecognitionAuditEntry] = [
            entry("Alpha Trio - Night Road", .autoAccepted, 0.93, title: "Night Road", artist: "Alpha Trio"),
            entry("Beta Duo - Glass Tower (Live)", .autoAccepted, 0.88, title: "Glass Tower", version: "Live", artist: "Beta Duo"),
            entry("Gamma Solo - Plain Song", .autoAccepted, 0.9, title: "Plain Song", artist: "Someone Else"),
            entry("Untitled Jam", .autoAccepted, 0.86, title: "untitled jam", artist: "Whoever"),
            entry("Other File Not In The Corpus", .autoAccepted, 0.95, title: "X", artist: "Y"),
            entry("alpha trio night road", .toVerify, 0.7, title: "Night Road", artist: "Alpha Trio"),
        ]
        let result: RecognitionPrecisionResult = RecognitionPrecision.audit(truth: truth, entries: entries)
        XCTAssertEqual(result.truthRows, 4)
        XCTAssertEqual(result.libraryTracks, 6)
        XCTAssertEqual(result.matchedTracks, 5, "the folded name of the last one matches the first row too")
        XCTAssertEqual(result.matchedRows, 4)
        XCTAssertEqual(result.autoAccepted, 4)
        XCTAssertEqual(result.autoAcceptedCorrect, 3, "a row without an artist does not check the artist")
        XCTAssertEqual(result.wrongEntryIndices, [2])
        XCTAssertEqual(result.unmatchedEntryIndices, [4])
        XCTAssertEqual(result.precision, 0.75)
        XCTAssertEqual(result.libraryByState[.autoAccepted], 5)
        XCTAssertEqual(result.libraryByState[.toVerify], 1)
        XCTAssertEqual(result.matchedByState[.autoAccepted], 4)
        XCTAssertEqual(result.matchedByState[.toVerify], 1)
    }

    func testOnlyScoresAtOrAboveTheThresholdCountAsAutomatic() {
        let threshold: Double = RecognitionConfig().verifyBand
        XCTAssertEqual(threshold, 0.85)
        let entries: [RecognitionAuditEntry] = [
            entry("Alpha Trio - Night Road", .autoAccepted, threshold, title: "Night Road", artist: "Alpha Trio"),
            entry("Beta Duo - Glass Tower (Live)", .autoAccepted, threshold - 0.001, title: "Glass Tower", artist: "Beta Duo"),
            entry("Gamma Solo - Plain Song", .autoAccepted, nil, title: "Plain Song", artist: "Gamma Solo"),
            entry("Untitled Jam", .userConfirmed, nil, title: "Untitled Jam", artist: nil),
        ]
        let result: RecognitionPrecisionResult = RecognitionPrecision.audit(truth: truth, entries: entries)
        XCTAssertEqual(result.autoAccepted, 1)
        XCTAssertEqual(result.autoAcceptedCorrect, 1)
        XCTAssertEqual(result.precision, 1)
        XCTAssertEqual(result.matchedByState[.userConfirmed], 1)
    }

    func testTitleWithVersionAndAccentsAreComparedFolded() {
        let row: NameCorpusRow = NameCorpusRow(
            name: "Caf\u{00E9} Quartet - Soir\u{00E9}e (Remastered)", artists: ["Caf\u{00E9} Quartet"], title: "Soir\u{00E9}e",
            version: "Remastered")
        let alone: RecognitionAuditEntry = entry(
            "Caf\u{00E9} Quartet - Soir\u{00E9}e (Remastered)", .autoAccepted, 0.9, title: "SOIREE", artist: "cafe quartet")
        let combined: RecognitionAuditEntry = entry(
            "x", .autoAccepted, 0.9, title: "Soir\u{00E9}e (Remastered)", artist: "Caf\u{00E9} Quartet")
        let split: RecognitionAuditEntry = entry(
            "x", .autoAccepted, 0.9, title: "Soir\u{00E9}e", version: "Remastered", artist: "Caf\u{00E9} Quartet")
        let wrong: RecognitionAuditEntry = entry(
            "x", .autoAccepted, 0.9, title: "Soir\u{00E9}e Reprise", artist: "Caf\u{00E9} Quartet")
        XCTAssertTrue(RecognitionPrecision.isCorrect(alone, expected: row))
        XCTAssertTrue(RecognitionPrecision.isCorrect(combined, expected: row))
        XCTAssertTrue(RecognitionPrecision.isCorrect(split, expected: row))
        XCTAssertFalse(RecognitionPrecision.isCorrect(wrong, expected: row))
    }

    func testGuestsInTheCatalogTitleDoNotMakeAMatchWrong() {
        let row: NameCorpusRow = NameCorpusRow(
            name: "Alpha Trio ft Beta Duo - Night Road", artists: ["Alpha Trio", "Beta Duo", "Gamma Solo"],
            title: "Night Road", version: "")
        let guests: RecognitionAuditEntry = entry(
            "x", .autoAccepted, 1, title: "Night Road (feat. Beta Duo & Gamma Solo)", artist: "Alpha Trio")
        let square: RecognitionAuditEntry = entry("x", .autoAccepted, 1, title: "Night Road [Ft Beta Duo]", artist: "Alpha Trio")
        let other: RecognitionAuditEntry = entry("x", .autoAccepted, 1, title: "Night Road (Reprise)", artist: "Alpha Trio")
        XCTAssertTrue(RecognitionPrecision.isCorrect(guests, expected: row))
        XCTAssertTrue(RecognitionPrecision.isCorrect(square, expected: row))
        XCTAssertFalse(RecognitionPrecision.isCorrect(other, expected: row))
        XCTAssertEqual(RecognitionPrecision.withoutGuestBracket("(feat. Beta Duo)"), "(feat. Beta Duo)", "nothing left")
        XCTAssertEqual(RecognitionPrecision.withoutGuestBracket("Night Road (Live)"), "Night Road (Live)")
        XCTAssertEqual(RecognitionPrecision.withoutGuestBracket("Night Road (featuring Beta)"), "Night Road")
    }

    func testAuditOfNothingAndRepeatedNames() {
        let empty: RecognitionPrecisionResult = RecognitionPrecision.audit(truth: [], entries: [])
        XCTAssertNil(empty.precision)
        XCTAssertEqual(empty.autoAccepted, 0)
        let twice: [RecognitionAuditEntry] = [
            entry("Alpha Trio - Night Road", .autoAccepted, 0.9, title: "Night Road", artist: "Alpha Trio"),
            entry("Alpha Trio - Night Road", .autoAccepted, 0.9, title: "Night Road", artist: "Alpha Trio"),
        ]
        let result: RecognitionPrecisionResult = RecognitionPrecision.audit(truth: truth, entries: twice)
        XCTAssertEqual(result.matchedTracks, 2)
        XCTAssertEqual(result.matchedRows, 1)
        XCTAssertEqual(result.autoAcceptedCorrect, 2)
    }
}

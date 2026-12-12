import Foundation
import SonanceCore
import SonanceData
import XCTest
@testable import Sonance

/// The wrong-accept detail lines of the real-corpus share text (slice 4.5b). Every name below is invented.
final class RealCorpusAuditTests: XCTestCase {
    private func entry(version: String? = nil, artist: String? = "Banda Uno", score: Double? = 0.93) -> RecognitionAuditEntry {
        return RecognitionAuditEntry(
            baseName: "Banda Uno - Titolo", state: .autoAccepted, score: score, title: "Altro Titolo", version: version,
            primaryArtist: artist)
    }

    func testWrongDetailShowsAppliedAndExpected() {
        let row: NameCorpusRow = NameCorpusRow(
            name: "Banda Uno - Titolo", artists: ["Banda Uno", "Neon Corsari"], title: "Titolo", version: "Remix")
        let detail: String = RealCorpusAudit.wrongDetail(entry: entry(version: "Live"), row: row)
        XCTAssertEqual(
            detail,
            "  applicato: Banda Uno \u{2014} Altro Titolo [Live] \u{00B7} punteggio 0.93\n"
                + "  atteso: Banda Uno | Neon Corsari \u{2014} Titolo [Remix]")
    }

    func testWrongDetailWithoutVersionOrArtistOrRow() {
        let row: NameCorpusRow = NameCorpusRow(name: "x", artists: ["Banda Uno"], title: "Titolo", version: "")
        let plain: String = RealCorpusAudit.wrongDetail(entry: entry(artist: nil, score: nil), row: row)
        XCTAssertEqual(
            plain,
            "  applicato: (nessun artista) \u{2014} Altro Titolo \u{00B7} punteggio n.d.\n"
                + "  atteso: Banda Uno \u{2014} Titolo")
        XCTAssertTrue(RealCorpusAudit.wrongDetail(entry: entry(), row: nil).hasSuffix("atteso: (riga non trovata)"))
    }

    func testShareTextKeepsDetailsOutOfTheReportLines() {
        var report: RealCorpusReport = RealCorpusReport()
        report.fileFound = true
        report.headerOK = true
        report.wrongAcceptedNames = ["Banda Uno - Titolo"]
        report.wrongAcceptedDetails = ["  applicato: A \u{2014} B \u{00B7} punteggio 0.93\n  atteso: C \u{2014} D"]
        let lines: [String] = report.shareText.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("Banda Uno - Titolo"))
        XCTAssertTrue(lines.contains("  atteso: C \u{2014} D"))
        XCTAssertFalse(report.reportLines.joined(separator: "\n").contains("applicato"))
        XCTAssertFalse(report.reportLines.joined(separator: "\n").contains("Banda Uno - Titolo"))
    }
}

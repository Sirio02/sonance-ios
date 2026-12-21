import Foundation
import SonanceCore
import SonanceData

/// SPEC 19 #5 on the real library (slice 4.5, ADR 0031 #3): the user puts a labelled file `sonance-corpus.tsv` in the
/// app's Documents folder (columns `name`, `artists`, `title`, `version`, header required, " | " between artists) and
/// this measures, on the device, how well the parser reads those names and how many of the automatic accepts carry
/// the title and primary artist the file says. Counts and percentages go to the Diagnostics report; the names of the
/// failing rows are kept apart and are for the screen and an explicit share action only: they are never logged and
/// never part of `reportLines`.
struct RealCorpusReport: Sendable, Equatable {
    /// The library was open when the audit ran.
    var libraryReady: Bool = true
    var fileFound: Bool = false
    var headerOK: Bool = false
    var malformedLines: Int = 0
    var rows: Int = 0
    var parser: NameParserEvaluationResult = NameParserEvaluationResult()
    var precision: RecognitionPrecisionResult = RecognitionPrecisionResult()
    /// Names of the rows the parser failed (on screen and explicit share only).
    var failingNames: [String] = []
    /// File names of the automatic accepts that are wrong (on screen and explicit share only).
    var wrongAcceptedNames: [String] = []
    /// For each name of `wrongAcceptedNames` (same order), two lines: what recognition applied and what the labelled
    /// row expects. Same privacy as the names: screen and explicit share only, never `reportLines`, never a log.
    var wrongAcceptedDetails: [String] = []

    /// Lines for the Diagnostics report: counts and percentages only, no names.
    var reportLines: [String] {
        if !libraryReady { return ["Corpus reale: libreria non pronta"] }
        if !fileFound { return ["Corpus reale: nessun file sonance-corpus.tsv in Documents"] }
        if !headerOK { return ["Corpus reale: file senza l'intestazione name/artists/title/version"] }
        let threshold: String = String(format: "%.2f", RecognitionConfig().verifyBand)
        var lines: [String] = [
            "Corpus reale: \(rows) righe (\(malformedLines) malformate) · \(precision.libraryTracks) brani in libreria",
            "  parser: artista e titolo \(RealCorpusReport.ratio(parser.strictOK, parser.withArtist))"
                + " · artista primario \(RealCorpusReport.ratio(parser.primaryOK, parser.withArtist))"
                + " · senza artista \(RealCorpusReport.ratio(parser.withoutArtistOK, parser.withoutArtist))"
                + " · versioni \(RealCorpusReport.ratio(parser.versionOK, parser.rows))"
                + " · live \(RealCorpusReport.ratio(parser.liveOK, parser.liveRows))",
            "  abbinati: \(precision.matchedTracks) brani su \(precision.matchedRows) righe"
                + " · auto >= \(threshold): \(precision.autoAccepted)"
                + " · corretti \(RealCorpusReport.ratio(precision.autoAcceptedCorrect, precision.autoAccepted))",
        ]
        var states: [String] = []
        for kind: RecognitionKind in RecognitionKind.allCases {
            states.append("\(kind.rawValue)=\(precision.matchedByState[kind] ?? 0)")
        }
        lines.append(
            "  da soli o con un tocco sul primo candidato: "
                + RealCorpusReport.ratio(precision.endToEndRight, precision.matchedTracks)
                + " · conferme giuste senza storia: \(precision.confirmedUnrecorded)")
        lines.append("  stati degli abbinati: " + states.joined(separator: " "))
        return lines
    }

    /// The names of the failing rows, for the on-screen list and the explicit share action. Real names: never logged.
    var shareText: String {
        var lines: [String] = ["Sonance · corpus reale · righe non riuscite"]
        lines.append("Parser (\(failingNames.count)):")
        lines += failingNames
        lines.append("")
        lines.append("Accettati in automatico ma sbagliati (\(wrongAcceptedNames.count)):")
        for (index, name) in wrongAcceptedNames.enumerated() {
            lines.append(name)
            if index < wrongAcceptedDetails.count { lines.append(wrongAcceptedDetails[index]) }
        }
        return lines.joined(separator: "\n")
    }

    /// "12/14 (85.7%)", or "0/0 (n.d.)" when the whole is 0.
    static func ratio(_ part: Int, _ whole: Int) -> String {
        if whole <= 0 { return "\(part)/\(whole) (n.d.)" }
        return "\(part)/\(whole) (" + String(format: "%.1f", Double(part) * 100 / Double(whole)) + "%)"
    }
}

enum RealCorpusAudit {
    /// `Documents/sonance-corpus.tsv`. The Documents inbox skips `.tsv` files silently and never deletes them.
    static var fileURL: URL {
        return URL.documentsDirectory.appending(path: "sonance-corpus.tsv", directoryHint: .notDirectory)
    }

    /// Largest corpus file read.
    static let maximumBytes: Int = 20 * 1024 * 1024

    /// Runs on the open library (`LibraryHost.shared.store`). Off the main actor.
    @MainActor
    static func runOnLibrary() async -> RealCorpusReport {
        guard let store: LibraryStore = LibraryHost.shared.store else {
            var report: RealCorpusReport = RealCorpusReport()
            report.libraryReady = false
            return report
        }
        return await run(store: store, fileURL: fileURL)
    }

    /// Reads the file, runs the parser evaluation and the precision audit, and returns counts plus the failing names.
    @concurrent static func run(store: LibraryStore, fileURL: URL) async -> RealCorpusReport {
        var report: RealCorpusReport = RealCorpusReport()
        guard let size: Int64 = BackupIO.fileSize(fileURL), size <= Int64(maximumBytes), let data: Data = try? Data(contentsOf: fileURL)
        else { return report }
        report.fileFound = true
        let parsed: NameCorpusParse = NameParserEvaluation.parseTSV(String(decoding: data, as: UTF8.self))
        report.headerOK = parsed.headerOK
        report.malformedLines = parsed.malformedLines
        if !parsed.headerOK { return report }
        report.rows = parsed.rows.count
        report.parser = NameParserEvaluation.evaluate(rows: parsed.rows)
        report.failingNames = report.parser.failedRowIndices.map { (index: Int) -> String in parsed.rows[index].name }
        guard let entries: [RecognitionAuditEntry] = try? await store.recognitionAudit() else {
            report.libraryReady = false
            return report
        }
        report.precision = RecognitionPrecision.audit(truth: parsed.rows, entries: entries)
        report.wrongAcceptedNames = report.precision.wrongEntryIndices.map { (index: Int) -> String in entries[index].baseName }
        var rowByKey: [String: NameCorpusRow] = [:]
        for row: NameCorpusRow in parsed.rows {
            let key: String = NameFold.fold(row.name)
            if key.isEmpty || rowByKey[key] != nil { continue }
            rowByKey[key] = row  // the first row of a repeated name wins, as in `RecognitionPrecision.audit`
        }
        for index: Int in report.precision.wrongEntryIndices {
            let entry: RecognitionAuditEntry = entries[index]
            report.wrongAcceptedDetails.append(wrongDetail(entry: entry, row: rowByKey[NameFold.fold(entry.baseName)]))
        }
        return report
    }

    /// Two lines for one wrong automatic accept: the applied values and the expected ones.
    static func wrongDetail(entry: RecognitionAuditEntry, row: NameCorpusRow?) -> String {
        let score: String = entry.score.map { (value: Double) -> String in String(format: "%.2f", value) } ?? "n.d."
        let applied: String = "  applicato: " + describe(
            artists: entry.primaryArtist ?? "(nessun artista)", title: entry.title, version: entry.version ?? "")
            + " · punteggio " + score
        guard let row: NameCorpusRow = row else { return applied + "\n  atteso: (riga non trovata)" }
        let expected: String = "  atteso: " + describe(
            artists: row.artists.joined(separator: NameParserEvaluation.artistSeparator), title: row.title,
            version: row.version)
        return applied + "\n" + expected
    }

    private static func describe(artists: String, title: String, version: String) -> String {
        var text: String = artists + " \u{2014} " + title
        if !version.isEmpty { text += " [" + version + "]" }
        return text
    }
}

// Test-only (S0.5 is closed, ADR 0019): text rendering of the fixture probe report for a phone screen
// (monospaced, at most 60 columns). Shared helpers (`padded`, `wrap`, field letters and labels) stay in
// `TagReportText` in the library.

import Foundation
import SonanceCore
import SonanceFixtures

@testable import SonanceAudio

enum FixtureReportText {
    static let width: Int = TagReportText.width

    static func padded(_ text: String, _ columns: Int) -> String { TagReportText.padded(text, columns) }

    static func wrap(prefix: String, items: [String]) -> [String] { TagReportText.wrap(prefix: prefix, items: items) }

    static func legendLines() -> [String] {
        var lines: [String] = [
            "Simboli: \u{2713} giusto  \u{2717} sbagliato  \u{00B7} manca",
            "         ! falso positivo  - niente da leggere",
            "         ~ numero giusto, totale mancante",
        ]
        var fields: [String] = []
        for field in TagField.allCases { fields.append("\(field.letter) \(field.italianLabel)") }
        lines.append(contentsOf: wrap(prefix: "Campi: ", items: fields))
        let order: String = String(TagField.allCases.map { $0.letter })
        lines.append("Ordine: \(order)")
        lines.append("Lettori: AV AVFoundation, AT AudioToolbox,")
        lines.append("         own parser nostro")
        return lines
    }

    // MARK: Fixtures

    static func shortCode(_ id: String) -> String {
        switch id {
        case "mp3-id3v23": return "M23"
        case "mp3-id3v24": return "M24"
        case "flac-tagged": return "FLC"
        case "wav-info": return "WVI"
        case "wav-info-utf8": return "WVU"
        case "wav-id3": return "WV3"
        case "m4a-aac": return "AAC"
        case "m4a-alac": return "ALC"
        default: return String(id.prefix(3)).uppercased()
        }
    }

    static func decodeText(_ check: DecodeCheck) -> String {
        var text = "dec \(check.ok ? "s\u{00EC}" : "NO")"
        if !check.opens {
            text += " non apre"
            if !check.note.isEmpty { text += " (\(check.note))" }
            return text
        }
        if let frames = check.frames {
            text += " \(frames)/\(check.expectedFrames)"
        }
        if check.tolerance > 0 { text += " \u{00B1}\(check.tolerance)" }
        if check.bitExactRequired {
            if let mismatches = check.mismatches {
                text += mismatches == 0 ? " bit ok" : " \(mismatches) diff"
            } else {
                text += " bit NO"
            }
        }
        if check.injectionChecked {
            text += check.injectionIdentical == true ? " inj =" : " inj DIVERSO"
        }
        if !check.note.isEmpty { text += " (\(check.note))" }
        return text
    }

    static func gradeString(_ reading: ReaderReading) -> String {
        var symbols = ""
        for field in TagField.allCases { symbols.append(reading.grade(field).symbol) }
        return symbols
    }

    /// Table cell for the "tag letto sì/no" summary.
    static func cell(_ grade: FieldGrade) -> String {
        switch grade {
        case .correct: return "s\u{00EC}"
        case .partial: return "~"
        case .wrong: return "ERR"
        case .missing: return "no"
        case .falsePositive: return "!"
        case .notApplicable: return "-"
        }
    }

    static func probeLines(_ report: TagProbeReport) -> [String] {
        var out: [String] = []
        out.append("Prova tag S0.5 \u{00B7} \(report.results.count) fixture")
        for error in report.errors { out.append("ERRORE: \(error)") }
        out.append(contentsOf: legendLines())
        out.append("")

        for result in report.results {
            let id: String = padded(result.spec.id, 14)
            out.append(id + decodeText(result.decode))
            for reading in result.readings {
                out.append(id + padded(reading.kind.shortLabel, 4) + gradeString(reading))
            }
        }

        // What AVFoundation exposed (key names of synthetic fixtures only).
        var keyLines: [String] = []
        for result in report.results {
            guard let reading = result.reading(.avFoundation), !reading.keysSeen.isEmpty else { continue }
            keyLines.append(contentsOf: wrap(prefix: result.spec.id + ": ", items: reading.keysSeen))
        }
        if !keyLines.isEmpty {
            out.append("")
            out.append("Chiavi viste da AVFoundation (solo nomi):")
            out.append(contentsOf: keyLines)
        }
        var atKeyLines: [String] = []
        for result in report.results {
            guard let reading = result.reading(.audioToolbox), !reading.keysSeen.isEmpty else { continue }
            atKeyLines.append(contentsOf: wrap(prefix: result.spec.id + ": ", items: reading.keysSeen))
        }
        if !atKeyLines.isEmpty {
            out.append("")
            out.append("Chiavi viste da AudioToolbox (solo nomi):")
            out.append(contentsOf: atKeyLines)
        }

        var noteLines: [String] = []
        for result in report.results {
            for reading in result.readings where reading.kind != .own && !reading.diagnostics.isEmpty {
                let prefix: String = "\(result.spec.id) \(reading.kind.shortLabel): "
                noteLines.append(contentsOf: wrap(prefix: prefix, items: reading.diagnostics))
            }
        }
        if !noteLines.isEmpty {
            out.append("")
            out.append("Note dei lettori (stati e conteggi):")
            out.append(contentsOf: noteLines)
        }

        out.append("")
        out.append(contentsOf: summaryLines(report))
        return out
    }

    // MARK: Summary "tag letto sì/no"

    static func summaryLines(_ report: TagProbeReport) -> [String] {
        let tagged: [FixtureResult] = report.results.filter { !$0.isControl }
        let controls: [FixtureResult] = report.results.filter { $0.isControl }
        var out: [String] = []
        out.append("Tag letto s\u{00EC}/no (s\u{00EC} = valore giusto,")
        out.append("ERR = diverso, ~ = manca il totale, - = non nel file)")
        var codes: [String] = []
        for result in tagged { codes.append("\(shortCode(result.spec.id)) \(result.spec.id)") }
        out.append(contentsOf: wrap(prefix: "Colonne: ", items: codes))

        for kind in TagReaderKind.allCases {
            out.append("")
            out.append(kind.title)
            var header: String = padded("", 12)
            for result in tagged { header += padded(shortCode(result.spec.id), 4) }
            out.append(header)
            for field in TagField.allCases {
                var row: String = padded(field.italianLabel, 12)
                for result in tagged {
                    let grade: FieldGrade = result.reading(kind)?.grade(field) ?? .notApplicable
                    row += padded(cell(grade), 4)
                }
                out.append(row)
            }
        }

        out.append("")
        var falsePositives: [String] = []
        for kind in TagReaderKind.allCases {
            var count = 0
            for result in controls { count += result.reading(kind)?.falsePositiveCount ?? 0 }
            falsePositives.append("\(kind.shortLabel) \(count)")
        }
        out.append("Falsi positivi sui controlli: " + falsePositives.joined(separator: ", "))
        let decodeFailures: Int = report.results.filter { !$0.decode.ok }.count
        out.append("Decodifica: \(report.results.count - decodeFailures)/\(report.results.count) ok")
        return out
    }
}

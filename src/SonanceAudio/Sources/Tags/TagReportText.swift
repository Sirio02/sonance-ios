// Text rendering of the real-file report for a phone screen (monospaced, at most 60 columns). Labels are
// Italian (user-facing). Only yes/no flags and symbols are printed. The fixture report lives in the test target.

import Foundation
import SonanceCore

extension TagField {
    /// One letter per field in the compact grade strings (order = `TagField.allCases`).
    var letter: Character {
        switch self {
        case .title: return "T"
        case .artist: return "A"
        case .album: return "L"
        case .albumArtist: return "B"
        case .track: return "N"
        case .disc: return "D"
        case .year: return "Y"
        case .genre: return "G"
        case .artwork: return "C"
        case .replayGainTrack: return "r"
        case .replayGainAlbum: return "R"
        case .iTunNorm: return "S"
        }
    }

    /// Italian row label, at most 11 characters.
    var italianLabel: String {
        switch self {
        case .title: return "titolo"
        case .artist: return "artista"
        case .album: return "album"
        case .albumArtist: return "album art."
        case .track: return "traccia"
        case .disc: return "disco"
        case .year: return "anno"
        case .genre: return "genere"
        case .artwork: return "copertina"
        case .replayGainTrack: return "RG traccia"
        case .replayGainAlbum: return "RG album"
        case .iTunNorm: return "SoundCheck"
        }
    }
}

enum TagReportText {
    static let width: Int = 60

    static func padded(_ text: String, _ columns: Int) -> String {
        if text.count >= columns { return text }
        return text + String(repeating: " ", count: columns - text.count)
    }

    static func yesNo(_ value: Bool) -> String { value ? "s\u{00EC}" : "no" }

    /// `items` joined by ", " and wrapped at `width` columns; continuation lines start with two spaces.
    static func wrap(prefix: String, items: [String]) -> [String] {
        var lines: [String] = []
        var current: String = prefix
        var atStart = true
        for item in items {
            let piece: String = atStart ? item : ", " + item
            if !atStart && current.count + piece.count + 1 > width {  // +1 for the trailing comma
                lines.append(current + ",")
                current = "  " + item
            } else {
                current += piece
            }
            atStart = false
        }
        if !atStart { lines.append(current) }
        return lines
    }

    // MARK: Real file

    static func realFileLines(_ report: RealFileReport, title: String) -> [String] {
        var out: [String] = []
        let duration: String = report.durationSeconds.map { "\($0) s" } ?? "? s"
        out.append("\(title) \u{00B7} .\(report.fileExtension) \u{00B7} \(report.container.label) \u{00B7} \(duration)")
        var opened: [String] = []
        for kind in TagReaderKind.allCases {
            opened.append("\(kind.shortLabel) \(yesNo(report.opened[kind] ?? false))")
        }
        out.append("Aperto: " + opened.joined(separator: " \u{00B7} ") + " \u{00B7} decode " + yesNo(report.decodeOpens))
        if report.capped { out.append("Lettura nostra limitata (tetto o file troncato): s\u{00EC}") }
        out.append(
            padded("campo", 12) + padded("AV", 4) + padded("AT", 4) + padded("own", 4)
                + padded("AV~o", 6) + "AT~o")
        for field in TagField.allCases {
            var row: String = padded(field.italianLabel, 12)
            row += padded(yesNo(report.isPresent(.avFoundation, field)), 4)
            row += padded(yesNo(report.isPresent(.audioToolbox, field)), 4)
            row += padded(yesNo(report.isPresent(.own, field)), 4)
            row += padded(report.agreement(.avFoundation, field).symbol, 6)
            row += report.agreement(.audioToolbox, field).symbol
            out.append(row)
        }
        out.append("= uguale \u{2260} diverso ? solo uno - nessuno")
        out.append("~ numero uguale, totale solo in uno")
        return out
    }
}

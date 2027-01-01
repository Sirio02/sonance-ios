import Foundation
import SonanceCore
import SwiftUI

/// Formatting shared by the library screens. Static formatters, nothing built per row.
@MainActor
enum LibraryText {
    private static let totalFormatter: DateComponentsFormatter = {
        let formatter: DateComponentsFormatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    /// "3:34" (hours folded into minutes: tracks are short).
    static func duration(ms: Int) -> String {
        let total: Int = max(ms, 0) / 1000
        let seconds: Int = total % 60
        return "\(total / 60):" + (seconds < 10 ? "0" : "") + "\(seconds)"
    }

    /// "1 h 12 min" for the album header (at least one minute).
    static func total(ms: Int) -> String {
        let seconds: Double = Double(max(ms, 60_000)) / 1000
        return UnitText.glued(totalFormatter.string(from: seconds) ?? "")
    }

    /// "10 brani" / "1 brano" (plural forms in the string catalog).
    static func trackCount(_ count: Int) -> String {
        return UnitText.glued(String(localized: "\(count) brani"))
    }

    /// The artist alone, or the unknown-artist text.
    static func artist(_ row: TrackRow) -> String {
        guard let artist: String = row.artist, !artist.isEmpty else { return String(localized: "Artista sconosciuto") }
        return artist
    }

    /// "Artist · Album", or the unknown-artist text when the track has neither.
    static func subtitle(_ row: TrackRow) -> String {
        var parts: [String] = []
        if let artist: String = row.artist, !artist.isEmpty { parts.append(artist) }
        if let album: String = row.albumTitle, !album.isEmpty { parts.append(album) }
        if parts.isEmpty { return String(localized: "Artista sconosciuto") }
        return parts.joined(separator: " · ")
    }

    /// VoiceOver text of a track row: title, artist, album, duration, "da rivedere".
    static func spoken(_ row: TrackRow) -> String {
        var parts: [String] = [row.fullTitle]
        if let artist: String = row.artist, !artist.isEmpty { parts.append(artist) }
        if let album: String = row.albumTitle, !album.isEmpty { parts.append(album) }
        if let ms: Int = row.durationMs { parts.append(duration(ms: ms)) }
        if row.needsReview { parts.append(String(localized: "da rivedere")) }
        return parts.joined(separator: ", ")
    }

    /// The first letters of a name, for the artist monogram ("Marea Alta" -> "MA").
    static func initials(_ name: String) -> String {
        let words: [Substring] = name.split(whereSeparator: { (c: Character) -> Bool in c == " " || c == "-" })
        let letters: [Character] = words.compactMap { (word: Substring) -> Character? in
            word.first(where: { (c: Character) -> Bool in c.isLetter || c.isNumber })
        }
        if letters.isEmpty { return "#" }
        return String(letters.prefix(2)).uppercased()
    }
}

/// "Riproduci" and "Casuale" for an album or an artist.
struct PlayButtonsRow: View {
    let rows: [TrackRow]
    let identifier: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { buttons }
            VStack(spacing: 12) { buttons }
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var buttons: some View {
        Button {
            PlayerModel.shared.play(rows, startAt: 0)
        } label: {
            Label("Riproduci", glyph: .play, isFirm: true)
        }
        .buttonStyle(LibraryButtonStyle(prominent: true))
        .disabled(rows.isEmpty)
        .accessibilityIdentifier("\(identifier).play")
        Button {
            PlayerModel.shared.playShuffled(rows)
        } label: {
            Label("Casuale", glyph: .shuffle, isFirm: true)
        }
        .buttonStyle(LibraryButtonStyle(prominent: false))
        .disabled(rows.isEmpty)
        .accessibilityIdentifier("\(identifier).shuffle")
    }
}

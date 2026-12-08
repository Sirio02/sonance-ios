import Foundation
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
        return totalFormatter.string(from: seconds) ?? ""
    }

    /// "10 brani" / "1 brano" (plural forms in the string catalog).
    static func trackCount(_ count: Int) -> String {
        return String(localized: "\(count) brani")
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
        var parts: [String] = [row.title]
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

/// The two button looks of the library: filled accent (primary action) and a quiet surface (secondary). Colours
/// come from the theme; at least 44 pt high; dimmed when disabled.
struct LibraryButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(prominent ? theme.onAccent : theme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 12)
            .background(
                prominent ? theme.accent : theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(Rectangle())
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
            LibraryPlayback.shared.play(rows, startAt: 0)
        } label: {
            Label("Riproduci", systemImage: "play.fill")
        }
        .buttonStyle(LibraryButtonStyle(prominent: true))
        .disabled(rows.isEmpty)
        .accessibilityIdentifier("\(identifier).play")
        Button {
            LibraryPlayback.shared.play(rows.shuffled(), startAt: 0)
        } label: {
            Label("Casuale", systemImage: "shuffle")
        }
        .buttonStyle(LibraryButtonStyle(prominent: false))
        .disabled(rows.isEmpty)
        .accessibilityIdentifier("\(identifier).shuffle")
    }
}

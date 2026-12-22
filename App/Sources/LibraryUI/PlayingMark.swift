import SwiftUI

/// The track being played, in the lists: a loudspeaker over the cover or in place of the number, the title in the accent
/// colour, a light tint behind the row. Small views that read the player themselves: a track change redraws them, not
/// the list.
enum PlayingMark {
    @MainActor
    static func isCurrent(_ trackID: Int64?) -> Bool {
        guard let trackID: Int64 = trackID else { return false }
        return PlayerModel.shared.nowPlaying?.id == trackID
    }

    /// Filled waves while the music plays, none when it is paused.
    @MainActor
    static var symbol: String { return PlayerModel.shared.isPlaying ? "speaker.wave.2.fill" : "speaker.fill" }
}

struct PlayingTitle: View {
    let trackID: Int64?
    let title: String
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        let current: Bool = PlayingMark.isCurrent(trackID)
        Text(title)
            .font(.body)
            .fontWeight(current ? .semibold : .regular)
            .foregroundStyle(current ? theme.accent : color)
            .lineLimit(2)
    }
}

/// Over the 44 pt cover of a list row.
struct PlayingCoverOverlay: View {
    let trackID: Int64

    var body: some View {
        if PlayingMark.isCurrent(trackID) {
            ZStack {
                Color.black.opacity(0.55)
                Image(systemName: PlayingMark.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .accessibilityHidden(true)
        }
    }
}

/// The number of an album row, or the loudspeaker.
struct PlayingNumber: View {
    let trackID: Int64?
    let number: Int?
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if PlayingMark.isCurrent(trackID) {
                Image(systemName: PlayingMark.symbol)
                    .font(.footnote)
                    .foregroundStyle(theme.accent)
            } else {
                Text(number.map { (n: Int) -> String in String(n) } ?? "–")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(minWidth: 26, alignment: .trailing)
    }
}

struct PlayingRowBackground: View {
    let trackID: Int64
    @Environment(\.theme) private var theme

    var body: some View {
        theme.background
            .overlay { theme.accent.opacity(PlayingMark.isCurrent(trackID) ? 0.1 : 0) }
    }
}

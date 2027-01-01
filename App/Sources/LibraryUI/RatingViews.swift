import SonanceCore
import SwiftUI

/// «Mi piace» as an item of a track row's menu; on a liked track it offers to undo it.
struct RatingMenuItems: View {
    let trackID: Int64

    var body: some View {
        let ratings: TrackRatings = TrackRatings.shared
        let liked: Bool = ratings.isLiked(trackID)
        Section {
            Button(RatingText.like(liked), menuGlyph: liked ? .heartOff : .heart) {
                ratings.toggleLike(trackID)
            }
        }
    }
}

enum RatingText {
    static func like(_ liked: Bool) -> LocalizedStringKey { liked ? "Togli Mi piace" : "Mi piace" }
}

/// The small heart of a liked row. Its own view: a like re-renders this mark, not the row.
struct LikedMark: View {
    let trackID: Int64
    @Environment(\.theme) private var theme

    var body: some View {
        if TrackRatings.shared.isLiked(trackID) {
            TextGlyph(.heartFilled, size: 15, relativeTo: .caption)
                .foregroundStyle(theme.accent)
        }
    }
}

/// VoiceOver for a track element: the rating as its value (first, in a list, whether it is the one being played, or
/// the `state` given), and the like as an action. Nil track: the `state` only.
struct RatingAccessibility: ViewModifier {
    let trackID: Int64?
    var inList: Bool = false
    /// "in riproduzione" / "in pausa" for the element that controls playback.
    var state: String? = nil

    private var value: Text {
        var parts: [String] = []
        if let state { parts.append(state) }
        guard let trackID else { return Text(verbatim: parts.joined(separator: ", ")) }
        if inList && PlayingMark.isCurrent(trackID) { parts.append(String(localized: "In riproduzione")) }
        if TrackRatings.shared.isLiked(trackID) { parts.append(String(localized: "Mi piace")) }
        if inList && LyricsLibrary.shared.hasWords(trackID) { parts.append(String(localized: "Testo disponibile")) }
        return Text(verbatim: parts.joined(separator: ", "))
    }

    func body(content: Content) -> some View {
        content
            .accessibilityValue(value)
            .accessibilityActions {
                if let trackID {
                    let ratings: TrackRatings = TrackRatings.shared
                    Button(RatingText.like(ratings.isLiked(trackID))) { ratings.toggleLike(trackID) }
                }
            }
    }
}

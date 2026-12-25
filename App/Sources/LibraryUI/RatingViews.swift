import SwiftUI

/// «Mi piace» / «Non mi piace» as menu items (track rows and the player's menu). The active one offers to undo it.
struct RatingMenuItems: View {
    let trackID: Int64

    var body: some View {
        let ratings: TrackRatings = TrackRatings.shared
        let liked: Bool = ratings.isLiked(trackID)
        let disliked: Bool = ratings.isDisliked(trackID)
        Section {
            Button(RatingText.like(liked), systemImage: liked ? "heart.slash" : "heart") {
                ratings.toggleLike(trackID)
            }
            Button(RatingText.dislike(disliked), systemImage: disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown") {
                ratings.toggleDislike(trackID)
            }
        }
    }
}

/// The rating items of the player's menu, for the current track. Its own view: a like re-renders only the menu.
struct PlayerRatingMenu: View {
    let player: PlayerModel

    var body: some View {
        if let trackID: Int64 = player.libraryTrackID {
            RatingMenuItems(trackID: trackID)
        }
    }
}

enum RatingText {
    static func like(_ liked: Bool) -> LocalizedStringKey { liked ? "Togli Mi piace" : "Mi piace" }
    static func dislike(_ disliked: Bool) -> LocalizedStringKey { disliked ? "Togli Non mi piace" : "Non mi piace" }
}

/// The small heart of a liked row. Its own view: a like re-renders this mark, not the row.
struct LikedMark: View {
    let trackID: Int64
    @Environment(\.theme) private var theme

    var body: some View {
        if TrackRatings.shared.isLiked(trackID) {
            Image(systemName: "heart.fill")
                .font(.caption)
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)
        }
    }
}

/// VoiceOver for a track element: the rating as its value (in a list, first whether it is the one being played), and
/// the two actions. Nil track: nothing.
struct RatingAccessibility: ViewModifier {
    let trackID: Int64?
    var allowsDislike: Bool = true
    var inList: Bool = false

    private var value: Text {
        guard let trackID else { return Text(verbatim: "") }
        var parts: [String] = []
        if inList && PlayingMark.isCurrent(trackID) { parts.append(String(localized: "In riproduzione")) }
        if TrackRatings.shared.isLiked(trackID) { parts.append(String(localized: "Mi piace")) }
        if TrackRatings.shared.isDisliked(trackID) { parts.append(String(localized: "Non mi piace")) }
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
                    if allowsDislike {
                        Button(RatingText.dislike(ratings.isDisliked(trackID))) { ratings.toggleDislike(trackID) }
                    }
                }
            }
    }
}

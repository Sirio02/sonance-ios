import SonanceCore
import SwiftUI

/// A track that plays its list from itself when tapped: the tap-to-play row of Home, Libreria, search, album and
/// artist pages and the "Appena aggiunti" strip. `rows` is read at tap time (the list may have changed since the
/// row was built). VoiceOver reads one button with `LibraryText.spoken(row)`.
///
/// In a list (`inList`) the row also gets the theme background and separator tint.
struct PlayableTrackButton<Content: View>: View {
    let row: TrackRow
    let identifier: String
    let inList: Bool
    let rows: @MainActor () -> [TrackRow]
    let content: Content
    @Environment(\.theme) private var theme

    init(
        row: TrackRow, identifier: String, inList: Bool = true, rows: @escaping @MainActor () -> [TrackRow],
        @ViewBuilder content: () -> Content
    ) {
        self.row = row
        self.identifier = identifier
        self.inList = inList
        self.rows = rows
        self.content = content()
    }

    var body: some View {
        if inList {
            button
                .listRowBackground(theme.background)
                .listRowSeparatorTint(theme.separator)
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            let list: [TrackRow] = rows()
            if let index: Int = list.firstIndex(where: { (candidate: TrackRow) -> Bool in candidate.id == row.id }) {
                LibraryPlayback.shared.play(list, startAt: index)
            }
        } label: {
            content
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LibraryText.spoken(row))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}

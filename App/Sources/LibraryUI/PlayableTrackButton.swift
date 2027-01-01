import SonanceCore
import SwiftUI

/// A track that plays its list from itself when tapped: the tap-to-play row of Home, Libreria, search, album and
/// artist pages and the "Appena aggiunti" strip. `rows` is read at tap time (the list may have changed since the
/// row was built): the whole list becomes the queue (ADR 0036). A long press offers "Riproduci dopo", "Aggiungi in
/// coda", "Aggiungi a playlist", "Mi piace", "Modifica dati", "Taglia" and "Elimina dalla libreria" (also VoiceOver actions).
/// VoiceOver reads one button with `LibraryText.spoken(row)`, then `detail` if there is one.
///
/// In a list (`inList`) the row also gets the theme background and separator tint.
struct PlayableTrackButton<Content: View>: View {
    let row: TrackRow
    let identifier: String
    let inList: Bool
    let detail: String?
    let rows: @MainActor () -> [TrackRow]
    let content: Content
    @Environment(\.theme) private var theme

    init(
        row: TrackRow, identifier: String, inList: Bool = true, detail: String? = nil,
        rows: @escaping @MainActor () -> [TrackRow], @ViewBuilder content: () -> Content
    ) {
        self.row = row
        self.identifier = identifier
        self.inList = inList
        self.detail = detail
        self.rows = rows
        self.content = content()
    }

    var body: some View {
        if inList {
            button
                .listRowBackground(PlayingRowBackground(trackID: row.id))
                .listRowSeparatorTint(theme.separator)
        } else {
            button
        }
    }

    private var spoken: String {
        let track: String = LibraryText.spoken(row)
        return detail.map { (text: String) -> String in track + ", " + text } ?? track
    }

    private func delete() { TrackDeletion.shared.ask([row.id], name: row.title) }

    private var button: some View {
        Button {
            let list: [TrackRow] = rows()
            if let index: Int = list.firstIndex(where: { (candidate: TrackRow) -> Bool in candidate.id == row.id }) {
                PlayerModel.shared.play(list, startAt: index)
            }
        } label: {
            content
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Riproduci dopo", menuGlyph: .playNext) {
                PlayerModel.shared.playNext([row])
            }
            Button("Aggiungi in coda", menuGlyph: .queue) {
                PlayerModel.shared.addToQueue([row])
            }
            Button("Aggiungi a playlist", menuGlyph: .addToList) { PlaylistPicker.shared.open([row.id]) }
                .accessibilityIdentifier("track.menu.playlist")
            RatingMenuItems(trackID: row.id)
            Button("Modifica dati", menuGlyph: .edit) { TrackEditor.shared.row = row }
                .accessibilityIdentifier("track.menu.edit")
            if TrackTrimmer.canCut(row) {
                Button("Taglia", menuGlyph: .trim) { TrackTrimmer.shared.row = row }
                    .accessibilityIdentifier("track.menu.trim")
            }
            Divider()
            Button("Elimina dalla libreria", menuGlyph: .trash, role: .destructive) { delete() }
                .accessibilityIdentifier("track.menu.delete")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
        .accessibilityAction(named: Text("Riproduci dopo")) { PlayerModel.shared.playNext([row]) }
        .accessibilityAction(named: Text("Aggiungi in coda")) { PlayerModel.shared.addToQueue([row]) }
        .accessibilityAction(named: Text("Aggiungi a playlist")) { PlaylistPicker.shared.open([row.id]) }
        .accessibilityAction(named: Text("Modifica dati")) { TrackEditor.shared.row = row }
        .accessibilityActions {
            if TrackTrimmer.canCut(row) {
                Button("Taglia") { TrackTrimmer.shared.row = row }
            }
        }
        .accessibilityAction(named: Text("Elimina dalla libreria")) { delete() }
        .modifier(RatingAccessibility(trackID: row.id, inList: true))
    }
}

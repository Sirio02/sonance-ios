import SonanceCore
import SwiftUI

/// The queue (SPEC 7.3): the current track, then the next ones in play order. Tap = play from there; "Modifica" or
/// a long press and drag = reorder; swipe = remove. Rows are read from the store for the visible part only (the
/// first `shownLimit` upcoming entries); the rest is counted.
struct QueueSheet: View {
    let player: PlayerModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    static let shownLimit: Int = 200

    var body: some View {
        NavigationStack {
            List {
                if let current: QueueEntry = player.queue.current {
                    Section {
                        QueueRow(row: player.row(for: current), playing: true)
                            .listRowBackground(theme.surface)
                            .accessibilityIdentifier("queue.current")
                    } header: {
                        Text("In riproduzione")
                            .secondaryText()
                    }
                }
                let upcoming: [QueueEntry] = Array(player.queue.upNext.prefix(Self.shownLimit))
                if !upcoming.isEmpty {
                    Section {
                        ForEach(upcoming, id: \.entryID) { (entry: QueueEntry) in
                            Button {
                                player.jump(toEntry: entry.entryID)
                            } label: {
                                QueueRow(row: player.row(for: entry), playing: false)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(theme.background)
                            .accessibilityHint(Text("Riproduci da qui"))
                        }
                        .onMove { (offsets: IndexSet, destination: Int) in
                            player.moveUpcoming(fromOffsets: offsets, toOffset: destination)
                        }
                        .onDelete { (offsets: IndexSet) in
                            let ids: Set<UInt64> = Set(offsets.map { (i: Int) -> UInt64 in upcoming[i].entryID })
                            player.remove(entryIDs: ids)
                        }
                    } header: {
                        Text("Prossimi")
                            .secondaryText()
                    } footer: {
                        let more: Int = player.queue.upNext.count - upcoming.count
                        if more > 0 {
                            Text("e altri \(more) brani")
                                .secondaryText()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .overlay {
                if player.queue.isEmpty {
                    ContentUnavailableView("Coda vuota", systemImage: "list.bullet",
                                           description: Text("Tocca un brano della libreria per riprodurlo."))
                }
            }
            .navigationTitle("Coda")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
            .task(id: player.queueRevision) {
                var visible: [QueueEntry] = Array(player.queue.upNext.prefix(Self.shownLimit))
                if let current: QueueEntry = player.queue.current { visible.insert(current, at: 0) }
                await player.loadRows(for: visible)
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("queue.sheet")
    }
}

/// One queue row: title and artist, or a placeholder while the row is read.
private struct QueueRow: View {
    let row: TrackRow?
    let playing: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnail(file: row?.coverFile, points: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(row?.title ?? "…")
                    .font(.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                if let artist: String = row?.artist {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let row: TrackRow = row { LyricsMark(trackID: row.id) }
            if playing {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

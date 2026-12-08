import Foundation
import SonanceData

/// The play bridge of slice 4.4 (ADR 0032 #6), replaced by the Phase 5 queue: a tap on a track plays the visible
/// list from that track; "Riproduci in shuffle" plays random tracks. At most `windowSize` files are handed to the
/// engine (the decoder opens them lazily, but the list is copied).
@MainActor
final class LibraryPlayback {
    static let shared: LibraryPlayback = LibraryPlayback()
    static let windowSize: Int = 500

    private var player: SpikePlayer? = nil
    private var layout: LibraryLayout? = nil

    private init() {}

    /// Called once at launch with the app's player.
    func attach(_ player: SpikePlayer) {
        self.player = player
        layout = try? LibraryLayout.standard()
    }

    /// Plays `rows` from `index` (demo rows have no file: nothing happens). Returns false when nothing plays.
    @discardableResult
    func play(_ rows: [TrackRow], startAt index: Int) -> Bool {
        guard let player: SpikePlayer = player, let layout: LibraryLayout = layout, rows.indices.contains(index)
        else { return false }
        // A window of the list around the tapped row: from it to the end, at most `windowSize` rows.
        let end: Int = min(rows.count, index + LibraryPlayback.windowSize)
        let window: ArraySlice<TrackRow> = rows[index..<end].filter { (row: TrackRow) -> Bool in
            !row.contentHash.isEmpty
        }[...]
        guard !window.isEmpty else { return false }
        let urls: [URL] = window.map { (row: TrackRow) -> URL in
            layout.audioURL(contentHash: row.contentHash, fileExtension: row.fileExtension)
        }
        let titles: [(title: String, artist: String?)] = window.map { (row: TrackRow) -> (title: String, artist: String?) in
            (title: row.title, artist: row.artist)
        }
        return player.playLibrary(urls, titles: titles, startIndex: 0)
    }

    /// "Riproduci in shuffle": up to `windowSize` random tracks of the library.
    @discardableResult
    func shuffleAll() async -> Bool {
        guard let store: LibraryStore = LibraryHost.shared.store,
            let records: [TrackRecord] = try? await store.randomTracks(limit: LibraryPlayback.windowSize)
        else { return false }
        let rows: [TrackRow] = records.map { (record: TrackRecord) -> TrackRow in TrackRow(record) }
        return play(rows, startAt: 0)
    }
}

import Foundation
import SonanceData

/// The play bridge of slice 4.4 (ADR 0032 #6), replaced by the Phase 5 queue: a tap on a track plays the visible
/// list from that track; "Riproduci in shuffle" plays random tracks. Only `windowSize` files are handed to the
/// engine: `PlaybackEngine.load` opens every file on the main actor before playing, so the window stays small, and
/// files that are missing on disk are left out (one bad file must not stop the rest).
@MainActor
final class LibraryPlayback {
    static let shared: LibraryPlayback = LibraryPlayback()
    static let windowSize: Int = 12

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
        var urls: [URL] = []
        var titles: [(title: String, artist: String?)] = []
        for row: TrackRow in rows[index..<end] where !row.contentHash.isEmpty {
            let url: URL = layout.audioURL(contentHash: row.contentHash, fileExtension: row.fileExtension)
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { continue }
            urls.append(url)
            titles.append((title: row.title, artist: row.artist))
        }
        guard !urls.isEmpty else { return false }
        if player.playLibrary(urls, titles: titles, startIndex: 0) { return true }
        // A file of the window could not be opened: the first track alone.
        if urls.count > 1 {
            return player.playLibrary([urls[0]], titles: [titles[0]], startIndex: 0)
        }
        return false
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

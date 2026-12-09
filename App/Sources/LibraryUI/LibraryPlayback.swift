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
        layout = LibraryLayout.current
    }

    /// The rows handed to the engine: from the tapped row to the end, at most `windowSize`, leaving out rows without
    /// a stored file (empty hash) and rows whose file `fileExists` says is gone. Pure: the caller checks the disk.
    static func windowRows(_ rows: [TrackRow], startAt index: Int, fileExists: (TrackRow) -> Bool) -> [TrackRow] {
        guard rows.indices.contains(index) else { return [] }
        let end: Int = min(rows.count, index + windowSize)
        var window: [TrackRow] = []
        for row: TrackRow in rows[index..<end] where !row.contentHash.isEmpty && fileExists(row) {
            window.append(row)
        }
        return window
    }

    /// Plays `rows` from `index` (demo rows have no file: nothing happens). Returns false when nothing plays.
    @discardableResult
    func play(_ rows: [TrackRow], startAt index: Int) -> Bool {
        if layout == nil { layout = LibraryLayout.current }  // a failed resolve at launch is retried here
        guard let player: SpikePlayer = player, let layout: LibraryLayout = layout, rows.indices.contains(index)
        else { return false }
        let window: [TrackRow] = LibraryPlayback.windowRows(rows, startAt: index) { (row: TrackRow) -> Bool in
            let url: URL = layout.audioURL(contentHash: row.contentHash, fileExtension: row.fileExtension)
            return FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        }
        let urls: [URL] = window.map { (row: TrackRow) -> URL in
            layout.audioURL(contentHash: row.contentHash, fileExtension: row.fileExtension)
        }
        let titles: [(title: String, artist: String?)] = window.map { (row: TrackRow) -> (title: String, artist: String?) in
            (title: row.title, artist: row.artist)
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

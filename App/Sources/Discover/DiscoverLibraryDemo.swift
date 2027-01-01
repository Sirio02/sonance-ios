import Foundation
import SonanceCore

/// "Aggiungi" in the demo: nothing real is read or written. The rows are those of the demo library, so with it they play.
extension DiscoverLibrary {
    private static var demoOwned: [String: [String: TrackRow]] = [:]

    /// `-discover.demoMetered 1`: as on a cellular network.
    static var demoIsMetered: Bool { return UserDefaults.standard.bool(forKey: "discover.demoMetered") }

    static let demo: DiscoverLibrary = DiscoverLibrary(
        owned: { (record: DiscoverRecord) async -> [String: TrackRow]? in demoOwned[record.summary.id] ?? [:] },
        savePicture: { (_: DiscoverRecord, _: URL) async -> Bool in true },
        importRecord: { (kept: KeptRecord, folder: URL) async -> Set<Int> in
            try? await Task.sleep(for: .milliseconds(600))
            var rows: [TrackRow] = LibraryDemo.albumTiles().flatMap { (tile: AlbumTile) -> [TrackRow] in
                LibraryDemo.tracks(albumID: tile.id)
            }
            if rows.isEmpty {
                rows = kept.record.tracks.map { (track: DiscoverTrack) -> TrackRow in
                    TrackRow(id: Int64(9_000 + track.number), title: track.title, artist: track.artist, sortKey: "")
                }
            }
            var owned: [String: TrackRow] = demoOwned[kept.record.summary.id] ?? [:]
            for place: Int in kept.places where rows.indices.contains(place) {
                owned[kept.record.tracks[place].fileName] = rows[place]
            }
            demoOwned[kept.record.summary.id] = owned
            try? FileManager.default.removeItem(at: folder)
            return []
        })
}

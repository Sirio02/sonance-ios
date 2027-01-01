import Foundation
import SonanceCore

/// The playlists of the demo library (`-library.demo 1`), in memory: a UI test can create and change them. The invented
/// automatic lists stand for a listening history; «Preferiti» follows the likes of the session.
@MainActor
final class PlaylistDemo {
    struct Entry: Sendable, Equatable {
        let id: Int64
        var name: String
        var trackIDs: [Int64]
        var coverFile: String? = nil
    }

    static let shared: PlaylistDemo = PlaylistDemo(
        entries: LibraryDemo.mode == .full
            ? [
                Entry(id: 1, name: "Viaggio di notte", trackIDs: [5, 23, 44, 12, 37, 51, 9]),
                Entry(id: 2, name: "Domenica lenta", trackIDs: [31, 2, 18]),
            ] : [])

    /// Newest change first, as in the library.
    private(set) var entries: [Entry]
    private var lastID: Int64

    init(entries: [Entry]) {
        self.entries = entries
        lastID = entries.map { (entry: Entry) -> Int64 in entry.id }.max() ?? 0
    }

    private static let recentlyPlayed: [Int64] = [14, 3, 27, 52, 8, 41, 19, 33, 6, 22, 58, 11]
    private static let mostPlayed: [Int64] = [3, 14, 41, 27, 6, 33, 52, 19, 1, 60]
    private static let thisYear: [Int64] = [27, 33, 3, 41, 14, 19]

    // MARK: Reads

    func tile(_ entry: Entry) -> PlaylistTile {
        let rows: [TrackRow] = LibraryDemo.rows(ids: entry.trackIDs)
        return PlaylistTile(
            id: entry.id, name: entry.name, coverFile: entry.coverFile, trackCount: entry.trackIDs.count,
            durationMs: rows.reduce(0) { (sum: Int, row: TrackRow) -> Int in sum + (row.durationMs ?? 0) },
            collage: PlaylistCollage.covers(of: rows.map { (row: TrackRow) -> String? in row.coverFile }))
    }

    func entry(id: Int64) -> Entry? {
        return entries.first { (entry: Entry) -> Bool in entry.id == id }
    }

    func rows(of playlist: AutoPlaylist) -> [TrackRow] {
        switch playlist {
        case .recentlyPlayed: return LibraryDemo.rows(ids: PlaylistDemo.recentlyPlayed)
        case .mostPlayed: return LibraryDemo.rows(ids: PlaylistDemo.mostPlayed)
        case .thisYear: return LibraryDemo.rows(ids: PlaylistDemo.thisYear)
        case .favorites: return LibraryDemo.rows(ids: TrackRatings.shared.liked.sorted(by: >))
        case .favoriteArtists: return LibraryDemo.tracks(artistID: 2) + LibraryDemo.tracks(artistID: 1)
        case .recentlyAdded: return Array(LibraryDemo.rows(sort: .recent).prefix(50))
        case .neverPlayed:
            let played: Set<Int64> = Set(PlaylistDemo.recentlyPlayed + PlaylistDemo.mostPlayed + PlaylistDemo.thisYear)
            return LibraryDemo.rows(sort: .recent).filter { (row: TrackRow) -> Bool in !played.contains(row.id) }
        }
    }

    // MARK: Edits

    func create(name: String, trackIDs: [Int64], coverFile: String? = nil) -> Entry {
        lastID += 1
        let entry: Entry = Entry(id: lastID, name: name, trackIDs: trackIDs, coverFile: coverFile)
        entries.insert(entry, at: 0)
        return entry
    }

    func delete(id: Int64) {
        entries.removeAll { (entry: Entry) -> Bool in entry.id == id }
    }

    /// False when the playlist is gone.
    @discardableResult
    func change(id: Int64, _ edit: (inout Entry) -> Void) -> Bool {
        guard let index: Int = entries.firstIndex(where: { (entry: Entry) -> Bool in entry.id == id })
        else { return false }
        var entry: Entry = entries.remove(at: index)
        edit(&entry)
        entries.insert(entry, at: 0)
        return true
    }

    /// How many were new; nil when the playlist is gone.
    func add(_ trackIDs: [Int64], to id: Int64) -> Int? {
        guard let entry: Entry = entry(id: id) else { return nil }
        let new: [Int64] = trackIDs.filter { (track: Int64) -> Bool in !entry.trackIDs.contains(track) }
        if !new.isEmpty { change(id: id) { (entry: inout Entry) in entry.trackIDs += new } }
        return new.count
    }
}

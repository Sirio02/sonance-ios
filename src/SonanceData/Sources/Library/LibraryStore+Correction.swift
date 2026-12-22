import Foundation
import SonanceCore

/// What the user typed about one track ("Modifica dati", slice 6.6, ADR 0047).
public struct TrackCorrection: Sendable, Equatable {
    public var title: String
    public var version: String?
    /// In display order: the first is the main artist. Empty names are dropped.
    public var artists: [String]
    /// Nil or empty: the track is on no album.
    public var album: String?

    public init(title: String, version: String? = nil, artists: [String], album: String? = nil) {
        self.title = title
        self.version = version
        self.artists = artists
        self.album = album
    }
}

extension LibraryStore {
    /// Replaces the title, version, credits and album of any track with what the user typed, in one transaction, and marks
    /// it as confirmed by hand. The other tracks keep theirs, with one exception: another spelling of a name the track
    /// already had ("mina" to "Mina") is the same artist or album in the library, so it changes for all.
    ///
    /// The album follows the track when nothing else is on it: its cover stays, and so does its year. The MusicBrainz
    /// recording is forgotten when title, version or main artist changed. Throws `LibraryError.notFound` for an unknown
    /// track, `LibraryError.emptyMetadata` without a title or an artist; nothing is written then.
    @discardableResult
    public func correctTrack(trackID: Int64, _ typed: TrackCorrection) throws -> TrackRecord {
        guard let old: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        let title: String = typed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let credits: [ArtistCredit] = LibraryStore.credits(named: typed.artists, before: old.artists)
        let clean: [CleanCredit] = LibraryStore.cleanCredits(credits)
        guard !SearchKey.make(title).isEmpty, let main: CleanCredit = clean.first else { throw LibraryError.emptyMetadata }
        let now: Int64 = clock()
        let sameMain: Bool = main.key == old.artistKey
        let sameSong: Bool = sameMain && SearchKey.make(title) == old.titleKey
            && SearchKey.make(typed.version ?? "") == SearchKey.make(old.version ?? "")
        try connection.transaction { () throws -> Void in
            let before: Neighbours = try self.neighbours(ofTrack: trackID)
            guard before.exists else { throw LibraryError.notFound }
            let move: AlbumMove = try self.albumMove(to: typed.album, from: before.albumID, old: old, sameMain: sameMain)
            try self.writeMatch(
                AppliedMatch(
                    title: title, version: typed.version, artists: credits, albumTitle: move.ref?.title,
                    albumArtist: move.ref?.artist, recordingMBID: sameSong ? old.recordingMBID : nil),
                trackID: trackID, currentAlbumID: before.albumID, now: now)
            if move.leaves { _ = try self.run("UPDATE track SET album_id = NULL WHERE id = ?", [.integer(trackID)]) }
            if move.carriesCover, let oldAlbum: Int64 = before.albumID {
                try self.carryCover(from: oldAlbum, toAlbumOf: trackID)
            }
            _ = try self.run(
                """
                UPDATE track SET rec_state = 'user_confirmed', rec_score = NULL, rec_source = NULL, rec_reason = NULL,
                    rec_next_at = NULL, confirmed_by = ?, updated_at = ?
                WHERE id = ?
                """,
                [.text(RecognitionConfirmation.typed.rawValue), .integer(now), .integer(trackID)])
            _ = try self.run("DELETE FROM recognition_candidate WHERE track_id = ?", [.integer(trackID)])
            for artist: TrackArtist in old.artists {
                let key: String = SearchKey.make(artist.name)
                if let same: CleanCredit = clean.first(where: { (credit: CleanCredit) -> Bool in credit.key == key }) {
                    try self.respell(artist: artist, as: same.name)
                }
            }
            if move.keeps, let albumID: Int64 = before.albumID, let name: String = LibraryStore.nonEmpty(typed.album) {
                try self.respell(albumID: albumID, as: name)
            }
            try self.refreshSearchRow(trackID: trackID)
            try self.removeOrphans(before, renamedOn: trackID)
        }
        guard let record: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        return record
    }

    // MARK: - Pieces

    /// The first name is the main artist; the others keep the role they had, and a new one is a guest.
    private static func credits(named names: [String], before: [TrackArtist]) -> [ArtistCredit] {
        var credits: [ArtistCredit] = []
        for name: String in names where !SearchKey.make(name).isEmpty {
            let key: String = SearchKey.make(name)
            let known: TrackArtist? = before.first { (artist: TrackArtist) -> Bool in SearchKey.make(artist.name) == key }
            credits.append(ArtistCredit(name: name, role: credits.isEmpty ? .primary : (known?.role ?? .featured)))
        }
        return credits
    }

    private struct AlbumMove {
        /// The album to find or create; nil: none.
        var ref: AlbumRef? = nil
        /// The track stays on its album.
        var keeps: Bool = false
        /// The track is on no album any more.
        var leaves: Bool = false
        /// The old album goes away with this change, so its cover follows.
        var carriesCover: Bool = false
    }

    private func albumMove(to typed: String?, from albumID: Int64?, old: TrackRecord, sameMain: Bool) throws -> AlbumMove {
        guard let title: String = LibraryStore.nonEmpty(typed), !SearchKey.make(title).isEmpty else {
            return AlbumMove(leaves: true)
        }
        guard let albumID: Int64 = albumID, let album: AlbumRecord = try self.album(id: albumID) else {
            return AlbumMove(ref: AlbumRef(title: title))
        }
        let isAlone: Bool = try query(
            "SELECT count(*) FROM track WHERE album_id = ?", [.integer(albumID)]
        ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }.first == 1
        if SearchKey.make(title) == SearchKey.make(album.title) {
            // A single by the wrong artist: its album was by the wrong artist too, who would stay in the library for it.
            let isByMain: Bool = SearchKey.make(album.albumArtistName ?? "") == old.artistKey
            if isAlone && !sameMain && isByMain { return AlbumMove(ref: AlbumRef(title: title), carriesCover: true) }
            return AlbumMove(keeps: true)
        }
        // The same artist: still the album artist it had ("Various Artists" of a compilation).
        let artist: String? = sameMain ? album.albumArtistName : nil
        return AlbumMove(ref: AlbumRef(title: title, artist: artist), carriesCover: isAlone && sameMain)
    }

    /// Never over a cover the new album already has.
    private func carryCover(from oldAlbum: Int64, toAlbumOf trackID: Int64) throws {
        _ = try run(
            """
            UPDATE album SET (cover_file, palette) = (SELECT cover_file, palette FROM album WHERE id = ?)
            WHERE id = (SELECT album_id FROM track WHERE id = ?) AND id <> ? AND cover_file IS NULL
            """,
            [.integer(oldAlbum), .integer(trackID), .integer(oldAlbum)])
        _ = try run(
            """
            UPDATE album SET year = (SELECT year FROM album WHERE id = ?)
            WHERE id = (SELECT album_id FROM track WHERE id = ?) AND year IS NULL
            """,
            [.integer(oldAlbum), .integer(trackID)])
    }

    /// The key is the same: only what is shown changes, and the search text of the tracks that hold it.
    private func respell(artist: TrackArtist, as name: String) throws {
        if artist.name == name { return }
        _ = try run("UPDATE artist SET name = ? WHERE id = ?", [.text(name), .integer(artist.artistID)])
        try refreshSearchRows("SELECT DISTINCT track_id FROM track_artist WHERE artist_id = ?", artist.artistID)
    }

    private func respell(albumID: Int64, as title: String) throws {
        let changed: Int = try run(
            "UPDATE album SET title = ? WHERE id = ? AND title <> ?", [.text(title), .integer(albumID), .text(title)])
        if changed > 0 { try refreshSearchRows("SELECT id FROM track WHERE album_id = ?", albumID) }
    }

    private func refreshSearchRows(_ sql: String, _ id: Int64) throws {
        let tracks: [Int64] = try query(sql, [.integer(id)]) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
        for track: Int64 in tracks { try refreshSearchRow(trackID: track) }
    }
}

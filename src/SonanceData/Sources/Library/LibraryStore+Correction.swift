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

    public init(_ track: TrackRecord) {
        self.init(
            title: track.title, version: track.version,
            artists: track.artists.map { (artist: TrackArtist) -> String in artist.name }, album: track.albumTitle)
    }

    /// A field the user left as it was (`opened`) takes what the track holds now: recognition may have written to it
    /// while the form was open.
    func over(_ now: TrackCorrection, opened: TrackCorrection) -> TrackCorrection {
        return TrackCorrection(
            title: title == opened.title ? now.title : title,
            version: (version ?? "") == (opened.version ?? "") ? now.version : version,
            artists: artists == opened.artists ? now.artists : artists,
            album: (album ?? "") == (opened.album ?? "") ? now.album : album)
    }
}

extension LibraryStore {
    /// Replaces the title, version, credits and album of any track with what the user typed, in one transaction, and marks
    /// it as confirmed by hand. The other tracks keep theirs, with one exception: another spelling of a name the track
    /// already had ("mina" to "Mina") is the same artist or album in the library, so it changes for all.
    ///
    /// The album follows the track when nothing else is on it: its cover stays, and so does its year. The MusicBrainz
    /// recording and the lyrics are forgotten when it is another song now. `opened`: what the form showed at first. Throws `LibraryError.notFound` for an unknown
    /// track, `LibraryError.emptyMetadata` without a title or an artist; nothing is written then.
    @discardableResult
    public func correctTrack(
        trackID: Int64, _ wanted: TrackCorrection, opened: TrackCorrection? = nil
    ) throws -> TrackRecord {
        guard let old: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        let typed: TrackCorrection = opened.map { (first: TrackCorrection) -> TrackCorrection in
            wanted.over(TrackCorrection(old), opened: first)
        } ?? wanted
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
                if move.takesOthers {
                    _ = try self.run(
                        "UPDATE track SET album_id = (SELECT album_id FROM track WHERE id = ?) WHERE album_id = ?",
                        [.integer(trackID), .integer(oldAlbum)])
                }
            }
            if !sameSong {
                try self.forgetLyrics(
                    trackID: trackID, unlessOf: LyricsSong.key(title: title, version: typed.version, artist: main.name))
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
        /// The other tracks of the old album come along.
        var takesOthers: Bool = false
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
            // The album was by the wrong artist too, who would stay in the library for it once no track there is theirs.
            let isByMain: Bool = SearchKey.make(album.albumArtistName ?? "") == old.artistKey
            guard !sameMain, isByMain, let artistID: Int64 = album.albumArtistID else { return AlbumMove(keeps: true) }
            let theirs: Int64? = try query(
                """
                SELECT count(*) FROM track t JOIN track_artist ta ON ta.track_id = t.id
                WHERE t.album_id = ? AND t.id <> ? AND ta.artist_id = ?
                """,
                [.integer(albumID), .integer(old.id), .integer(artistID)]
            ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }.first
            if theirs != 0 { return AlbumMove(keeps: true) }
            return AlbumMove(ref: AlbumRef(title: title), carriesCover: true, takesOthers: true)
        }
        // The same artist: still the album artist it had ("Various Artists" of a compilation).
        let artist: String? = sameMain ? album.albumArtistName : nil
        return AlbumMove(ref: AlbumRef(title: title, artist: artist), carriesCover: isAlone && sameMain)
    }

    /// Only to an album made for this track: one the library already had keeps its own look.
    private func carryCover(from oldAlbum: Int64, toAlbumOf trackID: Int64) throws {
        let others: Int64? = try query(
            "SELECT count(*) FROM track WHERE id <> ? AND album_id = (SELECT album_id FROM track WHERE id = ?)",
            [.integer(trackID), .integer(trackID)]
        ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }.first
        guard others == 0 else { return }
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

    /// A text found for another song, or for nobody knows which (before migration 12), goes with the wrong title.
    private func forgetLyrics(trackID: Int64, unlessOf song: String) throws {
        guard let known: TrackLyricsRecord = try lyrics(trackID: trackID) else { return }
        if known.song != nil && LyricsSong.isSame(known.song, song) { return }
        _ = try run("DELETE FROM track_lyrics WHERE track_id = ?", [.integer(trackID)])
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

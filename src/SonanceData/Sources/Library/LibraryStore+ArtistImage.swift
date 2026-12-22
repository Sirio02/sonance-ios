import Foundation
import SonanceCore

/// The last answer about an artist's photo (`artist_image`).
public struct ArtistImageRecord: Sendable, Equatable {
    /// The MusicBrainz artist; nil when nobody could be identified.
    public let artistMBID: String?
    /// File name in Library/Artists; nil without a photo.
    public let fileName: String?
    public let author: String?
    public let license: String?
    public let pageURL: String?
    /// When the question was asked, ms.
    public let askedAt: Int64

    public init(
        artistMBID: String?, fileName: String? = nil, author: String? = nil, license: String? = nil,
        pageURL: String? = nil, askedAt: Int64
    ) {
        self.artistMBID = artistMBID
        self.fileName = fileName
        self.author = author
        self.license = license
        self.pageURL = pageURL
        self.askedAt = askedAt
    }
}

/// What identifies an artist of the library in MusicBrainz: recognized recordings and albums of theirs.
public struct ArtistEvidence: Sendable, Equatable {
    /// Recording IDs, those where the artist is credited alone first.
    public let recordings: [String]
    public let releaseGroups: [String]
    /// When the newest of the artist's recognized tracks changed; nil when there is no evidence.
    public let changedAt: Int64?

    public init(recordings: [String], releaseGroups: [String], changedAt: Int64?) {
        self.recordings = recordings
        self.releaseGroups = releaseGroups
        self.changedAt = changedAt
    }
}

/// Counts for the Diagnostics report.
public struct ArtistImageCounts: Sendable, Equatable {
    public let asked: Int
    public let found: Int
    public let unidentified: Int

    public init(asked: Int, found: Int, unidentified: Int) {
        self.asked = asked
        self.found = found
        self.unidentified = unidentified
    }
}

extension LibraryStore {
    // MARK: - Artist photos (slice 6.2, ADR 0045)

    public func artistImage(artistID: Int64) throws -> ArtistImageRecord? {
        return try query(
            "SELECT artist_mbid, file_name, author, license, page_url, asked_at FROM artist_image WHERE artist_id = ?",
            [.integer(artistID)]
        ) { (row: SQLiteStatement) -> ArtistImageRecord in
            var reader: RowReader = RowReader(statement: row)
            let mbid: String? = reader.optionalText()
            let fileName: String? = reader.optionalText()
            let author: String? = reader.optionalText()
            let license: String? = reader.optionalText()
            let pageURL: String? = reader.optionalText()
            return ArtistImageRecord(
                artistMBID: mbid, fileName: fileName, author: author, license: license, pageURL: pageURL,
                askedAt: reader.integer())
        }.first
    }

    /// At most `limit` recordings and albums, for `ArtistImageProvider.lookup`.
    public func artistEvidence(artistID: Int64, limit: Int) throws -> ArtistEvidence {
        let size: Int64 = Int64(LibraryStore.clamp(limit, 1, 20))
        let recordings: [String] = try query(
            """
            SELECT t.recording_mbid FROM track_artist ta JOIN track t ON t.id = ta.track_id
            WHERE ta.artist_id = ? AND t.recording_mbid IS NOT NULL
            GROUP BY t.recording_mbid
            ORDER BY min((SELECT count(*) FROM track_artist o WHERE o.track_id = t.id)), min(t.id) LIMIT ?
            """,
            [.integer(artistID), .integer(size)]
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
        let groups: [String] = try query(
            "SELECT mbid FROM album WHERE album_artist_id = ? AND mbid IS NOT NULL ORDER BY id LIMIT ?",
            [.integer(artistID), .integer(size)]
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
        let changed: [Int64?] = try query(
            """
            SELECT max(changed) FROM (
                SELECT max(t.updated_at) AS changed FROM track_artist ta JOIN track t ON t.id = ta.track_id
                WHERE ta.artist_id = ? AND t.recording_mbid IS NOT NULL
                UNION ALL
                SELECT max(t.updated_at) FROM album al JOIN track t ON t.album_id = al.id
                WHERE al.album_artist_id = ? AND al.mbid IS NOT NULL
            )
            """,
            [.integer(artistID), .integer(artistID)]
        ) { (row: SQLiteStatement) -> Int64? in
            var reader: RowReader = RowReader(statement: row)
            return reader.optionalInteger()
        }
        return ArtistEvidence(recordings: recordings, releaseGroups: groups, changedAt: changed.first ?? nil)
    }

    /// Stores an answer in place of the old one. With `keepingPhoto` a miss only moves the date of a photo that is
    /// already there: the sources lose links at times. False when the artist is gone.
    @discardableResult
    public func storeArtistImage(
        artistID: Int64, _ record: ArtistImageRecord, keepingPhoto: Bool = true
    ) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            if try self.artist(id: artistID) == nil { return false }
            if record.fileName == nil && keepingPhoto {
                let kept: Int = try self.run(
                    "UPDATE artist_image SET asked_at = ? WHERE artist_id = ? AND file_name IS NOT NULL",
                    [.integer(record.askedAt), .integer(artistID)])
                if kept > 0 { return true }
            }
            _ = try self.run(
                """
                INSERT OR REPLACE INTO artist_image
                    (artist_id, artist_mbid, file_name, author, license, page_url, asked_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    .integer(artistID), .optionalText(record.artistMBID), .optionalText(record.fileName),
                    .optionalText(record.author), .optionalText(record.license), .optionalText(record.pageURL),
                    .integer(record.askedAt),
                ]
            )
            return true
        }
    }

    /// The photo files in use: every other file of Library/Artists can go.
    public func artistImageFiles() throws -> Set<String> {
        return Set(
            try query("SELECT file_name FROM artist_image WHERE file_name IS NOT NULL") { (row: SQLiteStatement) -> String in
                var reader: RowReader = RowReader(statement: row)
                return reader.text()
            })
    }

    public func artistImageCounts() throws -> ArtistImageCounts {
        return try query("SELECT count(*), count(file_name), count(*) - count(artist_mbid) FROM artist_image") {
            (row: SQLiteStatement) -> ArtistImageCounts in
            var reader: RowReader = RowReader(statement: row)
            let asked: Int = Int(clamping: reader.integer())
            let found: Int = Int(clamping: reader.integer())
            return ArtistImageCounts(asked: asked, found: found, unidentified: Int(clamping: reader.integer()))
        }.first ?? ArtistImageCounts(asked: 0, found: 0, unidentified: 0)
    }
}

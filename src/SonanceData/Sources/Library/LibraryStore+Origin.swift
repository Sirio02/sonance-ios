import Foundation
import SonanceCore

/// Where a track added from "Scopri" comes from (slice 8.3, ADR 0053): what a Creative Commons licence asks to keep next to
/// the music. Local only, never logged.
public struct TrackOrigin: Sendable, Equatable {
    /// The item on the Internet Archive.
    public var itemID: String
    /// Path inside the item.
    public var fileName: String
    /// The artist of the record, as shown on its page.
    public var author: String
    public var licenseURL: String

    public init(itemID: String, fileName: String, author: String, licenseURL: String) {
        self.itemID = itemID
        self.fileName = fileName
        self.author = author
        self.licenseURL = licenseURL
    }
}

/// A record that gave tracks to an album.
public struct AlbumOrigin: Sendable, Equatable {
    public let itemID: String
    public let author: String
    public let licenseURL: String
    public let trackCount: Int
}

extension LibraryStore {
    // MARK: - Origin (migration 16, ADR 0053)

    /// The first record the track was added from, nil for a track that does not come from "Scopri".
    public func origin(trackID: Int64) throws -> TrackOrigin? {
        return try query(
            """
            SELECT item_id, file_name, author, license_url FROM track_origin
            WHERE track_id = ? ORDER BY added_at, item_id, file_name LIMIT 1
            """,
            [.integer(trackID)]
        ) { (row: SQLiteStatement) -> TrackOrigin in
            var reader: RowReader = RowReader(statement: row)
            let itemID: String = reader.text()
            let fileName: String = reader.text()
            let author: String = reader.text()
            let licenseURL: String = reader.text()
            return TrackOrigin(itemID: itemID, fileName: fileName, author: author, licenseURL: licenseURL)
        }.first
    }

    /// The records the tracks of an album come from, the one with most tracks first; empty for an album of the user's own.
    public func origins(albumID: Int64) throws -> [AlbumOrigin] {
        return try query(
            """
            SELECT o.item_id, o.author, o.license_url, count(DISTINCT o.track_id) AS tracks
            FROM track t JOIN track_origin o ON o.track_id = t.id
            WHERE t.album_id = ?
            GROUP BY o.item_id, o.author, o.license_url ORDER BY tracks DESC, o.item_id
            """,
            [.integer(albumID)]
        ) { (row: SQLiteStatement) -> AlbumOrigin in
            var reader: RowReader = RowReader(statement: row)
            let itemID: String = reader.text()
            let author: String = reader.text()
            let licenseURL: String = reader.text()
            let count: Int64 = reader.integer()
            return AlbumOrigin(itemID: itemID, author: author, licenseURL: licenseURL, trackCount: Int(clamping: count))
        }
    }

    /// The tracks of a record that are in the library: file name in the item to track ID.
    public func ownedTracks(itemID: String) throws -> [String: Int64] {
        let rows: [(String, Int64)] = try query(
            "SELECT file_name, track_id FROM track_origin WHERE item_id = ? ORDER BY track_id", [.text(itemID)]
        ) { (row: SQLiteStatement) -> (String, Int64) in
            return (row.columnText(at: 0) ?? "", row.columnInt64(at: 1))
        }
        return Dictionary(rows, uniquingKeysWith: { (first: Int64, _: Int64) -> Int64 in first })
    }

    /// The file is a track the library already had: the track stays as it is and only learns where the file is from.
    /// Throws `LibraryError.notFound` for an unknown track.
    public func addOrigin(trackID: Int64, _ origin: TrackOrigin) throws {
        try connection.transaction { () throws -> Void in
            guard try self.loadTrack(id: trackID) != nil else { throw LibraryError.notFound }
            try self.writeOrigin(trackID: trackID, origin, now: self.clock())
        }
    }

    /// Inside a transaction.
    func writeOrigin(trackID: Int64, _ origin: TrackOrigin, now: Int64) throws {
        _ = try run(
            """
            INSERT INTO track_origin (track_id, item_id, file_name, author, license_url, added_at)
            VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING
            """,
            [
                .integer(trackID), .text(origin.itemID), .text(origin.fileName), .text(origin.author),
                .text(origin.licenseURL), .integer(now),
            ]
        )
    }
}

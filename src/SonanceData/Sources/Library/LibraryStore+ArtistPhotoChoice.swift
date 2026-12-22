import Foundation
import SonanceCore

/// What the user decided about an artist's photo (`artist_photo_choice`, ADR 0045 #7). It wins over the automatic one.
public enum ArtistPhotoChoice: Sendable, Equatable {
    /// A picture of the user's: file name in Library/Covers.
    case own(fileName: String)
    /// No photo, even when Wikimedia has one.
    case hidden
}

extension LibraryStore {
    /// Nil: the automatic photo.
    public func artistPhotoChoice(artistID: Int64) throws -> ArtistPhotoChoice? {
        return try query("SELECT file_name FROM artist_photo_choice WHERE artist_id = ?", [.integer(artistID)]) {
            (row: SQLiteStatement) -> ArtistPhotoChoice in
            var reader: RowReader = RowReader(statement: row)
            guard let fileName: String = reader.optionalText() else { return .hidden }
            return .own(fileName: fileName)
        }.first
    }

    /// Stores the choice in place of the old one; nil goes back to the automatic photo, whose answer was kept. False when
    /// the artist is gone.
    @discardableResult
    public func setArtistPhotoChoice(artistID: Int64, _ choice: ArtistPhotoChoice?, at time: Int64) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            if try self.artist(id: artistID) == nil { return false }
            guard let choice: ArtistPhotoChoice = choice else {
                _ = try self.run("DELETE FROM artist_photo_choice WHERE artist_id = ?", [.integer(artistID)])
                return true
            }
            var fileName: String? = nil
            if case .own(let name) = choice { fileName = name }
            _ = try self.run(
                "INSERT OR REPLACE INTO artist_photo_choice (artist_id, file_name, chosen_at) VALUES (?, ?, ?)",
                [.integer(artistID), .optionalText(fileName), .integer(time)])
            return true
        }
    }

    /// Before an artist nothing uses any more is deleted: its photo choice passes to the artist in use that has the
    /// same name spelled another way (recognition turned "Beatles" into "The Beatles"), if that one has no choice. First
    /// those of `trackID`, then the whole library: an earlier correction may have made it.
    func carryPhotoChoice(ofArtist artistID: Int64, toTrack trackID: Int64) throws {
        let names: [String] = try query(
            """
            SELECT a.name FROM artist a JOIN artist_photo_choice p ON p.artist_id = a.id WHERE a.id = ?
            AND NOT EXISTS (SELECT 1 FROM track_artist WHERE artist_id = a.id)
            AND NOT EXISTS (SELECT 1 FROM album WHERE album_artist_id = a.id)
            """,
            [.integer(artistID)]
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
        guard let name: String = names.first else { return }
        let heirs: [(id: Int64, name: String)] = try query(
            """
            SELECT a.id, a.name FROM artist a WHERE a.id <> ?
            AND NOT EXISTS (SELECT 1 FROM artist_photo_choice p WHERE p.artist_id = a.id)
            AND (EXISTS (SELECT 1 FROM track_artist WHERE artist_id = a.id)
                OR EXISTS (SELECT 1 FROM album WHERE album_artist_id = a.id))
            ORDER BY EXISTS (SELECT 1 FROM track_artist WHERE artist_id = a.id AND track_id = ?) DESC, a.id
            """,
            [.integer(artistID), .integer(trackID)]
        ) { (row: SQLiteStatement) -> (id: Int64, name: String) in
            var reader: RowReader = RowReader(statement: row)
            let id: Int64 = reader.integer()
            return (id: id, name: reader.text())
        }
        guard let heir: (id: Int64, name: String) = heirs.first(where: { (candidate: (id: Int64, name: String)) -> Bool in
            ArtistImageRules.isSpelling(candidate.name, of: name)
        }) else { return }
        _ = try run(
            "UPDATE artist_photo_choice SET artist_id = ? WHERE artist_id = ?", [.integer(heir.id), .integer(artistID)])
    }

    /// Forgets the choices whose picture is gone (a phone restored from iCloud has the database, not the covers): the
    /// automatic photo comes back. Returns how many.
    @discardableResult
    public func dropOwnArtistPhotos(fileNames: [String]) throws -> Int {
        return try connection.transaction { () throws -> Int in
            var dropped: Int = 0
            for fileName: String in fileNames {
                dropped += try self.run("DELETE FROM artist_photo_choice WHERE file_name = ?", [.text(fileName)])
            }
            return dropped
        }
    }

    /// The user's pictures in use, sorted: in the backup, and never pruned from Library/Covers.
    public func ownArtistPhotoFiles() throws -> [String] {
        return try query(
            "SELECT DISTINCT file_name FROM artist_photo_choice WHERE file_name IS NOT NULL ORDER BY file_name"
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
    }
}

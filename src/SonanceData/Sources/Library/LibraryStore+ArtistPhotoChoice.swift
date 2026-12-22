import Foundation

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

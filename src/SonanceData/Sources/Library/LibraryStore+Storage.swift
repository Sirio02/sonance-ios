import Foundation

extension LibraryStore {
    // MARK: - Space on the phone (slice 7.5)

    /// "<content_hash>.<file_ext>" of every track: any other file in `Audio/` belongs to no track.
    public func audioFileNames() throws -> Set<String> {
        let names: [String] = try query("SELECT content_hash || '.' || file_ext FROM track") {
            (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
        return Set(names)
    }

    /// Asked again right before a file is deleted: an import may have taken it back meanwhile.
    public func hasAudioFile(named name: String) throws -> Bool {
        let hash: String = String(name.prefix { (character: Character) -> Bool in character != "." })
        return try trackID(contentHash: hash) != nil
    }

    /// Answers of the online sources kept to avoid asking twice.
    public func metadataCacheCount() throws -> Int {
        let counts: [Int] = try query("SELECT count(*) FROM metadata_cache") { (row: SQLiteStatement) -> Int in
            return Int(clamping: row.columnInt64(at: 0))
        }
        return counts.first ?? 0
    }

    /// Forgets them and gives the space back. Nothing the library shows is in there: a track to be recognized is asked
    /// again. Returns how many there were.
    @discardableResult
    public func clearMetadataCache() throws -> Int {
        let removed: Int = try run("DELETE FROM metadata_cache")
        // Without room for the rebuilt file it stays as large as it was, and the space is used again later.
        try? connection.execute("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")
        return removed
    }
}

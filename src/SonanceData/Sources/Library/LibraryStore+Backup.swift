import Foundation

/// A file the library refers to: its name inside `Audio/` ("<sha256>.<ext>") or `Covers/`, and the size the database
/// records. Names only, never a title or a path.
public struct LibraryFileRef: Sendable, Equatable {
    public let name: String
    public let byteSize: Int64

    public init(name: String, byteSize: Int64) {
        self.name = name
        self.byteSize = byteSize
    }
}

/// What `LibraryStore.snapshot(to:)` saw at the instant of the snapshot (ADR 0033 #1): the schema version of the
/// copy, the row counts and the files the copy refers to. Taken in the same actor turn as the copy, so it describes
/// exactly the snapshot. Counts and names only.
public struct LibrarySnapshotInfo: Sendable, Equatable {
    public let schemaVersion: Int
    public let trackCount: Int
    public let albumCount: Int
    public let artistCount: Int
    /// One entry per track: "<content_hash>.<file_ext>" with the size recorded at import, sorted by name.
    public let audioFiles: [LibraryFileRef]
    /// Files of `Covers/` in use, sorted, without duplicates: the albums' covers, the user's artist photos and the
    /// playlists' own covers.
    public let coverFiles: [String]

    public init(
        schemaVersion: Int,
        trackCount: Int,
        albumCount: Int,
        artistCount: Int,
        audioFiles: [LibraryFileRef],
        coverFiles: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.trackCount = trackCount
        self.albumCount = albumCount
        self.artistCount = artistCount
        self.audioFiles = audioFiles
        self.coverFiles = coverFiles
    }
}

extension LibraryStore {
    // MARK: - Snapshot (ADR 0033 #1)

    /// Writes a consistent copy of the whole database to `url` with `VACUUM INTO` (one read transaction: concurrent
    /// imports and recognition only wait their turn on this actor) and returns what the copy holds. The copy keeps
    /// `PRAGMA user_version`, so it migrates like any library when it is opened later.
    ///
    /// The target must not exist: `LibraryError.snapshotTargetExists` otherwise, so a live database or an earlier
    /// backup is never overwritten by mistake (the caller chooses a fresh name, or removes the file first). The
    /// parent folder must exist and be on a local volume: SQLite never writes straight to a file provider. A failed
    /// copy leaves no file behind.
    @discardableResult
    public func snapshot(to url: URL) throws -> LibrarySnapshotInfo {
        let path: String = url.path
        if FileManager.default.fileExists(atPath: path) { throw LibraryError.snapshotTargetExists }
        do {
            // Not cached: a one-off statement, and VACUUM cannot run while another statement of this connection
            // is still stepping (every cached statement is reset after use).
            let statement: SQLiteStatement = try connection.prepare("VACUUM INTO ?")
            try statement.bindText(path, at: 1)
            while try statement.step() {}
        } catch {
            try? FileManager.default.removeItem(atPath: path)
            throw error
        }
        return try currentBackupInfo()
    }

    /// The counts and referenced files of the live database (what a snapshot taken now would hold).
    func currentBackupInfo() throws -> LibrarySnapshotInfo {
        let version: Int = try connection.readUserVersion()
        let tracks: Int = try trackCount()
        let albumCounts: [Int] = try query("SELECT count(*) FROM album") { (row: SQLiteStatement) -> Int in
            return Int(clamping: row.columnInt64(at: 0))
        }
        let artistCounts: [Int] = try query("SELECT count(*) FROM artist") { (row: SQLiteStatement) -> Int in
            return Int(clamping: row.columnInt64(at: 0))
        }
        let audio: [LibraryFileRef] = try query(
            "SELECT content_hash, file_ext, byte_size FROM track ORDER BY content_hash, file_ext"
        ) { (row: SQLiteStatement) -> LibraryFileRef in
            var reader: RowReader = RowReader(statement: row)
            let hash: String = reader.text()
            let fileExtension: String = reader.text()
            let size: Int64 = reader.integer()
            return LibraryFileRef(name: hash + "." + fileExtension, byteSize: max(0, size))
        }
        let covers: [String] = try query(
            "SELECT DISTINCT cover_file FROM album WHERE cover_file IS NOT NULL ORDER BY cover_file"
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
        let own: [String] = try ownArtistPhotoFiles() + playlistCoverFiles()
        return LibrarySnapshotInfo(
            schemaVersion: version, trackCount: tracks, albumCount: albumCounts.first ?? 0,
            artistCount: artistCounts.first ?? 0, audioFiles: audio, coverFiles: Set(covers).union(own).sorted())
    }
}

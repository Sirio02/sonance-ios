import Foundation

/// Where the library lives on disk (ADR 0022 #1, ADR 0030 #3): `Application Support/Library/` with the database,
/// `Audio/<sha256>.<ext>` and `Staging/`. Audio and staging are excluded from the iCloud backup (ADR 0022 #2).
struct LibraryLayout: Sendable, Equatable {
    let root: URL

    init(root: URL) {
        self.root = root
    }

    /// The real library of the app.
    static func standard() throws -> LibraryLayout {
        let support: URL = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return LibraryLayout(root: support.appending(path: "Library", directoryHint: .isDirectory))
    }

    /// `standard()` for readers that only need the paths (nil when the system gives no Application Support folder
    /// right now). Resolved on every read, so a transient failure does not stick for the life of the process.
    static var current: LibraryLayout? { return try? LibraryLayout.standard() }

    var databaseURL: URL { return root.appending(path: "sonance.sqlite", directoryHint: .notDirectory) }
    var audioDirectory: URL { return root.appending(path: "Audio", directoryHint: .isDirectory) }
    var stagingDirectory: URL { return root.appending(path: "Staging", directoryHint: .isDirectory) }
    /// Album covers from Cover Art Archive (ADR 0031 #5) and the user's artist photos (ADR 0045 #7): out of the iCloud
    /// backup, in Sonance's.
    var coversDirectory: URL { return root.appending(path: "Covers", directoryHint: .isDirectory) }

    /// Records of "Scopri" on their way into the library (ADR 0053), a folder each: out of every backup.
    var discoverDirectory: URL { return root.appending(path: "Discover", directoryHint: .isDirectory) }

    /// Files of the mailbox on their way into the library (slice 10.6), a folder for each request: out of every backup.
    var mailboxDirectory: URL { return root.appending(path: "Mailbox", directoryHint: .isDirectory) }

    /// Artist photos from Wikimedia Commons (ADR 0045): a cache, excluded from every backup.
    var artistsDirectory: URL { return root.appending(path: "Artists", directoryHint: .isDirectory) }

    /// A restore staged from a backup, waiting for the next launch (ADR 0033 #3): `library.sqlite`, `Covers/`,
    /// `Audio/`, `settings.json`, `manifest.json`, and `ready` written last. Excluded from the iCloud backup.
    var restoreDirectory: URL { return root.appending(path: "Restore", directoryHint: .isDirectory) }
    /// Present only when the staging is complete: the apply step at launch ignores (and deletes) a `Restore/` without it.
    var restoreReadyURL: URL { return restoreDirectory.appending(path: "ready", directoryHint: .notDirectory) }

    func coverURL(fileName: String) -> URL {
        return coversDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    /// Deletes the files of `Covers/` no album points at any more (an album removed by a recognition merge or a
    /// track deletion). Returns the number deleted. Call off the main actor.
    @discardableResult
    func pruneCovers(keeping kept: Set<String>, now: Date = Date()) -> Int {
        return LibraryLayout.prune(coversDirectory, keeping: kept, now: now)
    }

    /// Where a picture of the library is: the automatic artist photos are told from the rest by their prefix.
    func pictureURL(fileName: String) -> URL {
        return fileName.hasPrefix(ArtistCatalog.filePrefix)
            ? artistImageURL(fileName: fileName) : coverURL(fileName: fileName)
    }

    func artistImageURL(fileName: String) -> URL {
        return artistsDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    /// Creates `Artists/` and excludes it from backup, like `prepareCoversDirectory`.
    func prepareArtistsDirectory() {
        try? FileManager.default.createDirectory(at: artistsDirectory, withIntermediateDirectories: true)
        LibraryLayout.excludeFromBackup(artistsDirectory)
    }

    /// Deletes the photos no artist points at any more.
    @discardableResult
    func pruneArtistImages(keeping kept: Set<String>, now: Date = Date()) -> Int {
        return LibraryLayout.prune(artistsDirectory, keeping: kept, now: now)
    }

    /// A file of the last hour stays: its row may be on the way.
    private static func prune(_ directory: URL, keeping kept: Set<String>, now: Date) -> Int {
        let manager: FileManager = FileManager.default
        let files: [URL] = (try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var removed: Int = 0
        for file: URL in files
        where !kept.contains(file.lastPathComponent) && !file.lastPathComponent.hasPrefix(".") {
            let written: Date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if now.timeIntervalSince(written) < 3_600 { continue }
            if (try? manager.removeItem(at: file)) != nil { removed += 1 }
        }
        return removed
    }

    /// Creates `Covers/` and excludes it from backup. Safe to call again; a failure only means no cover is saved.
    func prepareCoversDirectory() {
        try? FileManager.default.createDirectory(at: coversDirectory, withIntermediateDirectories: true)
        LibraryLayout.excludeFromBackup(coversDirectory)
    }

    /// The stored file of a track: the full SHA-256 of its bytes is the name.
    func audioURL(contentHash: String, fileExtension: String) -> URL {
        return audioDirectory.appending(path: "\(contentHash).\(fileExtension)", directoryHint: .notDirectory)
    }

    /// Creates `Audio/` and `Staging/` and excludes both from backup. Safe to call again.
    func prepareDirectories() throws {
        let manager: FileManager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try manager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        LibraryLayout.excludeFromBackup(audioDirectory)
        LibraryLayout.excludeFromBackup(stagingDirectory)
    }

    /// Deletes everything in `Staging/` (a copy that was interrupted by a kill or a lock). Returns the file count.
    @discardableResult
    func removeStagingLeftovers() -> Int {
        let manager: FileManager = FileManager.default
        let names: [String] = (try? manager.contentsOfDirectory(atPath: stagingDirectory.path(percentEncoded: false))) ?? []
        var removed: Int = 0
        for name: String in names {
            do {
                try manager.removeItem(at: stagingDirectory.appending(path: name, directoryHint: .notDirectory))
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }

    /// Sets `isExcludedFromBackup` on a file or directory that exists. False when the system refused.
    @discardableResult
    static func excludeFromBackup(_ url: URL) -> Bool {
        var target: URL = url
        var values: URLResourceValues = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try target.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    static func isExcludedFromBackup(_ url: URL) -> Bool {
        let values: URLResourceValues? = try? url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        return values?.isExcludedFromBackup ?? false
    }
}

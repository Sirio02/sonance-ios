import Foundation
import SonanceCore
import SonanceData

/// What an export needs to know (everything Sendable: the engine runs off the main actor).
struct BackupExportRequest: Sendable {
    /// A folder the user picked (security-scoped URL straight from the picker: the engine opens and closes the
    /// access itself).
    let destination: URL
    let includeAudio: Bool
    let appVersion: String
    let build: String
    let now: Date
}

/// Export, inspection and restore staging of a backup folder (ADR 0033 #1-#3). All entry points are `@concurrent`:
/// they run off the main actor, stop at the next chunk when the calling task is cancelled (`CancellationError`),
/// report progress through a sink and throw `BackupEngineError` (or `CancellationError`). Nothing here logs or
/// returns a title, a name of the user's music or a path.
enum BackupEngine {
    private struct FileJob {
        let name: String
        let source: URL
        let bytes: Int64
    }

    // MARK: - Export

    /// Writes `Sonance backup <yyyy-MM-dd HH.mm>/` inside `request.destination`: a database snapshot (taken by the
    /// store into `Library/Staging/`, then copied), covers, audio (when asked), `settings.json`, and `manifest.json`
    /// last. A cancelled or failed export deletes the folder it started (best effort); one that survives has no
    /// manifest and restore refuses it.
    @concurrent static func export(
        _ request: BackupExportRequest,
        layout: LibraryLayout,
        store: LibraryStore,
        progress: @escaping @Sendable (BackupProgress) -> Void
    ) async throws -> BackupSummary {
        let scoped: Bool = request.destination.startAccessingSecurityScopedResource()
        defer { if scoped { request.destination.stopAccessingSecurityScopedResource() } }
        let tracker: BackupProgressTracker = BackupProgressTracker(filesTotal: 0, bytesTotal: 0, sink: progress)
        do {
            try layout.prepareDirectories()
        } catch {
            throw BackupEngineError.failure(.storage)
        }

        // 1. The snapshot: one consistent copy of the database, on the phone's own disk.
        let snapshotURL: URL = layout.stagingDirectory.appending(
            path: "backup-\(UUID().uuidString).sqlite", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: snapshotURL) }
        let info: LibrarySnapshotInfo
        do {
            info = try await store.snapshot(to: snapshotURL)
        } catch {
            throw BackupEngineError.failure(.database)
        }
        if Task.isCancelled { throw CancellationError() }
        guard let databaseBytes: Int64 = BackupIO.fileSize(snapshotURL), databaseBytes > 0 else {
            throw BackupEngineError.failure(.database)
        }

        // 2. What goes with it: only files that exist and have a safe name (a track whose file is gone is counted).
        var covers: [FileJob] = []
        for name: String in info.coverFiles where BackupValidator.isSafeFileName(name) {
            let url: URL = layout.coverURL(fileName: name)
            if let size: Int64 = BackupIO.fileSize(url) { covers.append(FileJob(name: name, source: url, bytes: size)) }
        }
        var audio: [FileJob] = []
        var withoutFile: Int = 0
        if request.includeAudio {
            for ref: LibraryFileRef in info.audioFiles {
                let url: URL = layout.audioDirectory.appending(path: ref.name, directoryHint: .notDirectory)
                if BackupValidator.isSafeFileName(ref.name), let size: Int64 = BackupIO.fileSize(url) {
                    audio.append(FileJob(name: ref.name, source: url, bytes: size))
                } else {
                    withoutFile += 1
                }
            }
        }
        var totalBytes: Int64 = databaseBytes
        for job: FileJob in covers + audio {
            let added: (partialValue: Int64, overflow: Bool) = totalBytes.addingReportingOverflow(job.bytes)
            totalBytes = added.overflow ? Int64.max : added.partialValue
        }
        tracker.setTotals(files: 1 + covers.count + audio.count, bytes: totalBytes)
        if !BackupSpace.hasRoom(required: totalBytes, available: BackupIO.availableBytes(at: request.destination)) {
            throw BackupEngineError.failure(.noSpace)
        }

        // 3. The folder and its files. Anything that goes wrong removes the folder again.
        let components: DateComponents = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: request.now)
        let baseName: String = BackupNaming.folderName(
            year: components.year ?? 0, month: components.month ?? 0, day: components.day ?? 0,
            hour: components.hour ?? 0, minute: components.minute ?? 0)
        // The folder is created fresh: a name that is taken (listed or not: the listing may have failed) gets the next
        // suffix, and only a folder this run created is ever deleted.
        var taken: Set<String> = Set(BackupIO.names(in: request.destination))
        var chosen: (name: String, url: URL)? = nil
        for _ in 0..<50 {
            let candidate: String = BackupNaming.uniqueFolderName(baseName, existing: taken)
            let candidateURL: URL = request.destination.appending(path: candidate, directoryHint: .isDirectory)
            if try BackupIO.createFreshDirectory(candidateURL) {
                chosen = (name: candidate, url: candidateURL)
                break
            }
            taken.insert(candidate)
        }
        guard let made: (name: String, url: URL) = chosen else { throw BackupEngineError.failure(.destinationUnavailable) }
        let folderName: String = made.name
        let folder: URL = made.url
        var filesCopied: Int = 0
        var manifestAudio: [BackupFileEntry] = []
        var manifestCovers: [BackupFileEntry] = []
        do {
            tracker.enter(.database)
            try BackupIO.copyToDestination(
                from: snapshotURL, to: folder.appending(path: BackupValidator.databaseEntry, directoryHint: .notDirectory),
                expectedBytes: databaseBytes, onBytes: { (count: Int64) -> Void in tracker.addBytes(count) })
            tracker.fileDone()
            filesCopied += 1

            tracker.enter(.covers)
            let coversFolder: URL = folder.appending(path: BackupValidator.coversFolder, directoryHint: .isDirectory)
            try BackupIO.createDirectory(coversFolder)
            for job: FileJob in covers {
                try BackupIO.copyToDestination(
                    from: job.source, to: coversFolder.appending(path: job.name, directoryHint: .notDirectory),
                    expectedBytes: job.bytes, onBytes: { (count: Int64) -> Void in tracker.addBytes(count) })
                tracker.fileDone()
                filesCopied += 1
                manifestCovers.append(BackupFileEntry(name: job.name, bytes: job.bytes))
            }

            tracker.enter(.audio)
            let audioFolder: URL = folder.appending(path: BackupValidator.audioFolder, directoryHint: .isDirectory)
            if request.includeAudio { try BackupIO.createDirectory(audioFolder) }
            for job: FileJob in audio {
                try BackupIO.copyToDestination(
                    from: job.source, to: audioFolder.appending(path: job.name, directoryHint: .notDirectory),
                    expectedBytes: job.bytes, onBytes: { (count: Int64) -> Void in tracker.addBytes(count) })
                tracker.fileDone()
                filesCopied += 1
                manifestAudio.append(BackupFileEntry(name: job.name, bytes: job.bytes))
            }

            tracker.enter(.settings)
            if let json: [UInt8] = BackupSettings.currentJSON() {
                try BackupIO.writeSmallFile(
                    json, to: folder.appending(path: BackupValidator.settingsEntry, directoryHint: .notDirectory))
            }

            // The manifest is last: its presence marks a complete backup.
            tracker.enter(.finishing)
            if Task.isCancelled { throw CancellationError() }
            let milliseconds: Int64 = Int64(exactly: (request.now.timeIntervalSince1970 * 1000).rounded()) ?? 0
            let manifest: BackupManifest = BackupManifest(
                appVersion: request.appVersion, build: request.build, schema: info.schemaVersion,
                createdAt: milliseconds, trackCount: info.trackCount, albumCount: info.albumCount,
                artistCount: info.artistCount, includesAudio: request.includeAudio, audioFiles: manifestAudio,
                coverFiles: manifestCovers)
            guard let manifestBytes: [UInt8] = manifest.encoded() else { throw BackupEngineError.failure(.storage) }
            try BackupIO.writeSmallFile(
                manifestBytes, to: folder.appending(path: BackupManifest.fileName, directoryHint: .notDirectory))
        } catch {
            BackupIO.coordinatedDelete(folder)
            throw error
        }
        tracker.finish()
        return BackupSummary(
            kind: .exported, folderName: folderName, tracks: info.trackCount, albums: info.albumCount,
            includesAudio: request.includeAudio, files: filesCopied, bytes: totalBytes, tracksWithoutFile: withoutFile)
    }

    // MARK: - Inspection

    /// Reads and validates a backup folder without copying anything: what the confirmation dialog shows.
    @concurrent static func inspect(backup: URL, latestSchema: Int) async -> BackupInspectionResult {
        let scoped: Bool = backup.startAccessingSecurityScopedResource()
        defer { if scoped { backup.stopAccessingSecurityScopedResource() } }
        do {
            let checked: (manifest: BackupManifest, listing: [String: Int64]) = try readAndValidate(
                backup, latestSchema: latestSchema)
            let manifest: BackupManifest = checked.manifest
            return BackupInspectionResult.ok(
                BackupInspection(
                    createdAtMs: manifest.createdAt, appVersion: manifest.appVersion, build: manifest.build,
                    tracks: manifest.trackCount, albums: manifest.albumCount, artists: manifest.artistCount,
                    includesAudio: manifest.includesAudio, audioFiles: manifest.audioFiles.count,
                    coverFiles: manifest.coverFiles.count, totalBytes: manifest.listedBytes))
        } catch {
            return BackupInspectionResult.refused(BackupErrorMapping.failure(for: error) ?? .storage)
        }
    }

    private static func readAndValidate(
        _ backup: URL,
        latestSchema: Int
    ) throws -> (manifest: BackupManifest, listing: [String: Int64]) {
        let listing: [String: Int64]
        do {
            listing = try BackupIO.listBackup(backup)
        } catch is ImportIOError {
            throw BackupEngineError.failure(.sourceUnavailable)
        }
        var manifest: BackupManifest? = nil
        if let bytes: [UInt8] = BackupIO.readSmallFile(
            backup.appending(path: BackupManifest.fileName, directoryHint: .notDirectory),
            limit: BackupManifest.maximumEncodedBytes)
        {
            manifest = BackupManifest.parse(bytes)
        }
        let verdict: BackupValidation = BackupValidator.validate(
            manifest: manifest, listing: listing, latestSchema: latestSchema)
        switch verdict {
        case .ok:
            if let found: BackupManifest = manifest { return (found, listing) }
            throw BackupEngineError.failure(.incomplete)
        case .incomplete: throw BackupEngineError.failure(.incomplete)
        case .invalidManifest: throw BackupEngineError.failure(.invalidBackup)
        case .unknownFormat: throw BackupEngineError.failure(.unknownFormat)
        case .newerSchema: throw BackupEngineError.failure(.newerSchema)
        case .missingFile: throw BackupEngineError.failure(.missingFiles)
        case .sizeMismatch: throw BackupEngineError.failure(.sizeMismatch)
        }
    }

    // MARK: - Restore staging

    /// Validates `backup` and copies it into `Library/Restore/`, writing `Restore/ready` last. Audio files the
    /// library already has (same name, same size: the name is the content hash) are not copied again. Nothing of the
    /// live library changes: the restore is applied at the next launch (`RestoreApplier`). A cancelled or failed
    /// staging deletes `Restore/`.
    @concurrent static func stage(
        from backup: URL,
        layout: LibraryLayout,
        latestSchema: Int,
        progress: @escaping @Sendable (BackupProgress) -> Void
    ) async throws -> BackupSummary {
        let scoped: Bool = backup.startAccessingSecurityScopedResource()
        defer { if scoped { backup.stopAccessingSecurityScopedResource() } }
        let tracker: BackupProgressTracker = BackupProgressTracker(filesTotal: 0, bytesTotal: 0, sink: progress)
        tracker.enter(.checking)
        let checked: (manifest: BackupManifest, listing: [String: Int64]) = try readAndValidate(
            backup, latestSchema: latestSchema)
        let manifest: BackupManifest = checked.manifest
        let manager: FileManager = FileManager.default

        // What actually has to be copied.
        let databaseBytes: Int64 = checked.listing[BackupValidator.databaseEntry] ?? 0
        var audioToCopy: [BackupFileEntry] = []
        var audioHave: [BackupFileEntry] = []
        for entry: BackupFileEntry in manifest.audioFiles {
            let live: URL = layout.audioDirectory.appending(path: entry.name, directoryHint: .notDirectory)
            if BackupIO.fileSize(live) == entry.bytes {
                audioHave.append(entry)
            } else {
                audioToCopy.append(entry)
            }
        }
        var copyBytes: Int64 = databaseBytes
        for entry: BackupFileEntry in manifest.coverFiles + audioToCopy {
            let added: (partialValue: Int64, overflow: Bool) = copyBytes.addingReportingOverflow(entry.bytes)
            copyBytes = added.overflow ? Int64.max : added.partialValue
        }
        do {
            try manager.createDirectory(at: layout.root, withIntermediateDirectories: true)
        } catch {
            throw BackupEngineError.failure(.storage)
        }
        if !BackupSpace.hasRoom(required: copyBytes, available: BackupIO.availableBytes(at: layout.root)) {
            throw BackupEngineError.failure(.noSpace)
        }
        var allBytes: Int64 = databaseBytes
        for entry: BackupFileEntry in manifest.coverFiles + manifest.audioFiles {
            let added: (partialValue: Int64, overflow: Bool) = allBytes.addingReportingOverflow(entry.bytes)
            allBytes = added.overflow ? Int64.max : added.partialValue
        }
        tracker.setTotals(files: 1 + manifest.coverFiles.count + manifest.audioFiles.count, bytes: allBytes)

        // Start clean: an earlier staging (or an apply that could not finish) is replaced.
        for leftover: String in BackupIO.names(in: layout.restoreDirectory) {
            try? manager.removeItem(at: layout.restoreDirectory.appending(path: leftover, directoryHint: .notDirectory))
        }  // the folder itself stays: it is the gate that keeps the import away from the database
        let restore: URL = layout.restoreDirectory
        let stagedAudio: URL = restore.appending(path: BackupValidator.audioFolder, directoryHint: .isDirectory)
        let stagedCovers: URL = restore.appending(path: BackupValidator.coversFolder, directoryHint: .isDirectory)
        var filesCopied: Int = 0
        do {
            try manager.createDirectory(at: stagedAudio, withIntermediateDirectories: true)
            try manager.createDirectory(at: stagedCovers, withIntermediateDirectories: true)
            LibraryLayout.excludeFromBackup(restore)

            tracker.enter(.database)
            let stagedDatabase: URL = restore.appending(path: BackupValidator.databaseEntry, directoryHint: .notDirectory)
            try BackupIO.copyFromBackup(
                from: backup.appending(path: BackupValidator.databaseEntry, directoryHint: .notDirectory),
                to: stagedDatabase, expectedBytes: databaseBytes, onBytes: { (count: Int64) -> Void in tracker.addBytes(count) })
            tracker.fileDone()
            filesCopied += 1
            if !BackupEngine.databaseIsSound(at: stagedDatabase, expectedSchema: manifest.schema) {
                throw BackupEngineError.failure(.invalidBackup)
            }

            tracker.enter(.covers)
            for entry: BackupFileEntry in manifest.coverFiles {
                try BackupIO.copyFromBackup(
                    from: backup.appending(path: BackupValidator.coversFolder, directoryHint: .isDirectory)
                        .appending(path: entry.name, directoryHint: .notDirectory),
                    to: stagedCovers.appending(path: entry.name, directoryHint: .notDirectory),
                    expectedBytes: entry.bytes, onBytes: { (count: Int64) -> Void in tracker.addBytes(count) })
                tracker.fileDone()
                filesCopied += 1
            }

            tracker.enter(.audio)
            for entry: BackupFileEntry in audioHave { tracker.skipFile(bytes: entry.bytes) }
            for entry: BackupFileEntry in audioToCopy {
                try BackupIO.copyFromBackup(
                    from: backup.appending(path: BackupValidator.audioFolder, directoryHint: .isDirectory)
                        .appending(path: entry.name, directoryHint: .notDirectory),
                    to: stagedAudio.appending(path: entry.name, directoryHint: .notDirectory),
                    expectedBytes: entry.bytes, onBytes: { (count: Int64) -> Void in tracker.addBytes(count) })
                tracker.fileDone()
                filesCopied += 1
            }

            // Settings are re-written from what parses and passes the whitelist: the apply step trusts nothing else.
            tracker.enter(.settings)
            if checked.listing[BackupValidator.settingsEntry] != nil,
                let bytes: [UInt8] = BackupIO.readSmallFile(
                    backup.appending(path: BackupValidator.settingsEntry, directoryHint: .notDirectory),
                    limit: BackupSettingsDocument.maximumEncodedBytes),
                let document: BackupSettingsDocument = BackupSettingsDocument.parse(bytes)
            {
                let clean: BackupSettingsDocument = document.sanitized(
                    allowedBools: BackupSettings.boolKeys, allowedStrings: BackupSettings.stringKeys,
                    allowedNumberLists: BackupSettings.numberListKeys)
                if !clean.isEmpty, let json: [UInt8] = clean.encoded() {
                    try Data(json).write(
                        to: restore.appending(path: BackupValidator.settingsEntry, directoryHint: .notDirectory),
                        options: .atomic)
                }
            }
            if let manifestBytes: [UInt8] = manifest.encoded() {
                try? Data(manifestBytes).write(
                    to: restore.appending(path: BackupManifest.fileName, directoryHint: .notDirectory), options: .atomic)
            }

            tracker.enter(.finishing)
            if Task.isCancelled { throw CancellationError() }
            do {
                try Data([0x31]).write(to: layout.restoreReadyURL, options: .atomic)
            } catch {
                throw BackupEngineError.failure(.storage)
            }
        } catch {
            try? manager.removeItem(at: restore)
            throw error
        }
        tracker.finish()
        return BackupSummary(
            kind: .staged, tracks: manifest.trackCount, albums: manifest.albumCount,
            includesAudio: manifest.includesAudio, files: filesCopied, bytes: copyBytes)
    }

    /// The staged database opens, carries the schema the manifest names and passes SQLite's quick check.
    static func databaseIsSound(at url: URL, expectedSchema: Int) -> Bool {
        do {
            let connection: SQLiteConnection = try SQLiteConnection(path: url.path)
            if try connection.readUserVersion() != expectedSchema { return false }
            let check: SQLiteStatement = try connection.prepare("PRAGMA quick_check(1)")
            guard try check.step() else { return false }
            return check.columnText(at: 0) == "ok"
        } catch {
            return false
        }
    }
}

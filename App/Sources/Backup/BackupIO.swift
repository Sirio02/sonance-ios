import Foundation
import SonanceCore
import SonanceData

/// Blocking file helpers of the backup engine (ADR 0033). Everything is synchronous and runs off the main actor (the
/// engine's `@concurrent` entry points). Writes into a folder the user picked (a file provider, an SMB share) go
/// through `NSFileCoordinator`, as the import's reads do; copies are streamed in 1 MiB chunks, cancellable between
/// chunks. No function logs or returns a path or a name.
enum BackupIO {
    static let chunkBytes: Int = 1_048_576

    // MARK: - Coordination

    /// Runs `body` with a write-coordinated URL for `url` (the item may not exist yet).
    static func coordinatedWrite<T>(
        _ url: URL,
        options: NSFileCoordinator.WritingOptions = .forReplacing,
        _ body: (URL) throws -> T
    ) throws -> T {
        var coordinationError: NSError? = nil
        var outcome: Result<T, Error>? = nil
        let coordinator: NSFileCoordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: options, error: &coordinationError) { (writeURL: URL) -> Void in
            outcome = Result<T, Error> { try body(writeURL) }
        }
        if coordinationError != nil { throw BackupEngineError.failure(.destinationUnavailable) }
        guard let finished: Result<T, Error> = outcome else { throw BackupEngineError.failure(.destinationUnavailable) }
        return try finished.get()
    }

    /// Best-effort delete of a file or folder in the user's destination (an export that did not finish).
    static func coordinatedDelete(_ url: URL) {
        _ = try? coordinatedWrite(url, options: .forDeleting) { (target: URL) -> Void in
            try FileManager.default.removeItem(at: target)
        }
    }

    // MARK: - Reading the destination

    static func exists(_ url: URL) -> Bool {
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// The names inside a folder ([] when it cannot be listed).
    static func names(in folder: URL) -> [String] {
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    }

    /// Size of a regular file, nil when it is missing or not a regular file.
    static func fileSize(_ url: URL) -> Int64? {
        let values: URLResourceValues? = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let size: Int = values?.fileSize else { return nil }
        return Int64(size)
    }

    /// Free bytes on the volume of `url` for what the user would want to keep; nil when the system does not say (or
    /// says 0, which some file providers do for a volume they cannot measure).
    static func availableBytes(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values: URLResourceValues = try? url.resourceValues(forKeys: keys) else { return nil }
        if let important: Int64 = values.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        if let plain: Int = values.volumeAvailableCapacity, plain > 0 { return Int64(plain) }
        return nil
    }

    /// The files of a backup folder by listing key ("library.sqlite", "settings.json", "Audio/<name>",
    /// "Covers/<name>") with their sizes. Only regular files with a safe name are listed. Reads under coordination, so
    /// a file provider materializes the folder first. Throws `sourceUnavailable` when the folder cannot be read.
    static func listBackup(_ folder: URL) throws -> [String: Int64] {
        return try ImportIO.coordinatedRead(folder) { (readURL: URL) throws -> [String: Int64] in
            var listing: [String: Int64] = [:]
            for name: String in [BackupValidator.databaseEntry, BackupValidator.settingsEntry] {
                if let size: Int64 = fileSize(readURL.appending(path: name, directoryHint: .notDirectory)) {
                    listing[name] = size
                }
            }
            let groups: [(String, String)] = [
                (BackupValidator.audioFolder, BackupValidator.audioFolder + "/"),
                (BackupValidator.coversFolder, BackupValidator.coversFolder + "/"),
            ]
            for (folderName, prefix) in groups {
                let sub: URL = readURL.appending(path: folderName, directoryHint: .isDirectory)
                for name: String in names(in: sub) where BackupValidator.isSafeFileName(name) {
                    if let size: Int64 = fileSize(sub.appending(path: name, directoryHint: .notDirectory)) {
                        listing[prefix + name] = size
                    }
                }
            }
            return listing
        }
    }

    /// The bytes of a small file (a manifest, the settings), nil when it is missing, larger than `limit` or unreadable.
    static func readSmallFile(_ url: URL, limit: Int) -> [UInt8]? {
        do {
            return try ImportIO.coordinatedRead(url) { (readURL: URL) throws -> [UInt8]? in
                guard let size: Int64 = fileSize(readURL), size <= Int64(limit) else { return nil }
                return [UInt8](try Data(contentsOf: readURL))
            }
        } catch {
            return nil
        }
    }

    // MARK: - Writing

    /// Creates `url` and any missing parents (write-coordinated).
    static func createDirectory(_ url: URL) throws {
        try coordinatedWrite(url) { (target: URL) -> Void in
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            } catch {
                throw BackupIO.writeError(for: error)
            }
        }
    }

    /// Creates the folder `url` (parent must exist, nothing is reused). True when this call created it, false when
    /// something of that name is already there: the caller picks another name and never deletes that folder.
    static func createFreshDirectory(_ url: URL) throws -> Bool {
        return try coordinatedWrite(url) { (target: URL) throws -> Bool in
            if exists(target) { return false }
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                return true
            } catch {
                if exists(target) { return false }
                throw BackupIO.writeError(for: error)
            }
        }
    }

    /// Writes `bytes` to `url` (write-coordinated, replacing).
    static func writeSmallFile(_ bytes: [UInt8], to url: URL) throws {
        try coordinatedWrite(url) { (target: URL) -> Void in
            do {
                try Data(bytes).write(to: target, options: .atomic)
            } catch {
                throw BackupIO.writeError(for: error)
            }
        }
    }

    /// `noSpace` for a disk-full error, otherwise `fallback`.
    static func writeError(for error: Error, fallback: BackupFailure = .destinationUnavailable) -> BackupEngineError {
        let bridged: NSError = error as NSError
        if bridged.domain == NSCocoaErrorDomain && bridged.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
            return BackupEngineError.failure(.noSpace)
        }
        if bridged.domain == NSPOSIXErrorDomain && bridged.code == Int(ENOSPC) {
            return BackupEngineError.failure(.noSpace)
        }
        return BackupEngineError.failure(fallback)
    }

    // MARK: - Copying

    /// Streams `source` into `destination` (an existing destination is replaced) and returns the bytes copied.
    /// `onBytes` hears every chunk. Cancellation between chunks throws `CancellationError`. A read error is
    /// `readFailure`, a write error `writeFailure` (`noSpace` when the disk is full). The caller owns any coordination.
    static func streamCopy(
        from source: URL,
        to destination: URL,
        readFailure: BackupFailure,
        writeFailure: BackupFailure,
        onBytes: (Int64) -> Void
    ) throws -> Int64 {
        let input: FileHandle
        do {
            input = try FileHandle(forReadingFrom: source)
        } catch {
            throw BackupEngineError.failure(readFailure)
        }
        defer { try? input.close() }
        let manager: FileManager = FileManager.default
        try? manager.removeItem(at: destination)
        guard manager.createFile(atPath: destination.path(percentEncoded: false), contents: nil) else {
            throw BackupEngineError.failure(writeFailure)
        }
        let output: FileHandle
        do {
            output = try FileHandle(forWritingTo: destination)
        } catch {
            throw BackupIO.writeError(for: error, fallback: writeFailure)
        }
        defer { try? output.close() }
        var total: Int64 = 0
        var reading: Bool = true
        while reading {
            if Task.isCancelled { throw CancellationError() }
            reading = try autoreleasepool { () throws -> Bool in
                let chunk: Data?
                do {
                    chunk = try input.read(upToCount: chunkBytes)
                } catch {
                    throw BackupEngineError.failure(readFailure)
                }
                guard let data: Data = chunk, !data.isEmpty else { return false }
                do {
                    try output.write(contentsOf: data)
                } catch {
                    throw BackupIO.writeError(for: error, fallback: writeFailure)
                }
                total += Int64(data.count)
                onBytes(Int64(data.count))
                return true
            }
        }
        // A flush that a provider refuses is not a failure: the size check that follows decides.
        try? output.synchronize()
        return total
    }

    /// Local file to a user-picked destination (write-coordinated). The bytes copied must equal `expectedBytes`, and
    /// the destination's size, when the system reports it, must too.
    static func copyToDestination(
        from source: URL,
        to destination: URL,
        expectedBytes: Int64,
        onBytes: (Int64) -> Void
    ) throws {
        try coordinatedWrite(destination) { (target: URL) -> Void in
            let copied: Int64 = try streamCopy(
                from: source, to: target, readFailure: .storage, writeFailure: .destinationUnavailable, onBytes: onBytes)
            if copied != expectedBytes { throw BackupEngineError.failure(.storage) }
            if let written: Int64 = fileSize(target), written != expectedBytes {
                throw BackupEngineError.failure(.destinationUnavailable)
            }
        }
    }

    /// A file of a backup (read-coordinated) to a local file in the library. The bytes copied must equal
    /// `expectedBytes`.
    static func copyFromBackup(
        from source: URL,
        to destination: URL,
        expectedBytes: Int64,
        onBytes: (Int64) -> Void
    ) throws {
        do {
            try ImportIO.coordinatedRead(source) { (readURL: URL) throws -> Void in
                let copied: Int64 = try streamCopy(
                    from: readURL, to: destination, readFailure: .sourceUnavailable, writeFailure: .storage, onBytes: onBytes)
                if copied != expectedBytes { throw BackupEngineError.failure(.sizeMismatch) }
            }
        } catch is ImportIOError {
            throw BackupEngineError.failure(.sourceUnavailable)
        }
    }
}

/// Maps whatever an engine step threw to the failure the UI shows, or nil for a cancellation.
enum BackupErrorMapping {
    static func failure(for error: Error) -> BackupFailure? {
        if error is CancellationError { return nil }
        if let engine: BackupEngineError = error as? BackupEngineError {
            switch engine {
            case .failure(let failure): return failure
            }
        }
        if let failure: BackupFailure = error as? BackupFailure { return failure }
        if error is SQLiteError || error is LibraryError { return .database }
        let bridged: NSError = error as NSError
        if bridged.domain == NSCocoaErrorDomain && bridged.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
            return .noSpace
        }
        return .storage
    }

    /// The code for the log: the failure's raw value, or "cancelled". Never a path or a name.
    static func code(for error: Error) -> String {
        return failure(for: error)?.rawValue ?? "cancelled"
    }
}

import Foundation

/// What Sonance takes on the phone (Ascolti → Archivio → Spazio, slice 7.5).
struct StorageReport: Sendable, Equatable {
    var audioFiles: Int = 0
    var audioBytes: Int64 = 0
    var pictureBytes: Int64 = 0
    var databaseBytes: Int64 = 0
    /// Audio files no track points at: they are left when a restore brings back an older library.
    var orphanFiles: Int = 0
    var orphanBytes: Int64 = 0

    var totalBytes: Int64 { return audioBytes + pictureBytes + databaseBytes }
}

/// Reads and cleans the library folder. File work: everything here runs off the main actor.
enum LibraryStorage {
    /// A file of the last hour is never an orphan: its track may be on the way (as for the covers).
    private static let grace: TimeInterval = 3_600

    private struct File {
        let name: String
        let url: URL
        let bytes: Int64
        let changed: Date
    }

    @concurrent
    static func report(_ layout: LibraryLayout, inUse: Set<String>, now: Date = Date()) async -> StorageReport {
        var report: StorageReport = StorageReport()
        for file: File in files(in: layout.audioDirectory) {
            report.audioFiles += 1
            report.audioBytes += file.bytes
            if isOrphan(name: file.name, changed: file.changed, inUse: inUse, now: now) {
                report.orphanFiles += 1
                report.orphanBytes += file.bytes
            }
        }
        for folder: URL in [layout.coversDirectory, layout.artistsDirectory] {
            for file: File in files(in: folder) { report.pictureBytes += file.bytes }
        }
        let database: String = layout.databaseURL.lastPathComponent
        for file: File in files(in: layout.root) where file.name.hasPrefix(database) {
            report.databaseBytes += file.bytes  // with its write-ahead files
        }
        return report
    }

    /// Deletes the orphans. `isInUse` is asked again for each one just before: an import may have taken it back.
    /// Returns how many went.
    @concurrent
    static func removeOrphans(
        _ layout: LibraryLayout, inUse: Set<String>, now: Date = Date(),
        isInUse: @Sendable (String) async -> Bool
    ) async -> Int {
        var removed: Int = 0
        for file: File in files(in: layout.audioDirectory)
        where isOrphan(name: file.name, changed: file.changed, inUse: inUse, now: now) {
            if await isInUse(file.name) { continue }
            // The importer gives a new date to a file it finds here, before its track is stored: read again, now.
            let path: String = file.url.path(percentEncoded: false)
            guard let changed: Date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                Date().timeIntervalSince(changed) >= grace
            else { continue }
            if (try? FileManager.default.removeItem(at: file.url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Deletes the files of tracks that have just left the library. One that a track uses again, or that an import has
    /// taken since `start` (it gives a new date to a file it finds here), stays. Returns how many went.
    @concurrent
    static func removeFiles(
        _ names: [String], _ layout: LibraryLayout, unchangedSince start: Date,
        isInUse: @Sendable (String) async -> Bool
    ) async -> Int {
        var removed: Int = 0
        for name: String in names {
            if await isInUse(name) { continue }
            let url: URL = layout.audioDirectory.appending(path: name, directoryHint: .notDirectory)
            let path: String = url.path(percentEncoded: false)
            guard let changed: Date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                changed < start
            else { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Only a file with the name Sonance gives ("<sha256>.<ext>"): anything else is not ours to judge.
    static func isOrphan(name: String, changed: Date, inUse: Set<String>, now: Date) -> Bool {
        let parts: [Substring] = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 64, !parts[1].isEmpty,
            parts[0].allSatisfy({ (character: Character) -> Bool in character.isHexDigit })
        else { return false }
        return !inUse.contains(name) && now.timeIntervalSince(changed) >= grace
    }

    private static func files(in folder: URL) -> [File] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let found: [URL] = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return found.compactMap { (url: URL) -> File? in
            guard let values: URLResourceValues = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { return nil }
            // No date: treated as new, so it stays.
            return File(
                name: url.lastPathComponent, url: url, bytes: Int64(values.fileSize ?? 0),
                changed: values.contentModificationDate ?? .distantFuture)
        }
    }
}

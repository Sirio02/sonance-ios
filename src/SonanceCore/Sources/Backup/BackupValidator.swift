// Pure rules of backup and restore (ADR 0033): how a backup folder is named, whether a folder is a restorable
// backup, what the apply step at launch still has to do, and whether the disk has room. The app lists the folders
// and does the file work; everything decided here is testable without a disk.

// MARK: - Naming

public enum BackupNaming {
    /// A backup folder is called "Sonance backup <yyyy-MM-dd HH.mm>". The Documents inbox skips folders with this
    /// prefix (ADR 0033 #5).
    public static let folderPrefix: String = "Sonance backup"

    /// "Sonance backup 2026-12-11 14.30" from local calendar components (the app reads them from the user's calendar).
    /// Components are clamped to their usual range so any input gives a valid name.
    public static func folderName(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> String {
        let date: String = digits(year, 4) + "-" + digits(month, 2) + "-" + digits(day, 2)
        let time: String = digits(hour, 2) + "." + digits(minute, 2)
        return folderPrefix + " " + date + " " + time
    }

    /// True for a name that starts with the backup prefix, ignoring case.
    public static func isBackupFolderName(_ name: String) -> Bool {
        return name.lowercased().hasPrefix(folderPrefix.lowercased())
    }

    /// `base`, or `base (2)`, `base (3)` ... the first name that is not in `existing` (compared ignoring case).
    public static func uniqueFolderName(_ base: String, existing: Set<String>) -> String {
        let taken: Set<String> = Set(existing.map { (name: String) -> String in name.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var number: Int = 2
        while number < 10_000 {
            let candidate: String = base + " (" + String(number) + ")"
            if !taken.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
        return base + " (" + String(number) + ")"
    }

    private static func digits(_ value: Int, _ width: Int) -> String {
        var limit: Int = 1
        for _ in 0..<width { limit *= 10 }
        let clamped: Int = min(max(value, 0), limit - 1)
        let text: String = String(clamped)
        if text.count >= width { return text }
        return String(repeating: "0", count: width - text.count) + text
    }
}

// MARK: - Validation

/// What `BackupValidator.validate` found.
public enum BackupValidation: Sendable, Equatable {
    /// A complete backup this build can restore.
    case ok
    /// No readable `manifest.json`: an export that was cancelled or failed, or a folder that is not a backup.
    case incomplete
    /// A manifest that parses but cannot be trusted: an unsafe or repeated file name, a negative size or count, a
    /// schema below 1, or too many entries.
    case invalidManifest
    /// Written by a build with a format this one does not know.
    case unknownFormat(found: Int)
    /// The database comes from a newer app: restoring it would be refused when the library opens.
    case newerSchema(found: Int, supported: Int)
    /// Listed files (or the database) that are not in the folder.
    case missingFile(count: Int)
    /// Listed files that are in the folder with another size (a copy cut short).
    case sizeMismatch(count: Int)
}

public enum BackupValidator {
    public static let databaseEntry: String = "library.sqlite"
    public static let settingsEntry: String = "settings.json"
    public static let audioFolder: String = "Audio"
    public static let coversFolder: String = "Covers"

    /// The listing key of an audio file: "Audio/<name>".
    public static func audioKey(_ name: String) -> String {
        return audioFolder + "/" + name
    }

    /// The listing key of a cover file: "Covers/<name>".
    public static func coverKey(_ name: String) -> String {
        return coversFolder + "/" + name
    }

    /// A file name that is safe to join to a folder: 1 to 200 characters of A-Z a-z 0-9 "." "_" "-", not starting
    /// with ".". Content hashes with their extension and the cover names of the library always fit. A name from a
    /// manifest that does not fit is never used as a path.
    public static func isSafeFileName(_ name: String) -> Bool {
        let scalars: String.UnicodeScalarView = name.unicodeScalars
        if scalars.isEmpty || scalars.count > 200 { return false }
        if name.hasPrefix(".") { return false }
        for scalar: Unicode.Scalar in scalars {
            let value: UInt32 = scalar.value
            let isDigit: Bool = value >= 0x30 && value <= 0x39
            let isUpper: Bool = value >= 0x41 && value <= 0x5A
            let isLower: Bool = value >= 0x61 && value <= 0x7A
            let isPunctuation: Bool = value == 0x2E || value == 0x5F || value == 0x2D
            if !(isDigit || isUpper || isLower || isPunctuation) { return false }
        }
        return true
    }

    /// Checks a backup folder against its manifest.
    /// - Parameters:
    ///   - manifest: the parsed `manifest.json`, nil when it is missing or unreadable.
    ///   - listing: the files actually in the folder, by relative path ("library.sqlite", "settings.json",
    ///     "Audio/<name>", "Covers/<name>") with their sizes in bytes.
    ///   - latestSchema: `LibrarySchema.latestVersion` of this build.
    /// The order of the checks is the order of the cases: the first problem found is the one reported. Never traps.
    public static func validate(manifest: BackupManifest?, listing: [String: Int64], latestSchema: Int) -> BackupValidation {
        guard let manifest: BackupManifest = manifest else { return .incomplete }
        if manifest.format != BackupManifest.currentFormat { return .unknownFormat(found: manifest.format) }
        if manifest.schema > latestSchema { return .newerSchema(found: manifest.schema, supported: latestSchema) }
        if manifest.schema < 1 || manifest.trackCount < 0 || manifest.albumCount < 0 || manifest.artistCount < 0 {
            return .invalidManifest
        }
        if manifest.audioFiles.count > BackupManifest.maximumEntries || manifest.coverFiles.count > BackupManifest.maximumEntries {
            return .invalidManifest
        }
        if !manifest.includesAudio && !manifest.audioFiles.isEmpty { return .invalidManifest }
        guard entriesAreValid(manifest.audioFiles), entriesAreValid(manifest.coverFiles) else { return .invalidManifest }

        var missing: Int = 0
        var mismatched: Int = 0
        // The database is required; its size is not in the manifest, only that it is not empty.
        let databaseSize: Int64 = listing[databaseEntry] ?? 0
        if databaseSize <= 0 { missing += 1 }
        for entry: BackupFileEntry in manifest.audioFiles {
            compare(listing[audioKey(entry.name)], entry.bytes, missing: &missing, mismatched: &mismatched)
        }
        for entry: BackupFileEntry in manifest.coverFiles {
            compare(listing[coverKey(entry.name)], entry.bytes, missing: &missing, mismatched: &mismatched)
        }
        if missing > 0 { return .missingFile(count: missing) }
        if mismatched > 0 { return .sizeMismatch(count: mismatched) }
        return .ok
    }

    private static func compare(_ found: Int64?, _ expected: Int64, missing: inout Int, mismatched: inout Int) {
        guard let size: Int64 = found else {
            missing += 1
            return
        }
        if size != expected { mismatched += 1 }
    }

    private static func entriesAreValid(_ entries: [BackupFileEntry]) -> Bool {
        var seen: Set<String> = []
        for entry: BackupFileEntry in entries {
            if !isSafeFileName(entry.name) || entry.bytes < 0 { return false }
            if !seen.insert(entry.name).inserted { return false }
        }
        return true
    }
}

// MARK: - Apply plan (restore at launch)

/// What the restore staging folder and the live library hold, as names with sizes. The apply step lists both and asks
/// `RestorePlanner` what is left to do.
public struct RestoreListing: Sendable, Equatable {
    /// File names in `Restore/Audio/` with their sizes. Staging copied exactly the files whose live size differed
    /// from the manifest's, so a staged file is the verified copy.
    public var stagedAudio: [String: Int64]
    /// File names in the live `Audio/` with their sizes.
    public var libraryAudio: [String: Int64]
    public var hasStagedCovers: Bool
    public var hasStagedDatabase: Bool
    public var hasStagedSettings: Bool

    public init(
        stagedAudio: [String: Int64],
        libraryAudio: [String: Int64],
        hasStagedCovers: Bool,
        hasStagedDatabase: Bool,
        hasStagedSettings: Bool
    ) {
        self.stagedAudio = stagedAudio
        self.libraryAudio = libraryAudio
        self.hasStagedCovers = hasStagedCovers
        self.hasStagedDatabase = hasStagedDatabase
        self.hasStagedSettings = hasStagedSettings
    }
}

/// The steps of the apply (ADR 0033 #3), in the order they run.
public struct RestorePlan: Sendable, Equatable {
    /// Staged audio files to put into `Audio/`: the library lacks them, or has a file of that name with another size
    /// (a truncated or damaged one). A rename on the same volume. Sorted.
    public var audioToMove: [String]
    /// The subset of `audioToMove` that replaces a live file of another size. Sorted.
    public var audioToReplace: [String]
    /// Staged audio files the library already has with the same size: left where they are and deleted with
    /// `Restore/`. Sorted.
    public var audioAlreadyPresent: [String]
    /// Replace `Covers/` by the staged one.
    public var replaceCovers: Bool
    /// Delete `sonance.sqlite-wal` and `-shm`, then replace `sonance.sqlite` by the staged database.
    public var replaceDatabase: Bool
    /// Write the staged settings to the preferences.
    public var applySettings: Bool

    public init(
        audioToMove: [String],
        audioToReplace: [String] = [],
        audioAlreadyPresent: [String],
        replaceCovers: Bool,
        replaceDatabase: Bool,
        applySettings: Bool
    ) {
        self.audioToMove = audioToMove
        self.audioToReplace = audioToReplace
        self.audioAlreadyPresent = audioAlreadyPresent
        self.replaceCovers = replaceCovers
        self.replaceDatabase = replaceDatabase
        self.applySettings = applySettings
    }

    /// Nothing left to do: `Restore/` can be deleted.
    public var isEmpty: Bool {
        return audioToMove.isEmpty && !replaceCovers && !replaceDatabase && !applySettings
    }
}

public enum RestorePlanner {
    /// The remaining work. A step that already ran no longer finds its source in `Restore/`, so planning again after
    /// a kill gives exactly the steps still open (every step is idempotent). A staged file replaces a live file of the
    /// same name only when the sizes differ. Staged names that are not safe file names are ignored, never moved.
    public static func plan(_ listing: RestoreListing) -> RestorePlan {
        var toMove: [String] = []
        var toReplace: [String] = []
        var present: [String] = []
        for name: String in listing.stagedAudio.keys.sorted() where BackupValidator.isSafeFileName(name) {
            guard let stagedSize: Int64 = listing.stagedAudio[name] else { continue }
            if let liveSize: Int64 = listing.libraryAudio[name] {
                if liveSize == stagedSize {
                    present.append(name)
                } else {
                    toMove.append(name)
                    toReplace.append(name)
                }
            } else {
                toMove.append(name)
            }
        }
        return RestorePlan(
            audioToMove: toMove, audioToReplace: toReplace, audioAlreadyPresent: present,
            replaceCovers: listing.hasStagedCovers, replaceDatabase: listing.hasStagedDatabase,
            applySettings: listing.hasStagedSettings)
    }
}

// MARK: - Space

public enum BackupSpace {
    /// Free space kept beyond the bytes of a copy (the database, temporary files, the system's own needs).
    public static let reserveBytes: Int64 = 256 * 1024 * 1024

    /// True when `available` covers `required` plus the reserve. An unknown size (`nil`: some file providers do not
    /// report one) counts as enough, so the copy is attempted and fails on its own if the disk is full.
    public static func hasRoom(required: Int64, available: Int64?) -> Bool {
        guard let free: Int64 = available else { return true }
        let needed: (partialValue: Int64, overflow: Bool) = max(0, required).addingReportingOverflow(reserveBytes)
        if needed.overflow { return false }
        return free >= needed.partialValue
    }
}

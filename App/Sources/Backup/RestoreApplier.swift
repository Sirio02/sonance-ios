import Foundation
import SonanceCore

/// Applies a staged restore at launch, before the library database opens (ADR 0033 #3). The staging
/// (`BackupEngine.stage`) leaves `Library/Restore/` with `ready` written last; this runs in `LibraryHost.open`, when no
/// import, recognition or screen has the database yet. Every step can run again after a kill: a step that already
/// ran no longer finds its source in `Restore/`, and `RestorePlanner` plans only what is left. Logs counts only.
enum RestoreApplier {
    /// The audio moved in, covers and database replaced, settings written, then `Restore/` deleted. A step that
    /// fails leaves `Restore/` (and `ready`) for the next launch.
    @discardableResult
    static func applyPendingRestoreIfAny(
        layout: LibraryLayout,
        defaults: UserDefaults = .standard
    ) -> RestoreApplyResult {
        let manager: FileManager = FileManager.default
        let restore: URL = layout.restoreDirectory
        if !BackupIO.exists(restore) { return .nothingPending }
        if !BackupIO.exists(layout.restoreReadyURL) {
            // A staging that was cut short: nothing is applied, the leftovers go.
            try? manager.removeItem(at: restore)
            DiagLog.log("restore: incomplete staging removed")
            return .discardedIncomplete
        }

        let stagedAudio: URL = restore.appending(path: BackupValidator.audioFolder, directoryHint: .isDirectory)
        let stagedCovers: URL = restore.appending(path: BackupValidator.coversFolder, directoryHint: .isDirectory)
        let stagedDatabase: URL = restore.appending(path: BackupValidator.databaseEntry, directoryHint: .notDirectory)
        let stagedSettings: URL = restore.appending(path: BackupValidator.settingsEntry, directoryHint: .notDirectory)
        let plan: RestorePlan = RestorePlanner.plan(
            RestoreListing(
                stagedAudio: sizes(in: stagedAudio),
                libraryAudio: sizes(in: layout.audioDirectory),
                hasStagedCovers: BackupIO.exists(stagedCovers),
                hasStagedDatabase: BackupIO.exists(stagedDatabase),
                hasStagedSettings: BackupIO.exists(stagedSettings)))
        if plan.replaceDatabase && (BackupIO.fileSize(stagedDatabase) ?? 0) <= 0 {
            DiagLog.log("restore: staged database is empty, left for inspection")
            return .failed(step: "database")
        }

        // 1. Audio: a rename on the same volume.
        var moved: Int = 0
        do {
            try manager.createDirectory(at: layout.audioDirectory, withIntermediateDirectories: true)
        } catch {
            return .failed(step: "audio")
        }
        for name: String in plan.audioToMove {
            let destination: URL = layout.audioDirectory.appending(path: name, directoryHint: .notDirectory)
            let staged: URL = stagedAudio.appending(path: name, directoryHint: .notDirectory)
            do {
                if plan.audioToReplace.contains(name) && BackupIO.exists(destination) {
                    // A live file of another size (truncated or damaged): the verified copy replaces it atomically.
                    _ = try manager.replaceItemAt(destination, withItemAt: staged)
                } else {
                    try manager.moveItem(at: staged, to: destination)
                }
                LibraryLayout.excludeFromBackup(destination)
                moved += 1
            } catch {
                DiagLog.log("restore: audio move failed after \(moved)")
                return .failed(step: "audio")
            }
        }

        // 2. Covers: the staged folder replaces the live one.
        var coversReplaced: Bool = false
        if plan.replaceCovers {
            do {
                if BackupIO.exists(layout.coversDirectory) { try manager.removeItem(at: layout.coversDirectory) }
                try manager.moveItem(at: stagedCovers, to: layout.coversDirectory)
                LibraryLayout.excludeFromBackup(layout.coversDirectory)
                coversReplaced = true
            } catch {
                DiagLog.log("restore: covers step failed")
                return .failed(step: "covers")
            }
        }

        // 3. Database: swapped atomically (`replaceItemAt`), so the live file is never missing, even if the step
        //    fails. The old write-ahead files are parked first (a stale one must not meet the new file) and put back
        //    if the swap fails.
        var databaseReplaced: Bool = false
        if plan.replaceDatabase {
            let live: URL = layout.databaseURL
            var parked: [(side: URL, parked: URL)] = []
            do {
                for suffix: String in ["-wal", "-shm"] {
                    let side: URL = layout.root.appending(path: "sonance.sqlite" + suffix, directoryHint: .notDirectory)
                    if !BackupIO.exists(side) { continue }
                    let away: URL = layout.root.appending(path: "sonance.sqlite" + suffix + ".parked", directoryHint: .notDirectory)
                    try? manager.removeItem(at: away)
                    try manager.moveItem(at: side, to: away)
                    parked.append((side: side, parked: away))
                }
                if BackupIO.exists(live) {
                    _ = try manager.replaceItemAt(live, withItemAt: stagedDatabase)
                } else {
                    try manager.moveItem(at: stagedDatabase, to: live)
                }
                databaseReplaced = true
                for pair: (side: URL, parked: URL) in parked { try? manager.removeItem(at: pair.parked) }
            } catch {
                for pair: (side: URL, parked: URL) in parked { try? manager.moveItem(at: pair.parked, to: pair.side) }
                DiagLog.log("restore: database step failed")
                return .failed(step: "database")
            }
        }

        // 4. Settings.
        var settingsApplied: Bool = false
        if plan.applySettings {
            settingsApplied = applySettings(from: stagedSettings, defaults: defaults)
        }

        // 5. Done: the staging folder goes. (Its audio files that were already in the library go with it.)
        try? manager.removeItem(at: restore)
        DiagLog.log(
            "restore applied audioMoved=\(moved) alreadyThere=\(plan.audioAlreadyPresent.count)"
                + " covers=\(coversReplaced) database=\(databaseReplaced) settings=\(settingsApplied)")
        return .applied(
            audioMoved: moved, coversReplaced: coversReplaced, databaseReplaced: databaseReplaced,
            settingsApplied: settingsApplied)
    }

    /// File names in `folder` with their sizes (regular files only).
    private static func sizes(in folder: URL) -> [String: Int64] {
        var result: [String: Int64] = [:]
        for name: String in BackupIO.names(in: folder) {
            if let size: Int64 = BackupIO.fileSize(folder.appending(path: name, directoryHint: .notDirectory)) {
                result[name] = size
            }
        }
        return result
    }

    /// Writes only the preferences of a staged restore (nothing else is touched). Called at the very start of the app,
    /// on the main actor, so the theme of the backup shows from the first frame of the launch that applies it; the
    /// full apply repeats it harmlessly.
    static func applyPendingSettingsEarly(layout: LibraryLayout, defaults: UserDefaults = .standard) {
        if !BackupIO.exists(layout.restoreReadyURL) { return }
        _ = applySettings(
            from: layout.restoreDirectory.appending(path: BackupValidator.settingsEntry, directoryHint: .notDirectory),
            defaults: defaults)
    }

    private static func applySettings(from url: URL, defaults: UserDefaults) -> Bool {
        guard let bytes: [UInt8] = BackupIO.readSmallFile(url, limit: BackupSettingsDocument.maximumEncodedBytes),
            let document: BackupSettingsDocument = BackupSettingsDocument.parse(bytes)
        else { return false }
        BackupSettings.apply(document, to: defaults)
        return true
    }
}

/// The library is not opened because a staged restore could not be applied and there is no database to fall back on
/// (opening would create an empty one). The staged restore stays for the next launch.
enum RestoreOpenError: Error, Sendable {
    case notApplied(step: String)
}

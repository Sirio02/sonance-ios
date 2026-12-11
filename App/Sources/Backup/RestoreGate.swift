import Foundation

/// While a restore is being staged or waits for the next launch (`Library/Restore/` exists), the live database is
/// about to be replaced: anything written to it now would be lost. The import and the recognition check the gate before
/// they start work, and the Documents inbox does not ingest (so it never deletes an original either). The gate lifts
/// when `Restore/` is gone: a failed or cancelled staging, a discarded one, or the apply at launch.
enum RestoreGate {
    static func isPending(_ layout: LibraryLayout) -> Bool {
        return BackupIO.exists(layout.restoreDirectory)
    }

    /// The gate for the app's own library (false when the library folder cannot be resolved).
    static var isPending: Bool {
        guard let layout: LibraryLayout = LibraryLayout.current else { return false }
        return isPending(layout)
    }

    /// Closes the gate before staging starts (an empty `Restore/`, which the apply at launch discards).
    static func begin(_ layout: LibraryLayout) {
        try? FileManager.default.createDirectory(at: layout.restoreDirectory, withIntermediateDirectories: true)
        LibraryLayout.excludeFromBackup(layout.restoreDirectory)
    }

    /// Opens the gate again unless the staging is complete (`ready` written): a complete one waits for the launch.
    static func endUnlessReady(_ layout: LibraryLayout) {
        if BackupIO.exists(layout.restoreReadyURL) { return }
        try? FileManager.default.removeItem(at: layout.restoreDirectory)
    }
}

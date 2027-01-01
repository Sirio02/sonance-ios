import Foundation

// Value types of the backup engine (slice 4.5, ADR 0033). Everything here is Sendable and carries counts, sizes and
// codes only: never a title, an artist, a file name of the user's music or a path.

/// Where a backup or a restore staging is.
enum BackupPhase: String, Sendable, Equatable {
    /// Taking the snapshot, listing files, checking space.
    case preparing
    /// Reading and checking the backup's manifest and files (restore).
    case checking
    case database
    case covers
    case audio
    case settings
    /// Writing the manifest (export) or the `ready` marker (restore).
    case finishing
}

/// Progress of an export or of a restore staging: files and bytes done over the total, and the phase.
struct BackupProgress: Sendable, Equatable {
    var phase: BackupPhase = .preparing
    var filesDone: Int = 0
    var filesTotal: Int = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0

    /// 0...1: by bytes when the total is known, by files otherwise, 0 while preparing.
    var fraction: Double {
        if bytesTotal > 0 { return min(1, max(0, Double(bytesDone) / Double(bytesTotal))) }
        if filesTotal > 0 { return min(1, max(0, Double(filesDone) / Double(filesTotal))) }
        return 0
    }
}

/// What a finished operation did.
struct BackupSummary: Sendable, Equatable {
    enum Kind: String, Sendable, Equatable {
        /// A backup folder was written.
        case exported
        /// A backup was copied into `Library/Restore/`: the restore is applied at the next launch.
        case staged
        /// A staged restore was applied at launch.
        case applied
    }

    var kind: Kind
    /// The name of the backup folder written ("Sonance backup 2026-12-11 14.30"); empty otherwise.
    var folderName: String = ""
    var tracks: Int = 0
    var albums: Int = 0
    var includesAudio: Bool = true
    /// Files copied (database, covers, audio, settings).
    var files: Int = 0
    var bytes: Int64 = 0
    /// Export: tracks whose audio file was missing on the phone, so it is not in the backup.
    var tracksWithoutFile: Int = 0
}

/// What a backup folder holds, read before the user confirms a restore.
struct BackupInspection: Sendable, Equatable {
    /// Creation time, milliseconds since 1970.
    var createdAtMs: Int64
    var appVersion: String
    var build: String
    var tracks: Int
    var albums: Int
    var artists: Int
    var includesAudio: Bool
    var audioFiles: Int
    var coverFiles: Int
    /// Bytes of every audio and cover file listed.
    var totalBytes: Int64

    var createdAt: Date { return Date(timeIntervalSince1970: Double(createdAtMs) / 1000) }
}

/// Why an operation stopped. The raw value is the code that goes to the log; `message` is the Italian text the UI
/// shows (no path, no name).
enum BackupFailure: String, Sendable, Equatable, Error {
    /// The library is not open yet (launch in progress or a database error).
    case libraryNotReady
    /// The chosen folder cannot be written (share gone, access lost).
    case destinationUnavailable
    /// The backup cannot be read (share gone, access lost).
    case sourceUnavailable
    /// Not enough free space where the copy goes.
    case noSpace
    /// The app's own storage or the library database refused an operation.
    case storage
    case database
    /// No manifest, or an unreadable one: an export that did not finish, or a folder that is not a backup.
    case incomplete
    /// The manifest or the database of the backup cannot be trusted.
    case invalidBackup
    case unknownFormat
    case newerSchema
    case missingFiles
    case sizeMismatch
    /// A restore is already waiting for the app to be reopened.
    case restoreAlreadyStaged

    var message: String {
        switch self {
        case .libraryNotReady:
            return String(localized: "La libreria non è ancora pronta. Riprova tra un attimo.")
        case .destinationUnavailable:
            return String(localized: "Non riesco a scrivere nella cartella scelta. Controlla che sia raggiungibile e riprova.")
        case .sourceUnavailable:
            return String(localized: "Non riesco a leggere il backup. Controlla che la cartella sia raggiungibile e riprova.")
        case .noSpace:
            return String(localized: "Spazio insufficiente per completare l'operazione.")
        case .storage:
            return String(localized: "Errore nell'archivio dell'app. Riprova.")
        case .database:
            return String(localized: "Errore nel database della libreria. Riprova.")
        case .incomplete:
            return String(localized: "Backup incompleto: manca il file di riepilogo. Il salvataggio è stato probabilmente interrotto.")
        case .invalidBackup:
            return String(localized: "Backup non valido o danneggiato.")
        case .unknownFormat:
            return String(localized: "Questo backup è stato creato da una versione di Sonance che non conosco.")
        case .newerSchema:
            return String(localized: "Questo backup viene da una versione più recente di Sonance. Aggiorna l'app e riprova.")
        case .missingFiles:
            return String(localized: "Nel backup mancano dei file. Ripeti la copia della cartella per intero.")
        case .sizeMismatch:
            return String(localized: "Alcuni file del backup sono incompleti: la copia è stata interrotta.")
        case .restoreAlreadyStaged:
            return String(localized: "Un ripristino è già pronto: chiudi Sonance dal selettore delle app e riaprila.")
        }
    }
}

/// The answer of `BackupEngine.inspect`.
enum BackupInspectionResult: Sendable, Equatable {
    case ok(BackupInspection)
    case refused(BackupFailure)
}

/// What `RestoreApplier.applyPendingRestoreIfAny` did at launch. Counts only.
enum RestoreApplyResult: Sendable, Equatable {
    /// No restore was waiting.
    case nothingPending
    /// A `Restore/` folder without the `ready` marker (staging that was cut short) was deleted.
    case discardedIncomplete
    case applied(audioMoved: Int, coversReplaced: Bool, databaseReplaced: Bool, settingsApplied: Bool)
    /// A step failed; `Restore/` and its `ready` marker stay, so the next launch runs the remaining steps again.
    case failed(step: String)
}

/// Errors inside the engine, mapped to a `BackupFailure` at its edge.
enum BackupEngineError: Error, Sendable {
    case failure(BackupFailure)
}

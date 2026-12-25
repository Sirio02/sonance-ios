import Foundation
import Observation
import SonanceData

/// Opens the library database at launch, off the main actor (ADR 0022: `Application Support/Library/`,
/// ADR 0029: migrations run on open). Holds the store for the import (slice 4.2) and the library screens (4.4).
@MainActor
@Observable
final class LibraryHost {
    static let shared = LibraryHost()

    private(set) var store: LibraryStore?
    /// One line for the Diagnostics report: schema version and track count, or the error kind. No paths.
    private(set) var summary: String = "in apertura"
    /// Bumped whenever the library content may have changed (import batch, recognition, review edit): the library
    /// screens reload when it changes (ADR 0032 #2).
    private(set) var revision: Int = 0
    /// Called after every bump: the player reads its tracks again (`SonanceApp`).
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    private var started: Bool = false
    /// The pending recount of `summary` (one at a time, a couple of seconds after a change).
    private var recountTask: Task<Void, Never>?

    private init() {}

    /// Writes the preferences of a staged restore (ADR 0033 #3). Call first in `SonanceApp.init`, before any model
    /// reads UserDefaults (the disc pressing, the theme), so the restored look shows from the first frame.
    static func applyPendingRestoreSettings() {
        if let layout: LibraryLayout = LibraryLayout.current {
            RestoreApplier.applyPendingSettingsEarly(layout: layout)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        let opening: Task<(LibraryStore, Int, RestoreApplyResult), Error> = Task.detached(priority: .utility) {
            try await LibraryHost.open()
        }
        Task { @MainActor [weak self] in
            do {
                let (store, tracks, restore): (LibraryStore, Int, RestoreApplyResult) = try await opening.value
                self?.store = store
                self?.noteChange()
                self?.summary = "schema v\(LibrarySchema.latestVersion) · \(tracks) brani"
                DiagLog.log("library open schema=\(LibrarySchema.latestVersion) tracks=\(tracks)")
                BackupCoordinator.shared.restoreApplied(restore, tracks: tracks)
                ImportCoordinator.shared.storeOpened(store)  // slice 4.2: resume imports, scan the Documents inbox
                RecognitionCoordinator.shared.storeOpened(store)  // slice 4.3: recognize pending tracks
                await TrackRatings.shared.storeOpened(store)  // slice 5.3a: liked and disliked tracks
                await ListenRecorder.refreshSummary(store)
                LoudnessCoordinator.shared.storeOpened(store)  // slice 7.4: measure what the tags do not say
                await DiscoverKeeper.shared.start()  // slice 8.3: records being added go on
            } catch {
                let text: String = LibraryHost.describe(error)
                if error is RestoreOpenError { BackupCoordinator.shared.restoreApplied(.failed(step: "database"), tracks: 0) }
                self?.summary = "ERRORE \(text)"
                DiagLog.log("library open failed: \(text)")
            }
        }
    }

    func noteChange() {
        revision &+= 1
        scheduleRecount()
        onChange?()
    }

    /// Keeps the Diagnostics "Libreria" line current: the track count is read again off the main actor, at most once
    /// every 2 s however many changes arrive (an import batch, recognition pages).
    private func scheduleRecount() {
        guard recountTask == nil, let store: LibraryStore = store else { return }
        recountTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            let tracks: Int? = try? await store.trackCount()
            await LyricsLibrary.shared.reload()  // the marks of deleted tracks go
            guard let self else { return }
            self.recountTask = nil
            if let tracks: Int = tracks {
                self.summary = "schema v\(LibrarySchema.latestVersion) · \(tracks) brani"
            }
        }
    }

    /// SQLite and migration errors carry codes and SQLite's own message (never bound values or paths). Anything
    /// else (FileManager's CocoaError includes the file path in its description) is reduced to domain and code.
    nonisolated private static func describe(_ error: Error) -> String {
        if let sqlite = error as? SQLiteError { return sqlite.description }
        if let migration = error as? MigrationError { return String(describing: migration) }
        if let library = error as? LibraryError { return String(describing: library) }
        if let restore = error as? RestoreOpenError { return String(describing: restore) }
        let bridged: NSError = error as NSError
        return "\(bridged.domain) \(bridged.code)"
    }

    nonisolated private static func open() async throws -> (LibraryStore, Int, RestoreApplyResult) {
        // The same paths as before: `Application Support/Library/sonance.sqlite` (see `LibraryLayout.standard()`).
        let layout: LibraryLayout = try LibraryLayout.standard()
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
        // A restore staged by the previous run is applied here, before anything opens the database (ADR 0033 #3).
        let restore: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout)
        // A failed restore step leaves the old database untouched (atomic swap): it opens as it was. Without one, opening
        // would create an empty library next to a staged restore, so the open is refused instead.
        if case .failed(let step) = restore, !FileManager.default.fileExists(atPath: layout.databaseURL.path(percentEncoded: false)) {
            throw RestoreOpenError.notApplied(step: step)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: layout.databaseURL)
        let tracks: Int = try await store.trackCount()
        return (store, tracks, restore)
    }
}

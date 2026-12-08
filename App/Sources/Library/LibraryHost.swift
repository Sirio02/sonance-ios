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
    private var started: Bool = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let opening: Task<(LibraryStore, Int), Error> = Task.detached(priority: .utility) {
            try await LibraryHost.open()
        }
        Task { @MainActor [weak self] in
            do {
                let (store, tracks): (LibraryStore, Int) = try await opening.value
                self?.store = store
                self?.noteChange()
                self?.summary = "schema v\(LibrarySchema.latestVersion) · \(tracks) brani"
                DiagLog.log("library open schema=\(LibrarySchema.latestVersion) tracks=\(tracks)")
                ImportCoordinator.shared.storeOpened(store)  // slice 4.2: resume imports, scan the Documents inbox
                RecognitionCoordinator.shared.storeOpened(store)  // slice 4.3: recognize pending tracks
            } catch {
                let text: String = LibraryHost.describe(error)
                self?.summary = "ERRORE \(text)"
                DiagLog.log("library open failed: \(text)")
            }
        }
    }

    func noteChange() {
        revision &+= 1
    }

    /// SQLite and migration errors carry codes and SQLite's own message (never bound values or paths). Anything
    /// else (FileManager's CocoaError includes the file path in its description) is reduced to domain and code.
    nonisolated private static func describe(_ error: Error) -> String {
        if let sqlite = error as? SQLiteError { return sqlite.description }
        if let migration = error as? MigrationError { return String(describing: migration) }
        if let library = error as? LibraryError { return String(describing: library) }
        let bridged: NSError = error as NSError
        return "\(bridged.domain) \(bridged.code)"
    }

    nonisolated private static func open() async throws -> (LibraryStore, Int) {
        let support: URL = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let directory: URL = support.appending(path: "Library", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store: LibraryStore = try LibraryStore(databaseURL: directory.appending(path: "sonance.sqlite"))
        let tracks: Int = try await store.trackCount()
        return (store, tracks)
    }
}

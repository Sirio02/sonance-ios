import Foundation
import Observation
import SonanceCore
import SonanceData

/// The UI's door to recognition (slice 4.3, ADR 0031 #6): starts the `Recognizer` when the library opens, kicks it
/// after every import batch and at foreground, stops it in the background, and keeps the Diagnostics line and the
/// review count. Everything heavy runs in the `Recognizer` actor.
@MainActor
@Observable
final class RecognitionCoordinator {
    static let shared: RecognitionCoordinator = RecognitionCoordinator()

    /// "Riconoscimento: N auto · N da verificare · N Inbox · N in attesa · busy N" (counts only).
    private(set) var summary: String = "Riconoscimento: non avviato"
    /// Tracks in the review list "Da rivedere" (inbox + da verificare).
    private(set) var reviewCount: Int = 0

    private var recognizer: Recognizer? = nil
    /// The library store once open (the review actions use it).
    private(set) var libraryStore: LibraryStore? = nil
    private var observing: Task<Void, Never>? = nil
    private var session: Recognizer.Session = Recognizer.Session()
    private var lastCounts: RecognitionCounts? = nil
    /// Pending coalesced library refresh (at most one per `libraryRefreshInterval` while recognition runs).
    private var libraryRefresh: Task<Void, Never>? = nil
    static let libraryRefreshInterval: Duration = .seconds(5)

    private init() {}

    /// Called once by `LibraryHost` when the database is open.
    func storeOpened(_ store: LibraryStore) {
        if recognizer != nil { return }
        let layout: LibraryLayout
        do {
            layout = try LibraryLayout.standard()
        } catch {
            DiagLog.log("recognition: library folder not available")
            return
        }
        let version: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        let created: Recognizer = Recognizer(store: store, layout: layout, version: version)
        recognizer = created
        self.libraryStore = store
        observing = Task { [weak self] in
            for await update: Recognizer.Session in created.updates {
                guard let self else { return }
                // A downloaded cover changes no count: the screens still need to reload.
                if update.covers != self.session.covers { self.scheduleLibraryRefresh() }
                self.session = update
                self.refreshCounts()
            }
        }
        refreshCounts()
        Task { await created.kick() }
        // Cover files no album points at any more (merged or deleted albums), off the main actor.
        Task.detached(priority: .utility) {
            guard let kept: Set<String> = try? await store.albumCoverFiles() else { return }
            let removed: Int = layout.pruneCovers(keeping: kept)
            if removed > 0 { DiagLog.log("covers pruned=\(removed)") }
        }
    }

    /// Bumps `LibraryHost.revision` at most once per interval: recognition changes ~1 track a second, and every bump
    /// reloads the library screens (ADR 0032 #2).
    func scheduleLibraryRefresh() {
        if libraryRefresh != nil { return }
        libraryRefresh = Task { [weak self] in
            try? await Task.sleep(for: RecognitionCoordinator.libraryRefreshInterval)
            guard let self else { return }
            self.libraryRefresh = nil
            LibraryHost.shared.noteChange()
        }
    }

    /// New tracks may be waiting: after an import batch, when a switch turns on, after a review edit.
    func kick() {
        guard let recognizer: Recognizer = recognizer else { return }
        Task { await recognizer.kick() }
    }

    /// A restore is about to be staged (ADR 0033 #3): cancels the request in flight; nothing starts again while
    /// `RestoreGate` is closed, and `sceneDidBecomeActive` continues once it opens.
    func suspendForRestore() async {
        guard let recognizer: Recognizer = recognizer else { return }
        await recognizer.enteredBackground()
    }

    func sceneDidBecomeActive() {
        guard let recognizer: Recognizer = recognizer else { return }
        Task { await recognizer.becameActive() }
    }

    func sceneDidEnterBackground() {
        guard let recognizer: Recognizer = recognizer else { return }
        Task { await recognizer.enteredBackground() }
    }

    /// Re-reads the counts (after the recognizer's updates and after a review edit).
    func refreshCounts() {
        guard let store: LibraryStore = libraryStore else { return }
        Task { [weak self] in
            guard let counts: RecognitionCounts = try? await store.recognitionCounts(now: LibraryClock.nowMilliseconds())
            else { return }
            self?.apply(counts)
        }
    }

    private func apply(_ counts: RecognitionCounts) {
        // Recognition rewrites titles and artists: the library screens reload (coalesced) when the counts moved.
        // The first counts only seed the comparison: opening the store already bumped the revision.
        if let previous: RecognitionCounts = lastCounts, previous != counts { scheduleLibraryRefresh() }
        lastCounts = counts
        reviewCount = counts.inbox + counts.toVerify
        let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
        let off: String = settings.canRecognize ? "" : " · ricerche online disattivate"
        summary = "Riconoscimento: \(counts.autoAccepted) auto · \(counts.toVerify) da verificare · \(counts.inbox) Inbox"
            + " · \(counts.userConfirmed) confermati · \(counts.pending) in attesa · busy \(session.deferred)"
            + " · copertine \(session.covers)" + off
    }
}

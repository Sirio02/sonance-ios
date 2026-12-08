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
                self?.session = update
                self?.refreshCounts()
            }
        }
        refreshCounts()
        Task { await created.kick() }
    }

    /// New tracks may be waiting: after an import batch, when a switch turns on, after a review edit.
    func kick() {
        guard let recognizer: Recognizer = recognizer else { return }
        Task { await recognizer.kick() }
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
            guard let counts: RecognitionCounts = try? await store.recognitionCounts(now: StoreResponseCache.nowMs())
            else { return }
            self?.apply(counts)
        }
    }

    private func apply(_ counts: RecognitionCounts) {
        // Recognition rewrites titles and artists: the library screens reload when the counts moved.
        if counts != lastCounts {
            lastCounts = counts
            LibraryHost.shared.noteChange()
        }
        reviewCount = counts.inbox + counts.toVerify
        let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
        let off: String = settings.canRecognize ? "" : " · ricerche online disattivate"
        summary = "Riconoscimento: \(counts.autoAccepted) auto · \(counts.toVerify) da verificare · \(counts.inbox) Inbox"
            + " · \(counts.userConfirmed) confermati · \(counts.pending) in attesa · busy \(session.deferred)"
            + " · copertine \(session.covers)" + off
    }
}

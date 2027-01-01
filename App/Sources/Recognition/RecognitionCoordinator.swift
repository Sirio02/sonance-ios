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
    /// What the worker is doing now (slice 4.5b): the Home status card and the Diagnostics line read it. Changes at
    /// most about twice a second while tracks are recognized.
    private(set) var activity: RecognitionActivity = .idle
    /// Tracks still `pending` (due now or waiting for a retry), from the latest counts.
    private(set) var pendingCount: Int = 0
    /// A paused run can be retried by hand now (no provider Retry-After deadline running). The card disables
    /// "Riprova ora" otherwise.
    private(set) var canRetryNow: Bool = false
    /// Moving average of the wall seconds per recognized track over the last ~20 tracks of this launch; nil until known.
    private(set) var averageSecondsPerTrack: Double? = nil

    private var recognizer: Recognizer? = nil
    /// The library store once open (the review actions use it).
    private(set) var libraryStore: LibraryStore? = nil
    /// "Cerca di nuovo", once the library is open.
    @ObservationIgnored private(set) var lookup: TrackLookup? = nil
    private var observing: Task<Void, Never>? = nil
    private var session: Recognizer.Session = Recognizer.Session()
    private var lastCounts: RecognitionCounts? = nil
    private var statusObserving: Task<Void, Never>? = nil
    private var recognizerStatus: Recognizer.Status = Recognizer.Status(activity: .idle, averageSecondsPerTrack: nil, canRetryNow: false)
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
        lookup = TrackLookup(store: store, queue: created.queue)
        AlbumCatalog.shared.configure(store: store, queue: created.queue)
        DiscoverCatalog.shared.configure(store: store, queue: created.queue)
        LyricsLibrary.shared.configure(store: store, queue: created.queue)
        ArtistCatalog.shared.configure(store: store, queue: created.queue, layout: layout)
        observing = Task { [weak self] in
            for await update: Recognizer.Session in created.updates {
                guard let self else { return }
                // A downloaded cover or an enriched album changes no count: the screens still need to reload.
                if update.covers != self.session.covers || update.enriched != self.session.enriched {
                    self.scheduleLibraryRefresh()
                }
                self.session = update
                self.refreshCounts()
            }
        }
        statusObserving = Task { [weak self] in
            for await status: Recognizer.Status in created.statusUpdates {
                guard let self else { return }
                self.recognizerStatus = status
                self.noteAverage(status.averageSecondsPerTrack)
                self.recomputeActivity()
            }
        }
        refreshCounts()
        Task { await created.kick() }
        // Cover files no album, artist or playlist points at any more (merged or deleted albums, replaced photos), off the
        // main actor.
        Task.detached(priority: .utility) {
            guard let covers: Set<String> = try? await store.albumCoverFiles(),
                let photos: [String] = try? await store.ownArtistPhotoFiles(),
                let playlists: [String] = try? await store.playlistCoverFiles()
            else { return }
            let removed: Int = layout.pruneCovers(keeping: covers.union(photos).union(playlists))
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
        recomputeActivity()
        refreshCounts()  // new tracks may have arrived: the status card must not wait for the first page
        Task { await recognizer.kick() }
    }

    /// The cover of a MusicBrainz match the user confirmed, fetched by the recognizer (it owns the provider queue).
    /// Not awaited: the review screen goes on, and the library screens reload when the cover arrives.
    func fetchCoverForConfirmed(trackID: Int64, releaseGroup: String) {
        guard let recognizer: Recognizer = recognizer else { return }
        Task { await recognizer.fetchCoverForConfirmed(trackID: trackID, releaseGroup: releaseGroup) }
    }

    /// "Riprova ora": ends a pause and runs again (the same as coming back to the foreground).
    func retryNow() {
        guard let recognizer: Recognizer = recognizer else { return }
        Task { await recognizer.retryNow() }
    }

    /// A restore is about to be staged (ADR 0033 #3): cancels the request in flight; nothing starts again while
    /// `RestoreGate` is closed, and `sceneDidBecomeActive` continues once it opens.
    func suspendForRestore() async {
        guard let recognizer: Recognizer = recognizer else { return }
        await recognizer.enteredBackground()
    }

    func sceneDidBecomeActive() {
        guard let recognizer: Recognizer = recognizer else { return }
        recomputeActivity()  // the switches may have changed in Settings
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
        pendingCount = counts.pending
        rebuildSummary()
        recomputeActivity()
    }

    private func rebuildSummary() {
        guard let counts: RecognitionCounts = lastCounts else { return }
        let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
        let off: String = settings.canRecognize ? "" : " · ricerche online disattivate"
        var average: String = ""
        if let seconds: Double = averageSecondsPerTrack {
            average = " · media " + String(format: "%.1f", seconds) + " s/brano"
        }
        summary = "Riconoscimento: \(counts.autoAccepted) auto · \(counts.toVerify) da verificare · \(counts.inbox) Inbox"
            + " · \(counts.userConfirmed) confermati\(RecognitionCoordinator.confirmedDetail(counts)) · \(counts.pending) in attesa · busy \(session.deferred)"
            + " · copertine \(session.covers) · arricchiti \(session.enriched)" + average + off
    }

    /// " (30 primo candidato, 2 altro, ...)", or "" when nothing was confirmed.
    static func confirmedDetail(_ counts: RecognitionCounts) -> String {
        if counts.userConfirmed == 0 { return "" }
        let named: [(RecognitionConfirmation, String)] = [
            (.topCandidate, "primo candidato"), (.otherCandidate, "altro candidato"), (.typed, "scritti"),
            (.folder, "da cartella"), (.alias, "ricordati"),
        ]
        var parts: [String] = []
        var recorded: Int = 0
        for (kind, label) in named {
            let number: Int = counts.confirmedBy[kind] ?? 0
            recorded += number
            if number > 0 { parts.append("\(number) \(label)") }
        }
        if counts.userConfirmed > recorded { parts.append("\(counts.userConfirmed - recorded) non registrati") }
        return " (" + parts.joined(separator: ", ") + ")"
    }

    /// Keeps the published average and the Diagnostics line in step (the line only changes when the shown tenth does).
    private func noteAverage(_ seconds: Double?) {
        let before: String? = averageSecondsPerTrack.map { (value: Double) -> String in String(format: "%.1f", value) }
        let after: String? = seconds.map { (value: Double) -> String in String(format: "%.1f", value) }
        averageSecondsPerTrack = seconds
        if before != after { rebuildSummary() }
    }

    /// Joins the worker's status with the pending count and the switches: nothing pending is `idle` whatever the
    /// worker says; pending tracks with the online switches off are `disabled`.
    private func recomputeActivity() {
        let next: RecognitionActivity
        if pendingCount == 0 {
            next = .idle
        } else if !RecognitionSettings.current().canRecognize {
            next = .disabled
        } else {
            next = recognizerStatus.activity
        }
        if next != activity { activity = next }
        if recognizerStatus.canRetryNow != canRetryNow { canRetryNow = recognizerStatus.canRetryNow }
    }
}

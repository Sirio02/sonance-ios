import Foundation
import Observation
import SonanceAudio
import SonanceCore
import SonanceData

/// "Volume uniforme" (ADR 0050, back with ADR 0067): the gain each track plays with, and the measuring of the tracks whose tags do not
/// say it. What plays now and next comes first, then the newest. One track at a time, at low priority, only with the switch on
/// and the app in front; a stored measure is never taken again, so the work resumes by itself. Logs carry counts only.
@MainActor
@Observable
final class LoudnessCoordinator {
    static let shared: LoudnessCoordinator = LoudnessCoordinator()

    /// Not `sound.evenVolume`, the key of the releases up to #66: a value left there must not switch it on.
    nonisolated static let key: String = "sound.alignedVolume"

    nonisolated static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    /// Tracks still to be measured; nil until counted.
    private(set) var pending: Int? = nil
    private(set) var isMeasuring: Bool = false

    @ObservationIgnored private var store: LibraryStore? = nil
    @ObservationIgnored private var inFront: Bool = true
    /// The self-test measures the phone: nothing else may work meanwhile.
    @ObservationIgnored private var isHeld: Bool = false
    @ObservationIgnored private var work: Task<Void, Never>? = nil
    /// What the player holds: before all the others. It stays until the player holds something else, so a run that was stopped
    /// takes nothing away from the next one.
    @ObservationIgnored private var urgent: [Int64] = []
    /// Something was asked for while a run was at work: it may have been past its last look at the store.
    @ObservationIgnored private var isAskedAgain: Bool = false
    /// Files that could not be read since launch: tried again at the next one, never stored as measured.
    @ObservationIgnored private var unreadable: Set<Int64> = []

    private init() {}

    // MARK: Gains

    /// The linear gain of each track, for the engine. Empty with the switch off: the engine leaves the samples alone.
    func gains(for asked: [Int64]) async -> [Int64: Float] {
        let trackIDs: [Int64] = asked.filter { (id: Int64) -> Bool in !GuestTrack.isGuest(id) }
        // The host's store: at launch the player may ask before `storeOpened` has come here.
        guard LoudnessCoordinator.isOn(), let store: LibraryStore = LibraryHost.shared.store, !trackIDs.isEmpty,
            let facts: [Int64: LoudnessFacts] = try? await store.loudnessFacts(ids: trackIDs)
        else { return [:] }
        return facts.mapValues { (known: LoudnessFacts) -> Float in
            LoudnessCoordinator.linear(LoudnessRules.gainDB(known))
        }
    }

    nonisolated static func linear(_ decibels: Double) -> Float {
        decibels == 0 ? 1 : Float(pow(10, decibels / 20))
    }

    /// These tracks left the library: they are not "non leggibili" any more.
    func forget(_ trackIDs: Set<Int64>) { unreadable.subtract(trackIDs) }

    // MARK: Life

    /// Called once by `LibraryHost` when the database is open.
    func storeOpened(_ store: LibraryStore) {
        self.store = store
        kick()
    }

    /// What the player holds and what comes next: measured before the rest.
    func measureFirst(_ trackIDs: [Int64]) {
        guard LoudnessCoordinator.isOn() else { return }
        urgent = trackIDs.filter { (id: Int64) -> Bool in !GuestTrack.isGuest(id) }
        kick()
    }

    /// The switch changed, tracks were imported, or the app came to the front.
    func kick() {
        guard LoudnessCoordinator.isOn(), LibraryDemo.mode == nil else {
            stop()
            return
        }
        guard inFront, !isHeld, !RestoreGate.isPending, let store else { return }
        if work != nil {
            isAskedAgain = true
            return
        }
        isMeasuring = true
        work = Task(priority: .utility) { [weak self] in
            await self?.measureAll(store)
            // A task that was cancelled has already been replaced, or nobody wants one.
            guard let self, !Task.isCancelled else { return }
            self.work = nil
            self.isMeasuring = false
            if self.isAskedAgain {
                self.isAskedAgain = false
                self.kick()
            }
        }
    }

    func sceneChanged(inFront: Bool) {
        self.inFront = inFront
        if inFront { kick() } else { stop() }
    }

    func hold(_ held: Bool) {
        isHeld = held
        if held { stop() } else { kick() }
    }

    private func stop() {
        work?.cancel()
        work = nil
        isMeasuring = false
        isAskedAgain = false
    }

    // MARK: Measuring

    private func measureAll(_ store: LibraryStore) async {
        guard let layout: LibraryLayout = LibraryLayout.current else { return }
        var measured: Int = 0
        while !Task.isCancelled, !RestoreGate.isPending {
            let count: Int? = try? await store.pendingLoudnessCount()
            if Task.isCancelled { return }
            pending = count ?? pending
            let asked: [Int64] = urgent
            var jobs: [LoudnessJob] = asked.isEmpty ? [] : ((try? await store.loudnessJobs(ids: asked)) ?? [])
                .filter { (job: LoudnessJob) -> Bool in !unreadable.contains(job.trackID) }
            if jobs.isEmpty {
                // The unreadable ones stay at the head of the list: ask for enough to see past them.
                jobs = ((try? await store.loudnessJobs(limit: 20 + unreadable.count)) ?? [])
                    .filter { (job: LoudnessJob) -> Bool in !unreadable.contains(job.trackID) }
            }
            if jobs.isEmpty {
                if urgent == asked { break }
                continue  // asked for meanwhile
            }
            for job: LoudnessJob in jobs {
                // Asked for meanwhile: those come first.
                if Task.isCancelled || RestoreGate.isPending || urgent != asked { break }
                let url: URL = layout.audioURL(contentHash: job.contentHash, fileExtension: job.fileExtension)
                do {
                    let reading: LoudnessReading = try await LoudnessProbe.measure(url: url)
                    if Task.isCancelled || RestoreGate.isPending { break }
                    try await store.saveLoudness(trackID: job.trackID, lufs: reading.lufs, peak: reading.peak)
                    measured += 1
                    PlayerModel.shared.trackMeasured(job.trackID)
                } catch is CancellationError {
                    break
                } catch {
                    // Deleted meanwhile (ADR 0056).
                    if let gone: Bool = try? await store.track(id: job.trackID) == nil, gone { continue }
                    // A missing file. The error may carry the path: only its code.
                    unreadable.insert(job.trackID)
                    DiagLog.log("loudness: not measured (\((error as NSError).code))")
                }
            }
        }
        if measured > 0 { DiagLog.log("loudness: measured=\(measured)") }
        if !Task.isCancelled { pending = (try? await store.pendingLoudnessCount()) ?? pending }
    }

    /// The Diagnostics line: counts only.
    var summary: String {
        guard LoudnessCoordinator.isOn() else { return "Volume uniforme: spento" }
        let left: String = pending.map { (count: Int) -> String in "\(count)" } ?? "?"
        return "Volume uniforme: acceso · da misurare \(left) · non leggibili \(unreadable.count)"
    }
}

import Foundation
import QuartzCore
import SonanceCore
import SonanceData

/// Counts what is listened to (ADR 0048): follows the current entry of the player's queue, stores a listen as soon as it
/// is one, a skip when the user leaves early. On the phone only; logs never say which track.
@MainActor
final class ListenRecorder {
    /// Where the current track is; `loops`: the engine repeats it without telling.
    struct Place {
        let position: Double
        let duration: Double
        let loops: Bool
    }

    /// The row of a stored listen: the final time may come before the store has answered with its ID.
    @MainActor private final class StoredEvent {
        var id: Int64?
    }

    /// The Diagnostics line: counts only.
    private(set) static var summary: String = "Ascolti: non letti"

    var place: (() -> Place)?

    private var meter: ListenMeter = ListenMeter()
    private var isPlaying: Bool = false
    private var event: StoredEvent = StoredEvent()
    private var waiting: Task<Void, Never>?
    private var loop: LoopWatch = LoopWatch()
    /// One write after the other: a final time never overtakes its listen.
    private var writes: Task<Void, Never>?

    /// The queue's current entry, called whenever it may have changed (the same entry goes on). Nil: the queue is empty.
    /// An entry that takes the place of another is the user's choice, unless `ended` was called before.
    /// A guest (a track of "Scopri") leaves no trace: for the listens it is as if nothing were there.
    func follow(_ current: QueueEntry?, duration: Double?) {
        let entry: QueueEntry? = current.flatMap { (entry: QueueEntry) -> QueueEntry? in
            GuestTrack.isGuest(entry.trackID) ? nil : entry
        }
        if let entry, meter.pass?.entryID == entry.entryID {
            meter.setDuration(duration)
        } else {
            finish(.left)
            guard let entry else { return }
            meter.begin(entryID: entry.entryID, trackID: entry.trackID, duration: duration)
            meter.setPlaying(isPlaying, now: CACurrentMediaTime(), date: LibraryClock.nowMilliseconds())
        }
        schedule()
    }

    /// The current track played to its end: what follows is not the user leaving it.
    func ended() { finish(.ended) }

    func interrupt() { finish(.interrupted) }

    func setPlaying(_ playing: Bool) {
        checkLoop()
        isPlaying = playing
        meter.setPlaying(playing, now: CACurrentMediaTime(), date: LibraryClock.nowMilliseconds())
        // The app may be closed while paused, and the check that was due is cancelled below.
        if !playing, !storeIfListen(), let pass: ListenMeter.Pass = meter.pass, pass.isListen { storeTime(of: pass) }
        schedule()
    }

    /// The player's speed: a listen is so many seconds of music, whatever time they take.
    func setSpeed(_ speed: Double) {
        meter.setSpeed(speed, now: CACurrentMediaTime())
        schedule()
    }

    /// The position may have moved in a way the clock does not know (a scratch, a seek about to come, another repeat mode).
    func placeChanged() {
        checkLoop()
        schedule()
    }

    /// The user moved the position (a seek): going back is not a new pass.
    func jumped() {
        loop.jumped()
        schedule()
    }

    private func finish(_ ending: ListenMeter.Ending) {
        switch meter.end(ending, now: CACurrentMediaTime()) {
        case .nothing: break
        case .finalTime(let pass): storeTime(of: pass)
        case .listen(let pass): store(pass, isListen: true)
        case .skip(let pass): store(pass, isListen: false)
        }
        event = StoredEvent()
        loop.jumped()
        waiting?.cancel()
        waiting = nil
    }

    /// The track being counted (tests).
    var countedTrackID: Int64? { return meter.pass?.trackID }

    // MARK: Waiting

    private func schedule() {
        waiting?.cancel()
        waiting = nil
        guard isPlaying, meter.pass != nil else { return }
        var wait: Double? = meter.secondsUntilListen(now: CACurrentMediaTime())
        if let place: Place = place?(), place.loops, place.duration > 0 {
            let look: Double = min(1, max(0.1, place.duration / (4 * max(meter.speed, 1))))
            wait = min(wait ?? look, look)
        }
        guard let seconds: Double = wait else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.02))
            guard let self, !Task.isCancelled else { return }
            self.checkLoop()
            self.storeIfListen()
            self.schedule()
        }
    }

    /// Stores the pass the first time it is a listen; true then.
    @discardableResult
    private func storeIfListen() -> Bool {
        guard let pass: ListenMeter.Pass = meter.becameListen(now: CACurrentMediaTime()) else { return false }
        store(pass, isListen: true)
        return true
    }

    /// A track that repeats itself and has started again: the pass before is over, a new one begins.
    private func checkLoop() {
        guard let pass: ListenMeter.Pass = meter.pass, let place: Place = place?(), place.loops else {
            loop.jumped()
            return
        }
        guard loop.moved(to: place.position, duration: place.duration) else { return }
        finish(.ended)
        meter.begin(entryID: pass.entryID, trackID: pass.trackID, duration: pass.duration)
        meter.setPlaying(isPlaying, now: CACurrentMediaTime(), date: LibraryClock.nowMilliseconds())
    }

    // MARK: Storing

    private func store(_ pass: ListenMeter.Pass, isListen: Bool) {
        guard let startedAt: Int64 = pass.startedAt else { return }
        let slot: StoredEvent = event
        let heard: Int64 = ListenRecorder.milliseconds(pass.heard)
        write { (store: LibraryStore) in
            slot.id = try await store.recordPlay(
                trackID: pass.trackID, startedAt: startedAt, heardMs: heard, isListen: isListen)
            DiagLog.log("plays: \(isListen ? "listen" : "skip") stored")
            await ListenRecorder.refreshSummary(store)
            PlaylistLibrary.shared.noteListening()
        }
    }

    private func storeTime(of pass: ListenMeter.Pass) {
        let slot: StoredEvent = event
        let heard: Int64 = ListenRecorder.milliseconds(pass.heard)
        write { (store: LibraryStore) in
            if let id: Int64 = slot.id { try await store.updatePlay(id: id, heardMs: heard) }
        }
    }

    private func write(_ action: @escaping @MainActor (LibraryStore) async throws -> Void) {
        let before: Task<Void, Never>? = writes
        writes = Task {
            await before?.value
            guard let store: LibraryStore = LibraryHost.shared.store, !RestoreGate.isPending else { return }
            do {
                try await action(store)
            } catch {
                DiagLog.log("plays: write FAILED (\((error as NSError).code))")
            }
        }
    }

    static func refreshSummary(_ store: LibraryStore) async {
        guard let counts: (listens: Int, skips: Int) = try? await store.playEventCounts() else { return }
        summary = "Ascolti: \(counts.listens) · salti \(counts.skips)"
    }

    private static func milliseconds(_ seconds: Double) -> Int64 {
        return Int64((min(max(seconds, 0), 1_000_000) * 1_000).rounded())
    }
}

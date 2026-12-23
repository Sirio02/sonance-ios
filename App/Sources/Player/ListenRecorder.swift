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
    /// The monotonic time by which a looping track has started again.
    private var loopDue: Double?
    /// One write after the other: a final time never overtakes its listen.
    private var writes: Task<Void, Never>?

    /// The queue's current entry, called whenever it may have changed (the same entry goes on). Nil: the queue is empty.
    /// An entry that takes the place of another is the user's choice, unless `ended` was called before.
    func follow(_ entry: QueueEntry?, duration: Double?) {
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
        isPlaying = playing
        meter.setPlaying(playing, now: CACurrentMediaTime(), date: LibraryClock.nowMilliseconds())
        // The app may be closed while paused.
        if !playing, let pass: ListenMeter.Pass = meter.pass, pass.isListen { storeTime(of: pass) }
        schedule()
    }

    /// A seek, a scratch or another repeat mode: a loop is due at another time.
    func placeChanged() { schedule() }

    private func finish(_ ending: ListenMeter.Ending) {
        switch meter.end(ending, now: CACurrentMediaTime()) {
        case .nothing: break
        case .finalTime(let pass): storeTime(of: pass)
        case .listen(let pass): store(pass, isListen: true)
        case .skip(let pass): store(pass, isListen: false)
        }
        event = StoredEvent()
        waiting?.cancel()
        waiting = nil
    }

    // MARK: Waiting

    private func schedule() {
        waiting?.cancel()
        waiting = nil
        loopDue = nil
        guard isPlaying, meter.pass != nil else { return }
        let now: Double = CACurrentMediaTime()
        var wait: Double? = meter.secondsUntilListen(now: now)
        if let place: Place = place?(), place.loops, place.duration > 0 {
            let left: Double = max(0, place.duration - place.position) + 0.3
            loopDue = now + left
            wait = min(wait ?? left, left)
        }
        guard let seconds: Double = wait else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.02))
            guard let self, !Task.isCancelled else { return }
            self.look()
        }
    }

    private func look() {
        let now: Double = CACurrentMediaTime()
        if let pass: ListenMeter.Pass = meter.becameListen(now: now) { store(pass, isListen: true) }
        if let due: Double = loopDue, now >= due, let place: Place = place?(), place.loops,
            place.position < min(3, place.duration / 2), let pass: ListenMeter.Pass = meter.pass
        {
            finish(.ended)
            meter.begin(entryID: pass.entryID, trackID: pass.trackID, duration: pass.duration)
            meter.setPlaying(true, now: now, date: LibraryClock.nowMilliseconds())
        }
        schedule()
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

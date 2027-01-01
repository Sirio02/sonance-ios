// The decoder: reads `AVAudioFile` into the preallocated slots, off the render thread, and publishes
// windows addressed by absolute track frame (platter-dsp.md sections 8 and 11). It follows the
// platter through the mailbox and keeps:
//  1. a window around the playhead (and around a pending seek / track change target, and the slip mode's ghost);
//  2. the head of the next track when the current window reaches the end of its track
//     (gapless: both are published together, with guard frames across the boundary);
//  3. the previous track's tail for a short while after a crossing (scratching back over it).
// Window contract: a window that holds the playhead is never retired unless another published
// window already holds it with margin.
//
// Jump targets (slice 5.0b). The app's latest target (load, skip, seek) is shared with the engine under a lock
// (`shared`), together with a copy of the latest published table. A target the engine still holds (its jump not
// sent yet) gets a short window first (`jumpBehindSeconds` / `jumpAheadSeconds`), so the jump can be released
// soon; the engine releases it only once that copy holds the target (`isReady`), so the platter never lands
// where nothing is decoded. The full window follows once the platter is there. The target is read again in the
// same locked section that publishes, so a table planned before the target arrived still keeps a published
// window that holds it.
//
// Crossfade (ADR 0040). With a fade of F seconds at the end of the current track, the window that reaches that end and
// the next track's head (F and a second) must both be there when the platter gets to the start of the fade: they are
// asked for F seconds earlier. The render thread names the fade it needs (`FeedExchange.neededFade`): while the
// platter is in it, or just past it, its two windows are never dropped. A track removed from the queue is dropped at
// once, also during a fade: the render thread then lets it fade out with the table it still has.
//
// Cut tracks (ADR 0064). Every frame number here, in the tables and on the render thread counts from the start of the
// cut. Only `read` knows the file: it adds the first frame of the cut, stops at its end and fades the cut edges.
//
// Memory (about 21 MB a window). A round with nothing to publish gives back the slots the published table does
// not name, so between two refills only the windows in use are in memory. A new window goes first into a slot that still
// has its memory, and the next track's head waits for the round after the last window of its track: so the usual course
// of a track never has three whole windows at once.
//
// Threading: in `.background` mode every method runs on a private serial queue (a timer polls
// every 20 ms); in `.synchronous` mode (tests, manual rendering) the caller calls `service()`
// before every render block, which makes offline rendering deterministic. The background timer also
// watches the mailbox for track events (another timeline, the end of the last entry) and for starved frames,
// and tells the engine, which judges them on the main actor; in synchronous mode the engine checks after each
// block. `shared` is the one lock: taken by the main actor and this queue only (both non-real-time), never by the
// render thread, and never held during a decode.

import AVFoundation
import Dispatch
import SonanceCore
import SonanceDSP
import Synchronization

/// `@unchecked Sendable`: every mutable member is touched only on its private serial queue (background mode) or by
/// the single caller of `service()` (synchronous mode), never from two threads at once.
final class PCMFeeder: @unchecked Sendable {
    enum Mode: Sendable {
        case background
        case synchronous
    }

    struct Settings: Sendable {
        /// Window length, seconds of the track's audio (bounded by the slot capacity).
        var windowSeconds: Double = 60
        /// How much of the window lies behind the playhead when it is (re)placed.
        var behindSeconds: Double = 20
        /// Refill when less than this is decoded ahead of the playhead.
        var refillAheadSeconds: Double = 15
        /// Refill when less than this is decoded behind the playhead (reverse scratching).
        var refillBehindSeconds: Double = 5
        /// Keep the previous track's window for this long after a crossing.
        var keepPreviousSeconds: Double = 10
        /// The first window of a held jump target: this much behind it (at most `behindSeconds`) and ahead of it
        /// (within `windowSeconds`). Short, so that the jump is released soon; half of each is what `isReady` asks.
        var jumpBehindSeconds: Double = 1
        var jumpAheadSeconds: Double = 5
        /// Frames per `AVAudioFile.read`.
        var chunkFrames: Int = 32_768
    }

    /// The app's latest target (load, skip, seek), set by the engine on the main actor.
    struct Target: Sendable, Equatable {
        let id: UInt64
        let frame: Double
        let token: UInt64
        /// The engine has not sent the jump yet: the target is planned for whatever the platter does.
        var held: Bool
        /// Mailbox generation when the engine released it (meaningful once `held` is false).
        var generation: UInt64
        /// Its own file failed to open or read (`noteFailure`).
        var failed: Bool = false
    }

    /// Shared by the engine (main actor) and the feeder under `shared`'s lock.
    private struct Shared: Sendable {
        var target: Target?
        /// Copy of the latest published table and its generation.
        var windows: [WindowDescriptor] = []
        var entries: [EntryDescriptor] = []
        var generation: UInt64 = 0
    }

    struct Entry: Sendable {
        let id: UInt64
        let url: URL
        let sampleRate: Double
        /// First frame of the file that plays (ADR 0064); above 0 the start is a cut edge.
        let startFrame: Int
        /// Frame of the track where the cut ends it; nil when it plays to the file's own end. Not `frameCount`, which gets
        /// smaller when the file ends early: that end is the file's, and the fade before the cut stays where it is.
        let cutEnd: Int?
        /// Length of what plays.
        var frameCount: Int
        let channels: Int
        /// Linear gain of every sample read from the file (ADR 0067); 1 leaves them untouched.
        let gain: Float
    }

    /// A window to decode.
    private struct Spec: Equatable {
        let entryIndex: Int
        let start: Int
        let end: Int
    }

    /// One line of the plan, in priority order.
    private enum Need {
        case keep(WindowDescriptor, protected: Bool)
        case decode(Spec)
    }

    /// The previous track as a head guard depends on it: its last frames (same file, same cut, same length, same
    /// gain).
    private struct PreviousKey: Equatable {
        let url: URL
        let startFrame: Int
        let cutEnd: Int?
        let frameCount: Int
        let gain: Float
    }

    /// The next track as a tail guard depends on it: its first frames (same file, same cut, same gain).
    private struct NextKey: Equatable {
        let url: URL
        let startFrame: Int
        let cutEnd: Int?
        let gain: Float
    }

    /// What the guard frames of the window in a slot were made from (`nil`: no neighbour on that side, or the
    /// window does not reach that edge). A window whose entry has other neighbours now (after `splice`) is stale:
    /// it is published without that guard and decoded again.
    private struct GuardSource {
        var previous: PreviousKey? = nil
        var next: NextKey? = nil
    }

    private let exchange: FeedExchange
    private let mailbox: PlatterStateMailbox
    private let settings: Settings
    private let mode: Mode
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?

    /// The app's target and the published table's copy (see the file header).
    private let shared = Mutex<Shared>(Shared())

    // Confined to `queue` (background) or to the caller (synchronous).
    private var entries: [Entry] = []
    private var repeatAll = false
    private var legacyEntries: [Entry] = []
    private var readers: [UInt64: AVAudioFile] = [:]
    /// Separate readers for guard frames, so that window decodes read their file sequentially.
    private var guardReaders: [UInt64: AVAudioFile] = [:]
    private var scratch: AVAudioPCMBuffer?
    /// Per slot: the neighbours its window's guard frames were made from.
    private var guardSources: [GuardSource] = []
    /// Track events (background mode): called with the platter's timeline and that entry's length as decoding
    /// measured it (0: not an entry) whenever the platter enters another timeline or reaches (or leaves) the end
    /// of the last entry. The handler hops to the main actor by itself.
    private var observer: (@Sendable (UInt64, Int) -> Void)?
    private var observedTimeline: UInt64 = 0
    private var observedEnd = false
    /// Starved frames (background mode): called with the render state's counter whenever it changed.
    private var starvedObserver: (@Sendable (UInt64) -> Void)?
    private var observedStarved: UInt64 = 0
    /// Files that could not be opened or read (Diagnostics; any thread).
    let decodeFailures = Atomic<Int>(0)

    init(exchange: FeedExchange, mailbox: PlatterStateMailbox, settings: Settings, mode: Mode) {
        self.exchange = exchange
        self.mailbox = mailbox
        self.settings = settings
        self.mode = mode
        queue = DispatchQueue(label: "sonance.pcm-feeder", qos: .userInitiated)
        guardSources = Array(repeating: GuardSource(), count: exchange.pool.slotCount)
    }

    deinit {
        timer?.cancel()
    }

    // MARK: Control (main thread)

    func start() {
        guard mode == .background, timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(5))
        source.setEventHandler { [weak self] in
            self?.tick()
        }
        source.resume()
        timer = source
    }

    /// Installs the track-event handler (see `observer`). It runs on the feeder's queue, in background mode only.
    func setObserver(_ handler: @escaping @Sendable (UInt64, Int) -> Void) {
        perform { feeder in
            feeder.observer = handler
        }
    }

    /// Replaces the queue without a jump. The entries of `kept` (the platter's track, and the one before it) keep
    /// their identity, their length as corrected by decoding, their windows and their open readers; every other
    /// entry is replaced by `upcoming`. A removed entry stays described (as legacy) while the platter is still in
    /// it, as after `setQueue` (a jump the app asked for may be fading out of it). A window whose guard frames came
    /// from a neighbour that changed is published without that guard and decoded again (`guardsCurrent`).
    func splice(keeping kept: [Entry], upcoming: [Entry], repeatAll newRepeat: Bool) {
        perform { feeder in
            let keptIDs = Set(kept.map { $0.id })
            var newEntries: [Entry] = []
            for entry in kept {
                newEntries.append(feeder.entries.first(where: { $0.id == entry.id }) ?? entry)
            }
            newEntries.append(contentsOf: upcoming)
            let removed: [Entry] = feeder.entries.filter { !keptIDs.contains($0.id) }
            let removedIDs = Set(removed.map { $0.id })
            var legacy: [Entry] = feeder.legacyEntries.filter { !removedIDs.contains($0.id) }
            legacy.append(contentsOf: removed)
            feeder.legacyEntries = legacy
            feeder.entries = newEntries
            feeder.repeatAll = newRepeat
            feeder.readers = feeder.readers.filter { keptIDs.contains($0.key) }
            feeder.guardReaders = feeder.guardReaders.filter { keptIDs.contains($0.key) }
        }
    }

    /// Installs the starved-frames handler (see `starvedObserver`). Background mode only.
    func setStarvedObserver(_ handler: @escaping @Sendable (UInt64) -> Void) {
        perform { feeder in
            feeder.starvedObserver = handler
        }
    }

    /// Replaces the queue. The engine names the target with `setTarget` right after.
    func setQueue(_ newEntries: [Entry], repeatAll newRepeat: Bool) {
        perform { feeder in
            feeder.legacyEntries = feeder.entries
            feeder.entries = newEntries
            feeder.repeatAll = newRepeat
            feeder.readers = [:]
            feeder.guardReaders = [:]
        }
    }

    /// The app's new target, held: planned first (a short window) until `releaseTarget(token:)`. Takes effect at
    /// once (an id the feeder does not know yet waits for its `setQueue`); background mode plans at once too.
    func setTarget(id: UInt64, frame: Double, token: UInt64) {
        shared.withLock { state in
            state.target = Target(id: id, frame: frame, token: token, held: true, generation: 0)
        }
        kick()
    }

    /// The engine sent the target's jump (or gave up waiting). Call after the command is in the ring: the target
    /// stays planned until the platter has published two states since then, with no jump fading, near it.
    func releaseTarget(token: UInt64) {
        let generation = mailbox.read().generation
        shared.withLock { state in
            guard var target = state.target, target.token == token else { return }
            target.held = false
            target.generation = generation
            state.target = target
        }
    }

    /// Whether the latest published table holds target `token` well enough to send its jump: a window of its
    /// entry with half the short window's PCM behind and ahead of it (a track edge needs none), and, when the
    /// target is that close to the end, the next entry's head. With `acknowledged`, also that the render thread
    /// has finished a callback with that table (every later callback reads it or a newer one). Any thread.
    func isReady(token: UInt64, acknowledged: Bool) -> Bool {
        let covered: (ready: Bool, generation: UInt64) = shared.withLock { state in
            guard let target = state.target, target.token == token,
                let entry = state.entries.first(where: { $0.id == target.id })
            else { return (false, 0) }
            let margins = readyMargins(sampleRate: entry.sampleRate)
            let n = entry.frameCount
            let frame = min(max(target.frame, 0), Double(n))
            let holding = state.windows.contains {
                $0.entry == entry.id && $0.frameCount > 0
                    && holds($0, frame: frame, behind: margins.behind, ahead: margins.ahead, trackFrames: n)
            }
            guard holding else { return (false, 0) }
            if Double(n) - frame < margins.ahead && entry.nextID != 0 {
                let head = state.windows.contains { $0.entry == entry.nextID && $0.startFrame <= 0 && $0.frameCount > 0 }
                guard head else { return (false, 0) }
            }
            return (true, state.generation)
        }
        guard covered.ready else { return false }
        return !acknowledged || exchange.acknowledged.load(ordering: .acquiring) >= covered.generation
    }

    /// Background mode: one planning round on the feeder's queue now, instead of at the next timer tick.
    func kick() {
        guard mode == .background else { return }
        queue.async { [self] in
            _ = self.service()
        }
    }

    /// Runs one planning round now, in synchronous mode only.
    func serviceIfSynchronous() {
        if mode == .synchronous { _ = service() }
    }

    /// Frames of PCM behind and ahead of a held target its short window has, and half of each (`isReady`). Pure:
    /// reads constants only, so any thread may call it.
    private func shortWindow(sampleRate rate: Double) -> (behind: Double, length: Double) {
        let behindSeconds = max(min(settings.jumpBehindSeconds, settings.behindSeconds), 0)
        let full = Double(max(min(Int(settings.windowSeconds * rate), exchange.pool.capacity), 1))
        let length = max(min(full, (behindSeconds + max(settings.jumpAheadSeconds, 0)) * rate), 1)
        return (min(behindSeconds * rate, length / 2), length)
    }

    private func readyMargins(sampleRate rate: Double) -> (behind: Double, ahead: Double) {
        let short = shortWindow(sampleRate: rate)
        return (0.5 * short.behind, 0.5 * (short.length - short.behind))
    }

    private func perform(_ work: @escaping @Sendable (PCMFeeder) -> Void) {
        switch mode {
        case .synchronous:
            work(self)
        case .background:
            queue.async { [self] in work(self) }
        }
    }

    /// One timer round (background mode): track events, then planning.
    private func tick() {
        observe()
        service()
    }

    /// Calls the observer when the platter entered another timeline or reached (or left) the end of the last
    /// entry, and the starved observer when the starved count changed. Cheap: one mailbox read, no allocation.
    private func observe() {
        let state = mailbox.read()
        if let starvedObserver, state.starvedFrames != observedStarved {
            observedStarved = state.starvedFrames
            starvedObserver(state.starvedFrames)
        }
        guard let observer else { return }
        let platter = state.platter
        var atEnd = false
        var length = 0
        if let i = index(of: platter.timeline) {
            length = entries[i].frameCount
            if nextIndex(i) == nil { atEnd = platter.playhead >= Double(length) }
        }
        guard platter.timeline != observedTimeline || atEnd != observedEnd else { return }
        observedTimeline = platter.timeline
        observedEnd = atEnd
        observer(platter.timeline, length)
    }

    // MARK: Planning

    private func index(of id: UInt64) -> Int? {
        entries.firstIndex { $0.id == id }
    }

    private func nextIndex(_ i: Int) -> Int? {
        if i + 1 < entries.count { return i + 1 }
        return repeatAll && !entries.isEmpty ? 0 : nil
    }

    private func previousIndex(_ i: Int) -> Int? {
        if i > 0 { return i - 1 }
        return repeatAll && !entries.isEmpty ? entries.count - 1 : nil
    }

    private func windowLength(_ i: Int) -> Int {
        let wanted = Int(settings.windowSeconds * entries[i].sampleRate)
        return max(min(wanted, exchange.pool.capacity), 1)
    }

    /// How much of a window lies behind the playhead when it is placed, frames: never more than a third of it, or a
    /// slot too short for the settings (high sample rates) would leave too little ahead.
    private func behindFrames(_ i: Int) -> Double {
        min(settings.behindSeconds * entries[i].sampleRate, Double(windowLength(i)) / 3)
    }

    /// The window to decode around `frame`.
    private func spec(around frame: Double, entry i: Int) -> Spec {
        let n = entries[i].frameCount
        let length = min(windowLength(i), n)
        var start = Int(frame - behindFrames(i))
        start = min(max(start, 0), max(n - length, 0))
        return Spec(entryIndex: i, start: start, end: min(start + length, n))
    }

    /// The short window for a held jump target (`Settings.jumpBehindSeconds` / `jumpAheadSeconds`).
    private func shortSpec(around frame: Double, entry i: Int) -> Spec {
        let n = entries[i].frameCount
        let short = shortWindow(sampleRate: entries[i].sampleRate)
        let length = min(Int(short.length), n)
        var start = Int(frame - short.behind)
        start = min(max(start, 0), max(n - length, 0))
        return Spec(entryIndex: i, start: start, end: min(start + length, n))
    }

    // MARK: Crossfade (ADR 0040)

    /// The fade from entry `i` into entry `j` for the current setting, as the render thread computes it.
    private func fadeGeometry(from i: Int, to j: Int, seconds: Double) -> CrossfadeGeometry? {
        guard i != j, seconds > 0 else { return nil }
        return CrossfadeGeometry(
            seconds: seconds, outgoingFrames: entries[i].frameCount, outgoingRate: entries[i].sampleRate,
            incomingFrames: entries[j].frameCount, incomingRate: entries[j].sampleRate)
    }

    /// Frames of entry `j` its head window must hold for a fade of `geometry` into it: the fade and a second, as far
    /// as a window and the track allow.
    private func headFrames(_ j: Int, _ geometry: CrossfadeGeometry) -> Int {
        let wanted = Int(geometry.incomingLength + entries[j].sampleRate)
        return min(wanted, min(windowLength(j), entries[j].frameCount))
    }

    /// The published window of entry `i` that holds frames `from ... to` with some margin, the one with current
    /// guards first.
    private func zoneWindow(
        _ published: [WindowDescriptor], entry i: Int, from: Double, to: Double
    ) -> WindowDescriptor? {
        let id: UInt64 = entries[i].id
        let n: Int = entries[i].frameCount
        let margin = 2_048  // more than the render thread asks for
        let candidates: [WindowDescriptor] = published.filter { (w: WindowDescriptor) -> Bool in
            guard w.entry == id, w.frameCount > 0 else { return false }
            let lowOK: Bool = w.startFrame <= 0 || Double(w.startFrame + margin) <= from
            let highOK: Bool = w.endFrame >= n || Double(w.endFrame - margin) >= to
            return lowOK && highOK
        }
        return candidates.first(where: { guardsCurrent($0) }) ?? candidates.first
    }

    private func descriptor(_ i: Int) -> EntryDescriptor {
        let entry = entries[i]
        return EntryDescriptor(
            id: entry.id, sampleRate: entry.sampleRate, frameCount: entry.frameCount,
            nextID: nextIndex(i).map { entries[$0].id } ?? 0,
            previousID: previousIndex(i).map { entries[$0].id } ?? 0)
    }

    /// Whether the guard frames of `w` were made from the neighbours its entry has now (always true for a window
    /// of an entry that is not in the queue).
    private func guardsCurrent(_ w: WindowDescriptor) -> Bool {
        guard let i = index(of: w.entry), w.slot >= 0, w.slot < guardSources.count else { return true }
        let source = guardSources[w.slot]
        if w.startFrame <= 0 && source.previous != previousKey(i) { return false }
        if w.endFrame >= entries[i].frameCount && source.next != nextKey(i) { return false }
        return true
    }

    /// `w` without the guard frames that came from a neighbour its entry no longer has.
    private func withCurrentGuards(_ w: WindowDescriptor) -> WindowDescriptor {
        guard let i = index(of: w.entry), w.slot >= 0, w.slot < guardSources.count else { return w }
        let source = guardSources[w.slot]
        var result = w
        if w.startFrame <= 0 && source.previous != previousKey(i) { result.headGuard = 0 }
        if w.endFrame >= entries[i].frameCount && source.next != nextKey(i) { result.tailGuard = 0 }
        return result
    }

    private func previousKey(_ i: Int) -> PreviousKey? {
        guard let pi = previousIndex(i) else { return nil }
        let previous: Entry = entries[pi]
        return PreviousKey(
            url: previous.url, startFrame: previous.startFrame, cutEnd: previous.cutEnd, frameCount: previous.frameCount,
            gain: previous.gain)
    }

    private func nextKey(_ i: Int) -> NextKey? {
        guard let ni = nextIndex(i) else { return nil }
        let next: Entry = entries[ni]
        return NextKey(url: next.url, startFrame: next.startFrame, cutEnd: next.cutEnd, gain: next.gain)
    }

    /// Whether `w` holds `frame` with at least `ahead` / `behind` frames around it (track ends need none).
    private func holds(_ w: WindowDescriptor, frame: Double, behind: Double, ahead: Double, trackFrames: Int) -> Bool {
        let lowOK = w.startFrame <= 0 || frame - Double(w.startFrame) >= behind
        let highOK = w.endFrame >= trackFrames || Double(w.endFrame) - frame >= ahead
        return lowOK && highOK
    }

    /// One round: planning and decoding, else the memory nobody uses. Returns true when a new table was published.
    @discardableResult
    func service() -> Bool {
        guard exchange.canWrite, !entries.isEmpty else { return false }
        if planAndPublish() { return true }
        exchange.giveBackUnusedSlots()
        return false
    }

    /// Plans, decodes and publishes. Only while `exchange.canWrite`. Returns true when a new table was published.
    private func planAndPublish() -> Bool {
        let state = mailbox.read()
        let platter = state.platter
        let published = exchange.publishedWindows()
        let crossfade: Double = exchange.crossfadeSeconds
        let fade: (outgoing: UInt64, incoming: UInt64, seconds: Double) = exchange.neededFade

        // The kernel may still be in the previous queue for a few milliseconds after a load.
        if index(of: platter.timeline) != nil { legacyEntries = [] }
        let legacy = legacyEntries.first { $0.id == platter.timeline }

        // The app's target (load, skip, seek). Held: planned whatever the platter does. Released: dropped once the
        // platter got there (two publications since the release, so the jump was drained and is no longer fading,
        // and near it), or long after the release. An id this feeder does not know yet is not planned (its
        // `setQueue` is still on the way) but kept.
        let target: Target? = shared.withLock { shared in
            guard let current = shared.target else { return nil }
            if current.held { return current }
            let rate = index(of: current.id).map { entries[$0].sampleRate } ?? 48_000
            let near = abs(platter.playhead - current.frame) < settings.refillAheadSeconds * rate
            let since = state.generation >= current.generation ? state.generation - current.generation : 0
            let landed = platter.timeline == current.id && !platter.pendingJump && since >= 2 && near
            if landed || since > 400 {
                shared.target = nil
                return nil
            }
            return current
        }

        // Targets in priority order; `jump` marks the app's target (short window, ready margins).
        var targets: [(entry: Int, frame: Double, jump: Bool)] = []
        if let target, let ti = index(of: target.id) {
            targets.append((ti, min(max(target.frame, 0), Double(entries[ti].frameCount)), true))
        }
        let currentIndex = index(of: platter.timeline)
        if let ci = currentIndex {
            let frame = min(max(platter.playhead, 0), Double(entries[ci].frameCount))
            targets.append((ci, frame, false))
            // Slip mode: the hand may stay for minutes, and the platter then lands on the ghost in one step.
            if platter.ghostActive {
                targets.append((ci, min(max(platter.ghostPlayhead, 0), Double(entries[ci].frameCount)), false))
            }
        }
        guard !targets.isEmpty else { return false }

        var needs: [Need] = []
        func plannedKeep(_ w: WindowDescriptor) -> Bool {
            needs.contains { need in
                if case .keep(let k, _) = need { return k == w }
                return false
            }
        }
        func plannedDecode(_ s: Spec) -> Bool {
            needs.contains { need in
                if case .decode(let d) = need { return d == s }
                return false
            }
        }

        // 1. Contract: a window holding the playhead stays unless another one already holds it
        //    with margin (then the render thread is already using that one).
        let playingEntry: Entry? = currentIndex.map { entries[$0] } ?? legacy
        var holding: [WindowDescriptor] = []
        var safety = 0.0
        if let entry = playingEntry {
            let n = entry.frameCount
            safety = Double(VariableRateReader.reach + 2) + 1_024 + 0.25 * entry.sampleRate
            holding = published.filter {
                $0.entry == entry.id && holds($0, frame: platter.playhead, behind: 0, ahead: 0, trackFrames: n)
            }
            let safe = holding.contains {
                holds($0, frame: platter.playhead, behind: safety, ahead: safety, trackFrames: n)
            }
            if !safe || legacy != nil {
                for w in holding { needs.append(.keep(w, protected: true)) }
            }
        }

        // 1b. The two windows of a fade the platter is in, or left less than a second ago: never dropped.
        if fade.outgoing != 0, let oi = index(of: fade.outgoing), let ii = index(of: fade.incoming),
            nextIndex(oi) == ii {
            let outgoing = entries[oi]
            let incoming = entries[ii]
            let incomingEnd: Double = fade.seconds * incoming.sampleRate
            let inOutgoing: Bool = platter.timeline == outgoing.id
            let inIncoming: Bool = platter.timeline == incoming.id
                && platter.playhead < incomingEnd + incoming.sampleRate
            if inOutgoing || inIncoming {
                let end = Double(outgoing.frameCount)
                let start: Double = end - fade.seconds * outgoing.sampleRate
                let tail: WindowDescriptor? = zoneWindow(published, entry: oi, from: start, to: end)
                let head: WindowDescriptor? = zoneWindow(published, entry: ii, from: 0, to: incomingEnd)
                if let tail, !plannedKeep(tail) { needs.append(.keep(tail, protected: true)) }
                if let head, !plannedKeep(head) { needs.append(.keep(head, protected: true)) }
            }
        }

        // 2. Each target: a comfortable window, and the next track's head when it reaches the end. The app's
        //    target asks only for the ready margins and decodes a short window (decoded first, so its jump is
        //    released soon); once the platter is there, the playhead target asks for the comfortable window. With a
        //    crossfade, comfortable means the length of the fade more ahead, and near the fade one window that holds
        //    it whole and a head of the next track at least as long.
        var targetSpec: Spec?
        for target in targets {
            let i = target.entry
            let entry = entries[i]
            var behind = settings.refillBehindSeconds * entry.sampleRate
            var ahead = settings.refillAheadSeconds * entry.sampleRate
            if target.jump {
                let margins = readyMargins(sampleRate: entry.sampleRate)
                behind = margins.behind
                ahead = margins.ahead
            }
            let n = entry.frameCount
            // First frame the window must hold if it has to reach the end of the track.
            var zoneFrom: Double?
            var headNeeded = 0
            // Where the next track is first heard.
            var nextBegins = Double(n)
            if !target.jump, let ni = nextIndex(i), let geometry = fadeGeometry(from: i, to: ni, seconds: crossfade) {
                headNeeded = headFrames(ni, geometry)
                nextBegins = geometry.outgoingStart
                let length: Int = windowLength(i)
                let horizon: Double = target.frame + ahead
                let from: Double = max(min(target.frame, geometry.outgoingStart) - behind, 0)
                if horizon >= geometry.outgoingStart && Double(max(n - length, 0)) <= from { zoneFrom = from }
                let reachable: Double = Double(length) - behindFrames(i)
                ahead = min(ahead + geometry.outgoingLength, max(ahead, 0.8 * reachable))
            }
            var reachesEnd = false
            var decodesNow = false
            if let w = published.first(where: { (w: WindowDescriptor) -> Bool in
                guard w.entry == entry.id, guardsCurrent(w) else { return false }
                if let zoneFrom, w.endFrame < n || Double(w.startFrame) > zoneFrom { return false }
                return holds(w, frame: target.frame, behind: behind, ahead: ahead, trackFrames: n)
            }) {
                if !plannedKeep(w) { needs.append(.keep(w, protected: false)) }
                reachesEnd = w.endFrame >= entry.frameCount
            } else {
                var s = target.jump ? shortSpec(around: target.frame, entry: i) : spec(around: target.frame, entry: i)
                if zoneFrom != nil { s = Spec(entryIndex: i, start: max(n - windowLength(i), 0), end: n) }
                if target.jump { targetSpec = s }
                decodesNow = true
                if !plannedDecode(s) { needs.append(.decode(s)) }
                reachesEnd = s.end >= entry.frameCount
            }
            if reachesEnd, let ni = nextIndex(i) {
                let next = entries[ni]
                let heads: [WindowDescriptor] = published.filter {
                    $0.entry == next.id && $0.startFrame == 0 && guardsCurrent($0)
                }
                let long: WindowDescriptor? = heads.first(where: { $0.endFrame >= headNeeded })
                // A head too short for the fade (decoded for a jump) stays until the long one is there.
                if let w = long ?? heads.first {
                    if !plannedKeep(w) { needs.append(.keep(w, protected: false)) }
                }
                // Far from where the next track begins, its head waits for the next round: the window this one replaces
                // has given its slot back by then. (With two slots it always had to.)
                let lead: Double = 0.5 * settings.refillAheadSeconds * entry.sampleRate
                let waits: Bool = decodesNow && !target.jump && nextBegins - target.frame >= lead
                if long == nil && !waits {
                    let s = target.jump ? shortSpec(around: 0, entry: ni) : spec(around: 0, entry: ni)
                    if !plannedDecode(s) { needs.append(.decode(s)) }
                }
            }
        }

        // 3. Shortly after a crossing, keep the previous track's tail (lowest priority). After a crossfade the track
        //    begins at the start of the fade, so the fade's length comes on top, and the tail is kept whatever its own
        //    start was decoded against (step 7 strips a stale guard).
        if let ci = currentIndex, let pi = previousIndex(ci) {
            let previous = entries[pi]
            let faded: Bool = fade.outgoing == previous.id && fade.incoming == entries[ci].id
            let keepSeconds: Double = settings.keepPreviousSeconds + (faded ? fade.seconds : 0)
            if platter.playhead < keepSeconds * entries[ci].sampleRate {
                for w in published
                where w.entry == previous.id && w.endFrame >= previous.frameCount && !plannedKeep(w) {
                    if faded || guardsCurrent(w) { needs.append(.keep(w, protected: false)) }
                }
            }
        }

        // 4. Fit into the slots: drop from the end, never a protected window.
        let slotCount = exchange.pool.slotCount
        while needs.count > slotCount {
            guard let drop = needs.lastIndex(where: { need in
                if case .keep(_, let protected) = need { return !protected }
                return true
            }) else { break }
            needs.remove(at: drop)
        }
        var windows: [WindowDescriptor] = []
        var specs: [Spec] = []
        for need in needs {
            switch need {
            case .keep(let w, _): windows.append(w)
            case .decode(let s): specs.append(s)
            }
        }

        // 5. Decode into slots the published table does not name (the render thread may be reading
        //    every slot it names until it acknowledges the next table). A spec without a free slot
        //    waits for the next round, after this table has retired a window.
        var used = Set(published.map(\.slot))
        for w in windows { used.insert(w.slot) }
        var decoded = 0
        // The app's target's own window was decoded this round (judged in step 8).
        var triedTarget: UInt64?
        for s in specs {
            let free: [Int] = (0..<slotCount).filter { !used.contains($0) }
            guard let slot: Int = free.first(where: { exchange.pool.holdsMemory(slot: $0) }) ?? free.first else { break }
            used.insert(slot)
            if let target, s == targetSpec { triedTarget = target.token }
            if let w = decode(s, slot: slot) {
                windows.append(w)
                decoded += 1
            }
        }

        // 5b. Contract (section 8): the new table never loses the playhead. If a decode failed or
        //     found no free slot, and nothing in the new table holds the playhead with margin, the
        //     published window that holds it best stays (its slot is distinct from every slot in
        //     `windows`, so the table still fits).
        if let entry = playingEntry, !holding.isEmpty {
            let n = entry.frameCount
            let covered = windows.contains {
                $0.entry == entry.id
                    && holds($0, frame: platter.playhead, behind: safety, ahead: safety, trackFrames: n)
            }
            if !covered {
                func margin(_ w: WindowDescriptor) -> Double {
                    let low = w.startFrame <= 0 ? Double.infinity : platter.playhead - Double(w.startFrame)
                    let high = w.endFrame >= n ? Double.infinity : Double(w.endFrame) - platter.playhead
                    return min(low, high)
                }
                if let best = holding.max(by: { margin($0) < margin($1) }), !windows.contains(best) {
                    windows.append(best)
                }
            }
        }

        // 6. Entries the render thread may meet: every target's entry and its neighbours, the
        //    entry it is playing, and the entry of every window.
        var entryIndices: [Int] = []
        func add(_ i: Int?) {
            guard let i, !entryIndices.contains(i) else { return }
            entryIndices.append(i)
        }
        for target in targets {
            add(target.entry)
            add(nextIndex(target.entry))
            add(previousIndex(target.entry))
        }
        for w in windows { add(index(of: w.entry)) }
        var descriptors: [EntryDescriptor] = []
        if let legacy {
            descriptors.append(EntryDescriptor(
                id: legacy.id, sampleRate: legacy.sampleRate, frameCount: legacy.frameCount, nextID: 0, previousID: 0))
        }
        for i in entryIndices {
            descriptors.append(descriptor(i))
        }

        // 7. A window kept for the playhead whose guard came from a replaced neighbour (`splice`) is published
        //    without that guard: the render thread never reads another track's frames across a boundary.
        //    (A no-op for every window of a queue that was not spliced.)
        windows = windows.map { withCurrentGuards($0) }

        // 7b. The platter went into a track this round does not know (it crossed into one the queue has just lost while
        //     this round decoded): not this table. The next round plans from where the platter is.
        let now: UInt64 = mailbox.read().platter.timeline
        if now != platter.timeline && !windows.contains(where: { $0.entry == now }) { return false }

        // 8. Publish under the lock, against the app's target as it is now: it may have arrived (or changed) while
        //    this round decoded, and the engine may already have sent a jump that a published window holds. Such a
        //    window stays (its slot is distinct from every slot in `windows`, as in 5b), with its entry.
        return shared.withLock { shared in
            if let late = shared.target, let ti = index(of: late.id) {
                let n = entries[ti].frameCount
                let frame = min(max(late.frame, 0), Double(n))
                let margins = readyMargins(sampleRate: entries[ti].sampleRate)
                let lateID = late.id
                let holdsTarget: (WindowDescriptor) -> Bool = { w in
                    w.entry == lateID
                        && self.holds(w, frame: frame, behind: margins.behind, ahead: margins.ahead, trackFrames: n)
                }
                if !windows.contains(where: holdsTarget),
                    let kept = published.first(where: holdsTarget),
                    !windows.contains(where: { $0.slot == kept.slot }) {
                    windows.append(withCurrentGuards(kept))
                }
                // This round decoded for the target and still has nothing that holds it: its window will not come
                // (open or read error, or no frames there). Judged after the round, so a read error part-way still
                // publishes the frames it got, and those may hold the target.
                if late.token == triedTarget && !windows.contains(where: holdsTarget) {
                    var failed = late
                    failed.failed = true
                    shared.target = failed
                }
                // First, so that the truncation below never drops it (a window must not lose its entry).
                descriptors.removeAll { $0.id == lateID }
                descriptors.insert(descriptor(ti), at: 0)
            }
            if descriptors.count > FeedExchange.maximumEntries {
                descriptors.removeLast(descriptors.count - FeedExchange.maximumEntries)
            }
            // Nothing decoded, nothing retired, same entries: no new table.
            if decoded == 0 && windows == published && descriptors == exchange.publishedEntries() { return false }
            exchange.publish(windows: windows, entries: descriptors)
            shared.windows = Array(windows.prefix(FeedExchange.maximumWindows))
            shared.entries = Array(descriptors.prefix(FeedExchange.maximumEntries))
            shared.generation = exchange.published.load(ordering: .relaxed)
            return true
        }
    }

    // MARK: Decoding

    private func reader(for i: Int, guardRead: Bool) -> AVAudioFile? {
        let entry = entries[i]
        if let file = guardRead ? guardReaders[entry.id] : readers[entry.id] { return file }
        do {
            let file = try AVAudioFile(forReading: entry.url, commonFormat: .pcmFormatFloat32, interleaved: false)
            if guardRead { guardReaders[entry.id] = file } else { readers[entry.id] = file }
            return file
        } catch {
            noteFailure(entry: entry.id)
            return nil
        }
    }

    /// Counts a failed open or read (Diagnostics). Whether the target failed is judged per round, in step 8 of
    /// `service()`: a read error part-way still publishes the frames it got.
    private func noteFailure(entry id: UInt64) {
        _ = id
        _ = decodeFailures.wrappingAdd(1, ordering: .relaxed)
    }

    /// Whether a round decoded for target `token` and still published no window that holds it (the file failed to
    /// open or read, or holds no frames there: a file shorter than its header says). Any thread.
    func targetFailed(token: UInt64) -> Bool {
        shared.withLock { state in
            guard let target = state.target, target.token == token else { return false }
            return target.failed
        }
    }

    private func scratchBuffer(for format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if let buffer = scratch, buffer.format == format { return buffer }
        scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(settings.chunkFrames))
        return scratch
    }

    /// Reads frames `[start, start + count)` of entry `i`, calling `sink(data, channels, offset, frames)`
    /// for every chunk. Returns the number of frames read (less at the end of the file). The one place where the track
    /// meets its file: nothing after the end of a cut leaves it, its edges leave it faded (ADR 0064), and every sample carries
    /// the track's gain, also in a neighbour's guards (ADR 0067).
    private func read(
        entry i: Int, start: Int, count: Int, guardRead: Bool = false,
        sink: (UnsafePointer<UnsafeMutablePointer<Float>>, Int, Int, Int) -> Void
    ) -> Int {
        let entry: Entry = entries[i]
        let wanted: Int = min(count, entry.frameCount - start)
        guard wanted > 0, let file = reader(for: i, guardRead: guardRead),
            let buffer = scratchBuffer(for: file.processingFormat)
        else { return 0 }
        file.framePosition = AVAudioFramePosition(entry.startFrame + start)
        var done = 0
        while done < wanted {
            let want = min(settings.chunkFrames, wanted - done)
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(want))
            } catch {
                noteFailure(entry: entry.id)
                break
            }
            let got = Int(buffer.frameLength)
            guard got > 0, let data = buffer.floatChannelData else { break }
            let channels = Int(buffer.format.channelCount)
            if entry.gain != 1 {
                for channel: Int in 0..<channels {
                    let samples: UnsafeMutablePointer<Float> = data[channel]
                    for k: Int in 0..<got { samples[k] *= entry.gain }
                }
            }
            Self.fadeCutEdges(of: entry, data: data, channels: channels, first: start + done, count: got)
            sink(UnsafePointer(data), channels, done, got)
            done += got
        }
        return done
    }

    /// Fades the frames `[first, first + count)` of a cut track that lie near a cut edge: silent at the edge, whole
    /// `TrackTrim.fadeSeconds` away from it. The gain depends on the frame alone, so that a frame is the same in every
    /// window and in every guard. An edge that is not cut is not touched.
    private static func fadeCutEdges(
        of entry: Entry, data: UnsafePointer<UnsafeMutablePointer<Float>>, channels: Int, first: Int, count: Int
    ) {
        guard entry.startFrame > 0 || entry.cutEnd != nil else { return }
        let length = Int((TrackTrim.fadeSeconds * entry.sampleRate).rounded())
        func fade(from low: Int, to high: Int, distance: (Int) -> Int) {
            guard low < high else { return }
            for frame: Int in low..<high {
                let gain = Float(VariableRateReader.smoothstep(Double(distance(frame)) / Double(length)))
                for channel: Int in 0..<channels { data[channel][frame - first] *= gain }
            }
        }
        if entry.startFrame > 0 {
            fade(from: first, to: min(first + count, length)) { (frame: Int) -> Int in frame }
        }
        if let cutEnd: Int = entry.cutEnd {
            fade(from: max(first, cutEnd - length), to: min(first + count, cutEnd)) { (frame: Int) -> Int in
                cutEnd - 1 - frame
            }
        }
    }

    /// Decodes `spec` into `slot` and adds the guard frames of the neighbouring tracks.
    private func decode(_ spec: Spec, slot: Int) -> WindowDescriptor? {
        let i = spec.entryIndex
        let channels = min(max(entries[i].channels, 1), 2)
        let left = exchange.pool.core(slot: slot, channel: 0)
        let right = exchange.pool.core(slot: slot, channel: 1)
        let count = spec.end - spec.start
        exchange.pool.take(slot: slot, frames: count, channels: channels)
        let got = read(entry: i, start: spec.start, count: count) { data, fileChannels, offset, frames in
            (left + offset).update(from: data[0], count: frames)
            if channels > 1 { (right + offset).update(from: data[min(1, fileChannels - 1)], count: frames) }
        }
        guard got > 0 else { return nil }
        if got < count {
            // The file ends earlier than its header said (or than the cut): that is the end of the track.
            entries[i].frameCount = spec.start + got
        }
        var window = WindowDescriptor(
            entry: entries[i].id, slot: slot, startFrame: spec.start, frameCount: got, channels: channels,
            headGuard: 0, tailGuard: 0)
        if spec.start == 0, let pi = previousIndex(i) {
            window.headGuard = writeGuard(into: window, entry: i, neighbour: pi, atStart: true)
        }
        if window.endFrame >= entries[i].frameCount, let ni = nextIndex(i) {
            window.tailGuard = writeGuard(into: window, entry: i, neighbour: ni, atStart: false)
        }
        // What the guards were made from (also when a guard read failed: that is not retried as a stale guard).
        guardSources[slot] = GuardSource(
            previous: spec.start == 0 ? previousKey(i) : nil,
            next: window.endFrame >= entries[i].frameCount ? nextKey(i) : nil)
        return window
    }

    /// Writes the head guard (previous track's last frames, `atStart`) or the tail guard (next
    /// track's first frames) of `window`, resampled to this track's rate with the kernel's own
    /// reader. A few frames of this track are placed beyond the neighbour's edge as context, so the
    /// interpolation near the boundary sees real audio, not zeros. Returns the guard length.
    private func writeGuard(into window: WindowDescriptor, entry i: Int, neighbour j: Int, atStart: Bool) -> Int {
        let guardCount = exchange.pool.guardFrames
        guard guardCount > 0 else { return 0 }
        let rate = entries[i].sampleRate
        let neighbourRate = entries[j].sampleRate
        let ratio = neighbourRate / rate
        let needed = Int((Double(guardCount) * ratio).rounded(.up)) + 8
        let neighbourFrames = entries[j].frameCount
        let first = atStart ? max(0, neighbourFrames - needed) : 0
        let wanted = atStart ? neighbourFrames - first : min(needed, neighbourFrames)
        guard wanted > 0 else { return 0 }

        // The neighbour's frames, per output channel (mono <-> stereo mapped).
        var neighbour: [[Float]] = Array(repeating: [Float](repeating: 0, count: wanted), count: window.channels)
        let got = read(entry: j, start: first, count: wanted, guardRead: true) { data, fileChannels, offset, frames in
            for k in 0..<frames {
                if window.channels == 1 {
                    neighbour[0][offset + k] = fileChannels > 1 ? 0.5 * (data[0][k] + data[1][k]) : data[0][k]
                } else {
                    neighbour[0][offset + k] = data[0][k]
                    neighbour[1][offset + k] = data[min(1, fileChannels - 1)][k]
                }
            }
        }
        guard got == wanted else { return 0 }

        // Context: this track's first (head guard) or last (tail guard) frames, already in the slot.
        let contextCount = min(4, window.frameCount)
        for channel in 0..<window.channels {
            let core = exchange.pool.core(slot: window.slot, channel: channel)
            let samples: [Float]
            let startFrame: Int
            if atStart {
                samples = neighbour[channel] + (0..<contextCount).map { core[$0] }
                startFrame = first
            } else {
                samples = (0..<contextCount).map { core[window.frameCount - contextCount + $0] } + neighbour[channel]
                startFrame = -contextCount
            }
            let value: [Float] = samples.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<Float>) -> [Float] in
                // No base address means no samples (cannot happen: `wanted > 0` above): write a silent guard so
                // every channel stays consistent with the returned guard length.
                guard let base: UnsafePointer<Float> = buffer.baseAddress else {
                    return [Float](repeating: 0, count: guardCount)
                }
                let source = PCMWindow(
                    channel0: base, channel1: nil, startFrame: startFrame,
                    frameCount: buffer.count, trackFrameCount: Int.max)
                return (0..<guardCount).map { g in
                    let seconds = atStart ? Double(g - guardCount) / rate : Double(g) / rate
                    let origin = atStart ? Double(neighbourFrames) : 0
                    return VariableRateReader.read(
                        samples: base, window: source, position: origin + seconds * neighbourRate,
                        step: ratio)
                }
            }
            // Head guard: just before core frame 0. Tail guard: just after the last core frame.
            let destination = atStart ? core - guardCount : core + window.frameCount
            for g in 0..<guardCount { destination[g] = value[g] }
        }
        return guardCount
    }
}

// The decoder: reads `AVAudioFile` into the preallocated slots, off the render thread, and publishes
// windows addressed by absolute track frame (platter-dsp.md sections 8 and 11). It follows the
// platter through the mailbox and keeps:
//  1. a window around the playhead (and around a pending seek / track change target);
//  2. the head of the next track when the current window reaches the end of its track
//     (gapless: both are published together, with guard frames across the boundary);
//  3. the previous track's tail for a short while after a crossing (scratching back over it).
// Window contract: a window that holds the playhead is never retired unless another published
// window already holds it with margin.
//
// Threading: in `.background` mode every method runs on a private serial queue (a timer polls
// every 20 ms); in `.synchronous` mode (tests, manual rendering) the caller calls `service()`
// before every render block, which makes offline rendering deterministic. The background timer also
// watches the mailbox for track events (another timeline, the end of the last entry) and tells the
// engine, which judges them on the main actor; in synchronous mode the engine checks after each block.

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
        /// Frames per `AVAudioFile.read`.
        var chunkFrames: Int = 32_768
    }

    struct Entry: Sendable {
        let id: UInt64
        let url: URL
        let sampleRate: Double
        var frameCount: Int
        let channels: Int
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

    /// The previous track as a head guard depends on it: its last frames (same file, same length).
    private struct PreviousKey: Equatable {
        let url: URL
        let frameCount: Int
    }

    /// What the guard frames of the window in a slot were made from (`nil`: no neighbour on that side, or the
    /// window does not reach that edge). A window whose entry has other neighbours now (after `splice`) is stale:
    /// it is published without that guard and decoded again.
    private struct GuardSource {
        var previous: PreviousKey? = nil
        /// The next track's file (a tail guard holds its first frames).
        var next: URL? = nil
    }

    private let exchange: FeedExchange
    private let mailbox: PlatterStateMailbox
    private let settings: Settings
    private let mode: Mode
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?

    // Confined to `queue` (background) or to the caller (synchronous).
    private var entries: [Entry] = []
    private var repeatAll = false
    private var focus: (id: UInt64, frame: Double, generation: UInt64)?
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

    func setQueue(_ newEntries: [Entry], repeatAll newRepeat: Bool, focusID: UInt64, frame: Double) {
        perform { feeder in
            feeder.legacyEntries = feeder.entries
            feeder.entries = newEntries
            feeder.repeatAll = newRepeat
            feeder.readers = [:]
            feeder.guardReaders = [:]
            feeder.focus = (focusID, frame, feeder.mailbox.read().generation)
        }
    }

    func setFocus(id: UInt64, frame: Double) {
        perform { feeder in
            feeder.focus = (id, frame, feeder.mailbox.read().generation)
        }
    }

    /// Runs one planning round now, in synchronous mode only.
    func serviceIfSynchronous() {
        if mode == .synchronous { _ = service() }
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
    /// entry. Cheap: one mailbox read, no allocation.
    private func observe() {
        guard let observer else { return }
        let platter = mailbox.read().platter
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

    /// The window to decode around `frame`.
    private func spec(around frame: Double, entry i: Int) -> Spec {
        let n = entries[i].frameCount
        let length = min(windowLength(i), n)
        var start = Int(frame - settings.behindSeconds * entries[i].sampleRate)
        start = min(max(start, 0), max(n - length, 0))
        return Spec(entryIndex: i, start: start, end: min(start + length, n))
    }

    /// Whether the guard frames of `w` were made from the neighbours its entry has now (always true for a window
    /// of an entry that is not in the queue).
    private func guardsCurrent(_ w: WindowDescriptor) -> Bool {
        guard let i = index(of: w.entry), w.slot >= 0, w.slot < guardSources.count else { return true }
        let source = guardSources[w.slot]
        if w.startFrame <= 0 && source.previous != previousKey(i) { return false }
        if w.endFrame >= entries[i].frameCount && source.next != nextURL(i) { return false }
        return true
    }

    /// `w` without the guard frames that came from a neighbour its entry no longer has.
    private func withCurrentGuards(_ w: WindowDescriptor) -> WindowDescriptor {
        guard let i = index(of: w.entry), w.slot >= 0, w.slot < guardSources.count else { return w }
        let source = guardSources[w.slot]
        var result = w
        if w.startFrame <= 0 && source.previous != previousKey(i) { result.headGuard = 0 }
        if w.endFrame >= entries[i].frameCount && source.next != nextURL(i) { result.tailGuard = 0 }
        return result
    }

    private func previousKey(_ i: Int) -> PreviousKey? {
        guard let pi = previousIndex(i) else { return nil }
        return PreviousKey(url: entries[pi].url, frameCount: entries[pi].frameCount)
    }

    private func nextURL(_ i: Int) -> URL? {
        guard let ni = nextIndex(i) else { return nil }
        return entries[ni].url
    }

    /// Whether `w` holds `frame` with at least `ahead` / `behind` frames around it (track ends need none).
    private func holds(_ w: WindowDescriptor, frame: Double, behind: Double, ahead: Double, trackFrames: Int) -> Bool {
        let lowOK = w.startFrame <= 0 || frame - Double(w.startFrame) >= behind
        let highOK = w.endFrame >= trackFrames || Double(w.endFrame) - frame >= ahead
        return lowOK && highOK
    }

    /// One planning and decoding round. Returns true when a new table was published.
    @discardableResult
    func service() -> Bool {
        guard exchange.canWrite, !entries.isEmpty else { return false }
        let state = mailbox.read()
        let platter = state.platter
        let published = exchange.publishedWindows()

        // The kernel may still be in the previous queue for a few milliseconds after a load.
        if index(of: platter.timeline) != nil { legacyEntries = [] }
        let legacy = legacyEntries.first { $0.id == platter.timeline }

        // A pending target (load, seek, track change) is dropped once the kernel got there.
        if let f = focus, let fi = index(of: f.id) {
            let near = abs(platter.playhead - f.frame) < settings.refillAheadSeconds * entries[fi].sampleRate
            if (platter.timeline == f.id && !platter.pendingJump && near) || state.generation &- f.generation > 400 {
                focus = nil
            }
        } else {
            focus = nil
        }

        var targets: [(entry: Int, frame: Double)] = []
        if let f = focus, let fi = index(of: f.id) { targets.append((fi, f.frame)) }
        let currentIndex = index(of: platter.timeline)
        if let ci = currentIndex {
            let frame = min(max(platter.playhead, 0), Double(entries[ci].frameCount))
            targets.append((ci, frame))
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

        // 2. Each target: a comfortable window, and the next track's head when it reaches the end.
        for target in targets {
            let i = target.entry
            let entry = entries[i]
            let behind = settings.refillBehindSeconds * entry.sampleRate
            let ahead = settings.refillAheadSeconds * entry.sampleRate
            var reachesEnd = false
            if let w = published.first(where: {
                $0.entry == entry.id
                    && holds($0, frame: target.frame, behind: behind, ahead: ahead, trackFrames: entry.frameCount)
                    && guardsCurrent($0)
            }) {
                if !plannedKeep(w) { needs.append(.keep(w, protected: false)) }
                reachesEnd = w.endFrame >= entry.frameCount
            } else {
                let s = spec(around: target.frame, entry: i)
                if !plannedDecode(s) { needs.append(.decode(s)) }
                reachesEnd = s.end >= entry.frameCount
            }
            if reachesEnd, let ni = nextIndex(i) {
                let next = entries[ni]
                if let w = published.first(where: { $0.entry == next.id && $0.startFrame == 0 && guardsCurrent($0) }) {
                    if !plannedKeep(w) { needs.append(.keep(w, protected: false)) }
                } else {
                    let s = spec(around: 0, entry: ni)
                    if !plannedDecode(s) { needs.append(.decode(s)) }
                }
            }
        }

        // 3. Shortly after a crossing, keep the previous track's tail (lowest priority).
        if let ci = currentIndex, let pi = previousIndex(ci),
           platter.playhead < settings.keepPreviousSeconds * entries[ci].sampleRate {
            let previous = entries[pi]
            for w in published where w.entry == previous.id && w.endFrame >= previous.frameCount && !plannedKeep(w) {
                if guardsCurrent(w) { needs.append(.keep(w, protected: false)) }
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
        for s in specs {
            guard let slot = (0..<slotCount).first(where: { !used.contains($0) }) else { break }
            used.insert(slot)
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
            let entry = entries[i]
            descriptors.append(EntryDescriptor(
                id: entry.id, sampleRate: entry.sampleRate, frameCount: entry.frameCount,
                nextID: nextIndex(i).map { entries[$0].id } ?? 0,
                previousID: previousIndex(i).map { entries[$0].id } ?? 0))
        }
        if descriptors.count > FeedExchange.maximumEntries {
            descriptors.removeLast(descriptors.count - FeedExchange.maximumEntries)
        }

        // 7. A window kept for the playhead whose guard came from a replaced neighbour (`splice`) is published
        //    without that guard: the render thread never reads another track's frames across a boundary.
        //    (A no-op for every window of a queue that was not spliced.)
        windows = windows.map { withCurrentGuards($0) }

        // Nothing decoded, nothing retired, same entries: no new table.
        if decoded == 0 && windows == published && descriptors == exchange.publishedEntries() { return false }
        exchange.publish(windows: windows, entries: descriptors)
        return true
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
            _ = decodeFailures.wrappingAdd(1, ordering: .relaxed)
            return nil
        }
    }

    private func scratchBuffer(for format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if let buffer = scratch, buffer.format == format { return buffer }
        scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(settings.chunkFrames))
        return scratch
    }

    /// Reads frames `[start, start + count)` of entry `i`, calling `sink(channels, offset, frames)`
    /// for every chunk. Returns the number of frames read (less at the end of the file).
    private func read(
        entry i: Int, start: Int, count: Int, guardRead: Bool = false,
        sink: (UnsafePointer<UnsafeMutablePointer<Float>>, Int, Int, Int) -> Void
    ) -> Int {
        guard count > 0, let file = reader(for: i, guardRead: guardRead), let buffer = scratchBuffer(for: file.processingFormat) else {
            return 0
        }
        file.framePosition = AVAudioFramePosition(start)
        var done = 0
        while done < count {
            let want = min(settings.chunkFrames, count - done)
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(want))
            } catch {
                _ = decodeFailures.wrappingAdd(1, ordering: .relaxed)
                break
            }
            let got = Int(buffer.frameLength)
            guard got > 0, let data = buffer.floatChannelData else { break }
            sink(UnsafePointer(data), Int(buffer.format.channelCount), done, got)
            done += got
        }
        return done
    }

    /// Decodes `spec` into `slot` and adds the guard frames of the neighbouring tracks.
    private func decode(_ spec: Spec, slot: Int) -> WindowDescriptor? {
        let i = spec.entryIndex
        let channels = min(max(entries[i].channels, 1), 2)
        let left = exchange.pool.core(slot: slot, channel: 0)
        let right = exchange.pool.core(slot: slot, channel: 1)
        let count = spec.end - spec.start
        let got = read(entry: i, start: spec.start, count: count) { data, fileChannels, offset, frames in
            (left + offset).update(from: data[0], count: frames)
            if channels > 1 { (right + offset).update(from: data[min(1, fileChannels - 1)], count: frames) }
        }
        guard got > 0 else { return nil }
        if got < count {
            // The file ends earlier than its header said: that is the end of the track.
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
            next: window.endFrame >= entries[i].frameCount ? nextURL(i) : nil)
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

// Decoder thread -> render thread: preallocated PCM slots and a double-buffered table that says
// which slot holds which part of which track (docs/design/platter-dsp.md, sections 8 and 11).
//
// Protocol (single writer = the feeder, single reader = the render callback):
// - The feeder writes table `(g + 1) & 1`, then stores `published = g + 1` (releasing).
// - Every render callback loads `published` (acquiring), reads that table and the slots it names
//   for the whole callback, then stores `acknowledged = g` (releasing) at its end.
// - The feeder may write a slot or the spare table only when `acknowledged == published`: from then
//   on the render thread uses table `published` (or a newer one), so a slot that this table does not
//   name, and the spare table, are not being read.
// - A callback may go on with the table it acknowledged last although a newer one is published (a crossfade whose
//   other track is not in the newer one): it acknowledges that older table again, so the feeder writes nothing until
//   the render thread has moved on. It takes a few milliseconds (`RenderState.renderCrossfading`).
// - Giving the memory of a slot back to the system destroys its contents, so it obeys the same rule as writing it
//   (`giveBackUnusedSlots`), and only the feeder does it.
// No locks anywhere; the render side never waits.

import Darwin
import SonanceDSP
import Synchronization

/// Preallocated PCM address space: `slotCount` slots, two channels each, `capacity` frames plus guard
/// frames on both sides. Reserved once; never moved or resized. A window's head guard sits just before
/// core frame 0 and its tail guard just after its last core frame (inside the capacity, or in the
/// trailing guard area when the core fills the whole capacity).
///
/// Memory follows use: a slot costs nothing until it is written, and `giveBack(slot:)` returns its pages to the system
/// (a 60 s window is about 21 MB). Slots start and end on page boundaries, so that never touches a neighbour. Who may
/// give back which slot: `FeedExchange.giveBackUnusedSlots()`.
///
/// The advice is `MADV_FREE_REUSABLE`: in the published kernel source it is the one that takes the pages off
/// `phys_footprint` at once (`vm_map_reusable_pages`, `PMAP_OPTIONS_SET_REUSABLE`). `MADV_FREE` lets the system take
/// them but leaves the figure as it is until it does; `MADV_DONTNEED` keeps the contents. Its counterpart
/// `MADV_FREE_REUSE` must come before the next write, or the figure stays wrong. The address range stays valid all the
/// time: reading a slot given back would be silence or old samples, never a crash.
final class PCMSlotPool: @unchecked Sendable {
    let slotCount: Int
    let capacity: Int
    let guardFrames: Int
    /// Floats per channel per slot: a whole number of pages.
    let stride: Int
    private let memory: UnsafeMutablePointer<Float>
    private let byteCount: Int

    // Feeder side only.
    /// Bytes written to each slot since it last held nothing.
    private var written: [Int]
    /// Given back, and not taken again since.
    private var givenBack: [Bool]
    /// The system refused once: the pool goes on without giving anything back.
    private var refused = false
    /// Sum of `written`, for Diagnostics (any thread).
    private let heldBytes = Atomic<Int>(0)

    init(slotCount: Int, capacity: Int, guardFrames: Int) {
        self.slotCount = max(slotCount, 2)
        self.capacity = max(capacity, 4_096)
        self.guardFrames = max(guardFrames, 0)
        let framesPerPage: Int = max(Int(getpagesize()) / MemoryLayout<Float>.stride, 1)
        let frames: Int = self.capacity + 2 * self.guardFrames
        stride = (frames + framesPerPage - 1) / framesPerPage * framesPerPage
        let floats: Int = self.slotCount * 2 * stride
        byteCount = floats * MemoryLayout<Float>.stride
        written = Array(repeating: 0, count: self.slotCount)
        givenBack = Array(repeating: false, count: self.slotCount)
        // Straight from the system, not from malloc: the pages are ours alone to give back. Untouched pages cost
        // nothing (no 50+ MB of page faults at start-up); the decoder writes them before any descriptor names them.
        let mapped: UnsafeMutableRawPointer? = mmap(
            nil, byteCount, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let mapped, Int(bitPattern: mapped) != -1 else {
            fatalError("PCM memory: mmap failed")  // as a failed allocation would
        }
        memory = mapped.bindMemory(to: Float.self, capacity: floats)
    }

    deinit {
        munmap(memory, byteCount)
    }

    /// Address of core frame 0 of `channel` (0 or 1) of `slot`.
    func core(slot: Int, channel: Int) -> UnsafeMutablePointer<Float> {
        memory + (slot * 2 + channel) * stride + guardFrames
    }

    var addressing: SlotAddressing {
        SlotAddressing(base: memory, stride: stride, guardFrames: guardFrames)
    }

    // MARK: Memory (feeder side)

    /// Decoded audio in memory, bytes. Any thread.
    var bytesHeld: Int { heldBytes.load(ordering: .relaxed) }

    /// Whether `slot` was written since it last held nothing.
    func holdsMemory(slot: Int) -> Bool { written[slot] > 0 }

    /// Call before writing a window of `frames` frames into `slot`.
    func take(slot: Int, frames: Int, channels: Int) {
        let wanted: Int = min(frames + 2 * guardFrames, stride) * min(max(channels, 1), 2) * MemoryLayout<Float>.stride
        // A shorter window than the one before it would leave the rest of that one in memory.
        if written[slot] > wanted { giveBack(slot: slot) }
        if givenBack[slot] {
            _ = advise(slot: slot, MADV_FREE_REUSE)  // a failure only makes the system's figure wrong
            givenBack[slot] = false
        }
        note(slot: slot, bytes: max(written[slot], wanted))
    }

    /// Returns the pages of `slot` to the system; its contents are lost. The render thread must not be able to read it.
    @discardableResult
    func giveBack(slot: Int) -> Bool {
        guard !refused, written[slot] > 0 else { return false }
        guard advise(slot: slot, MADV_FREE_REUSABLE) else {
            refused = true
            return false
        }
        givenBack[slot] = true
        note(slot: slot, bytes: 0)
        return true
    }

    private func advise(slot: Int, _ advice: Int32) -> Bool {
        madvise(memory + slot * 2 * stride, 2 * stride * MemoryLayout<Float>.stride, advice) == 0
    }

    private func note(slot: Int, bytes: Int) {
        written[slot] = bytes
        heldBytes.store(written.reduce(0, +), ordering: .relaxed)
    }
}

/// Plain copy of the pool geometry for the render thread (no reference to the pool object).
struct SlotAddressing: @unchecked Sendable {
    let base: UnsafeMutablePointer<Float>
    let stride: Int
    let guardFrames: Int

    @inline(__always)
    func core(slot: Int, channel: Int) -> UnsafeMutablePointer<Float> {
        base + (slot * 2 + channel) * stride + guardFrames
    }
}

/// One decoded window: track frames `[startFrame, startFrame + frameCount)` of entry `entry` in
/// slot `slot`, plus guard frames of the neighbouring tracks resampled to this track's rate.
struct WindowDescriptor: Sendable, Equatable {
    var entry: UInt64
    var slot: Int
    var startFrame: Int
    var frameCount: Int
    /// 1 or 2.
    var channels: Int
    /// Valid frames just before the core: the previous track's last frames (only when `startFrame == 0`).
    var headGuard: Int
    /// Valid frames just after the core: the next track's first frames (only at the end of the track).
    var tailGuard: Int

    var endFrame: Int { startFrame + frameCount }
}

/// A queue entry as the render thread needs it. `nextID` / `previousID` are 0 when there is none.
struct EntryDescriptor: Sendable, Equatable {
    var id: UInt64
    var sampleRate: Double
    var frameCount: Int
    var nextID: UInt64
    var previousID: UInt64
}

/// The render thread's view of one published table. No ownership; valid for one callback.
struct FeedTable {
    let windows: UnsafePointer<WindowDescriptor>
    let windowCount: Int
    let entries: UnsafePointer<EntryDescriptor>
    let entryCount: Int

    @inline(__always)
    func entry(_ id: UInt64) -> EntryDescriptor? {
        guard id != 0 else { return nil }
        var i = 0
        while i < entryCount {
            if entries[i].id == id { return entries[i] }
            i += 1
        }
        return nil
    }

    /// Whether some window of `entry` holds `frame` with `margin` frames of real PCM on both sides
    /// (an edge that is the start or the end of the track needs no margin).
    func covers(entry: UInt64, frame: Double, trackFrameCount: Int, margin: Int) -> Bool {
        var i = 0
        while i < windowCount {
            let w = windows[i]
            i += 1
            if w.entry != entry || w.frameCount <= 0 { continue }
            let lowOK = w.startFrame <= 0 || frame >= Double(w.startFrame + margin)
            let highOK = w.endFrame >= trackFrameCount || frame <= Double(w.endFrame - margin)
            if lowOK && highOK { return true }
        }
        return false
    }

    /// The window of `entry` with the largest margin around `position` (edges at the track's start
    /// or end count as infinitely far), or nil when the entry has no window.
    func bestWindow(entry: UInt64, position: Double, trackFrameCount: Int) -> WindowDescriptor? {
        var best: WindowDescriptor?
        var bestMargin = -Double.infinity
        var i = 0
        while i < windowCount {
            let w = windows[i]
            i += 1
            if w.entry != entry || w.frameCount <= 0 { continue }
            let low = w.startFrame <= 0 ? -Double.infinity : Double(w.startFrame)
            let high = w.endFrame >= trackFrameCount ? Double.infinity : Double(w.endFrame)
            let margin = min(position - low, high - position)
            if best == nil || margin > bestMargin {
                best = w
                bestMargin = margin
            }
        }
        return best
    }
}

/// What the render callback needs for one stretch of rendering in one track's coordinates.
struct RenderPlan {
    var window: PCMWindow
    var lowerBoundary: Double
    var upperBoundary: Double
    var entry: EntryDescriptor
    var next: EntryDescriptor
    var previous: EntryDescriptor
}

extension FeedTable {
    /// Chooses the window for the kernel's timeline and position, and the boundaries at which the
    /// kernel must hand back to cross into the next or previous track. A boundary is armed only when
    /// the neighbour's PCM is already there to land on; otherwise the track end is presented as a
    /// missing edge (the kernel fades to silence and counts starved frames) and nothing is crossed.
    /// `crossesBack` false: there is nothing before the track (started by hand with the crossfade on, ADR 0040 #6).
    func plan(
        timeline: UInt64, position: Double, addressing: SlotAddressing, reach: Int, crossesBack: Bool = true
    ) -> RenderPlan {
        let none = EntryDescriptor(id: 0, sampleRate: 48_000, frameCount: 0, nextID: 0, previousID: 0)
        guard let current = self.entry(timeline) else {
            return RenderPlan(
                window: PCMWindow(channel0: nil, channel1: nil, startFrame: 0, frameCount: 0, trackFrameCount: Int.max),
                lowerBoundary: -Double.infinity, upperBoundary: Double.infinity,
                entry: none, next: none, previous: none)
        }
        let n = current.frameCount
        let margin = reach + 2
        var next = none
        var nextExists = false
        var nextReady = false
        if let candidate = self.entry(current.nextID) {
            next = candidate
            nextExists = true
            let landing = max(0, (position - Double(n)) * candidate.sampleRate / current.sampleRate)
            nextReady = covers(entry: candidate.id, frame: landing, trackFrameCount: candidate.frameCount, margin: margin)
        }
        var previous = none
        var previousReady = false
        if crossesBack, let candidate = self.entry(current.previousID) {
            previous = candidate
            let landing = Double(candidate.frameCount) + min(0, position) * candidate.sampleRate / current.sampleRate
            previousReady = covers(
                entry: candidate.id, frame: landing, trackFrameCount: candidate.frameCount, margin: margin)
        }

        var window = PCMWindow(
            channel0: nil, channel1: nil, startFrame: 0, frameCount: 0,
            trackFrameCount: nextExists && !nextReady ? Int.max : n)
        if let w = bestWindow(entry: current.id, position: position, trackFrameCount: n) {
            // Guards are shown only when the kernel will cross there: without the neighbour the
            // start of a track is true silence and its end a missing edge.
            let head = (w.startFrame == 0 && previousReady) ? w.headGuard : 0
            let tail = (w.endFrame >= n && nextReady) ? w.tailGuard : 0
            let channel0 = addressing.core(slot: w.slot, channel: 0) - head
            var channel1: UnsafePointer<Float>?
            if w.channels > 1 { channel1 = UnsafePointer(addressing.core(slot: w.slot, channel: 1) - head) }
            window = PCMWindow(
                channel0: UnsafePointer(channel0), channel1: channel1,
                startFrame: w.startFrame - head, frameCount: w.frameCount + head + tail,
                trackFrameCount: nextExists && !nextReady ? Int.max : n)
        }
        return RenderPlan(
            window: window,
            lowerBoundary: previousReady ? 0 : -Double.infinity,
            upperBoundary: nextReady ? Double(n) : Double.infinity,
            entry: current, next: next, previous: previous)
    }

    // MARK: Crossfade (ADR 0040)

    /// The fade from `entry` into its next one for a setting of `seconds`; nil when there is none: setting 0, end of
    /// the queue, repeat one, tracks too short.
    func fade(from entry: EntryDescriptor, to next: EntryDescriptor, seconds: Double) -> CrossfadeLink? {
        // REAL-TIME: pure arithmetic.
        guard seconds > 0, entry.id != 0, next.id != 0, next.id != entry.id else { return nil }
        guard let geometry = CrossfadeGeometry(
            seconds: seconds, outgoingFrames: entry.frameCount, outgoingRate: entry.sampleRate,
            incomingFrames: next.frameCount, incomingRate: next.sampleRate)
        else { return nil }
        return CrossfadeLink(outgoing: entry.id, incoming: next.id, geometry: geometry)
    }

    /// The window of `entry` that holds every frame from `from` to `to` with `margin` frames around them (a track
    /// edge needs none).
    func window(of entry: EntryDescriptor, from: Double, to: Double, margin: Int) -> WindowDescriptor? {
        // REAL-TIME: bounded by the window count.
        var i = 0
        while i < windowCount {
            let w: WindowDescriptor = windows[i]
            i += 1
            if w.entry != entry.id || w.frameCount <= 0 { continue }
            let lowOK: Bool = w.startFrame <= 0 || Double(w.startFrame + margin) <= from
            let highOK: Bool = w.endFrame >= entry.frameCount || Double(w.endFrame - margin) >= to
            if lowOK && highOK { return w }
        }
        return nil
    }

    /// The window of one side of a fade over its whole zone.
    func zoneWindow(
        of entry: EntryDescriptor, link: CrossfadeLink, incoming: Bool, margin: Int
    ) -> WindowDescriptor? {
        // REAL-TIME: bounded by the window count.
        if incoming {
            return window(of: entry, from: 0, to: link.geometry.incomingLength, margin: margin)
        }
        return window(
            of: entry, from: link.geometry.outgoingStart, to: link.geometry.outgoingFrames, margin: margin)
    }

    /// Whether this table can play `link` with the platter in `timeline` (one of its two tracks): both entries are
    /// described and still neighbours, and one window of each holds its whole side of the fade.
    func supports(_ link: CrossfadeLink, timeline: UInt64, margin: Int) -> Bool {
        // REAL-TIME: bounded by the window and entry counts.
        guard let outgoing = entry(link.outgoing), let incoming = entry(link.incoming) else { return false }
        if timeline == link.outgoing {
            if outgoing.nextID != link.incoming { return false }
        } else {
            if timeline != link.incoming || incoming.previousID != link.outgoing { return false }
        }
        if Double(outgoing.frameCount) != link.geometry.outgoingFrames { return false }
        if outgoing.sampleRate != link.geometry.outgoingRate { return false }
        if incoming.sampleRate != link.geometry.incomingRate { return false }
        if zoneWindow(of: outgoing, link: link, incoming: false, margin: margin) == nil { return false }
        if zoneWindow(of: incoming, link: link, incoming: true, margin: margin) == nil { return false }
        return true
    }

    /// PCM of the other track of `link` (the incoming one or the outgoing one) over the whole fade, without guard
    /// frames: next to the track's edge its gain is 0.
    func voiceWindow(_ link: CrossfadeLink, incoming: Bool, margin: Int, addressing: SlotAddressing) -> PCMWindow {
        // REAL-TIME: pointer arithmetic only.
        var result = PCMWindow(
            channel0: nil, channel1: nil, startFrame: 0, frameCount: 0, trackFrameCount: Int.max)
        guard let entry = self.entry(incoming ? link.incoming : link.outgoing),
            let w = zoneWindow(of: entry, link: link, incoming: incoming, margin: margin)
        else { return result }
        var channel1: UnsafePointer<Float>?
        if w.channels > 1 { channel1 = UnsafePointer(addressing.core(slot: w.slot, channel: 1)) }
        result = PCMWindow(
            channel0: UnsafePointer(addressing.core(slot: w.slot, channel: 0)), channel1: channel1,
            startFrame: w.startFrame, frameCount: w.frameCount, trackFrameCount: entry.frameCount)
        return result
    }
}

/// The double-buffered table plus the publication atomics. Owns the slot pool (so the pool lives
/// at least as long as anything that can read it through this object).
final class FeedExchange: @unchecked Sendable {
    static let maximumWindows = 8
    static let maximumEntries = 8

    let pool: PCMSlotPool
    /// Generation of the latest table (0 = the empty initial table).
    let published = Atomic<UInt64>(0)
    /// Generation of the table the render thread finished a callback with.
    let acknowledged = Atomic<UInt64>(0)

    /// The crossfade setting, seconds (`Double` bits; 0 = off). Written by the main thread, read by the render thread
    /// and by the feeder. Here, so that it survives a new render state.
    private let crossfadeBits = Atomic<UInt64>(0)
    /// The fade whose two windows the feeder must keep (`CrossfadeDeck.neededLink`): entry ids (0 = none) and length.
    /// Written by every callback before it acknowledges its table. The feeder may read a mix of two callbacks: it
    /// uses the values only for what to keep, and checks that the two entries are neighbours.
    private let fadeOutgoing = Atomic<UInt64>(0)
    private let fadeIncoming = Atomic<UInt64>(0)
    private let fadeSecondsBits = Atomic<UInt64>(0)

    private let windowStorage: UnsafeMutablePointer<WindowDescriptor>
    private let entryStorage: UnsafeMutablePointer<EntryDescriptor>
    private let countStorage: UnsafeMutablePointer<Int>  // [windows0, entries0, windows1, entries1]
    // Instance copies of the static sizes: the render thread never touches a static (no lazy init).
    private let windowsPerTable: Int
    private let entriesPerTable: Int

    init(pool: PCMSlotPool) {
        self.pool = pool
        windowsPerTable = Self.maximumWindows
        entriesPerTable = Self.maximumEntries
        let emptyWindow = WindowDescriptor(
            entry: 0, slot: 0, startFrame: 0, frameCount: 0, channels: 1, headGuard: 0, tailGuard: 0)
        let emptyEntry = EntryDescriptor(id: 0, sampleRate: 48_000, frameCount: 0, nextID: 0, previousID: 0)
        windowStorage = UnsafeMutablePointer<WindowDescriptor>.allocate(capacity: 2 * Self.maximumWindows)
        windowStorage.initialize(repeating: emptyWindow, count: 2 * Self.maximumWindows)
        entryStorage = UnsafeMutablePointer<EntryDescriptor>.allocate(capacity: 2 * Self.maximumEntries)
        entryStorage.initialize(repeating: emptyEntry, count: 2 * Self.maximumEntries)
        countStorage = UnsafeMutablePointer<Int>.allocate(capacity: 4)
        countStorage.initialize(repeating: 0, count: 4)
    }

    deinit {
        windowStorage.deinitialize(count: 2 * Self.maximumWindows)
        windowStorage.deallocate()
        entryStorage.deinitialize(count: 2 * Self.maximumEntries)
        entryStorage.deallocate()
        countStorage.deinitialize(count: 4)
        countStorage.deallocate()
    }

    // MARK: Crossfade

    /// Any thread. The setting in seconds.
    var crossfadeSeconds: Double {
        // REAL-TIME: one atomic load.
        Double(bitPattern: crossfadeBits.load(ordering: .relaxed))
    }

    /// Main thread.
    func setCrossfade(seconds: Double) {
        crossfadeBits.store(seconds.bitPattern, ordering: .relaxed)
    }

    /// Render thread, before the acknowledgement.
    func noteFade(_ link: CrossfadeLink) {
        // REAL-TIME: three atomic stores.
        fadeOutgoing.store(link.outgoing, ordering: .relaxed)
        fadeIncoming.store(link.incoming, ordering: .relaxed)
        fadeSecondsBits.store(link.geometry.seconds.bitPattern, ordering: .relaxed)
    }

    /// Feeder side: the fade to keep the windows of (`outgoing` 0 = none).
    var neededFade: (outgoing: UInt64, incoming: UInt64, seconds: Double) {
        let seconds = Double(bitPattern: fadeSecondsBits.load(ordering: .relaxed))
        return (fadeOutgoing.load(ordering: .relaxed), fadeIncoming.load(ordering: .relaxed), seconds)
    }

    // MARK: Feeder side

    /// True when the render thread has finished with every older table: the spare table and every
    /// slot the latest table does not name may be written.
    var canWrite: Bool {
        acknowledged.load(ordering: .acquiring) == published.load(ordering: .relaxed)
    }

    /// Gives back the memory of every slot the latest table does not name. Nothing happens until the render thread has
    /// acknowledged that table: before, a callback may still be reading an older one (also a crossfade letting go of a
    /// track the queue lost). Every window a scratch, a fade or a gapless crossing can reach is named by the table, and
    /// a new table names a slot only after the feeder has written it again. Returns the number of slots given back.
    @discardableResult
    func giveBackUnusedSlots() -> Int {
        guard canWrite else { return 0 }
        let index = Int(published.load(ordering: .relaxed) & 1)
        let count: Int = countStorage[index * 2]
        let base: UnsafeMutablePointer<WindowDescriptor> = windowStorage + index * Self.maximumWindows
        var given = 0
        for slot in 0..<pool.slotCount where pool.holdsMemory(slot: slot) {
            var named = false
            for i in 0..<count where base[i].slot == slot { named = true }
            if !named && pool.giveBack(slot: slot) { given += 1 }
        }
        return given
    }

    /// Windows of the latest published table (feeder side, for planning).
    func publishedWindows() -> [WindowDescriptor] {
        let index = Int(published.load(ordering: .relaxed) & 1)
        let count = countStorage[index * 2]
        let base = windowStorage + index * Self.maximumWindows
        return (0..<count).map { base[$0] }
    }

    /// Entries of the latest published table (feeder side).
    func publishedEntries() -> [EntryDescriptor] {
        let index = Int(published.load(ordering: .relaxed) & 1)
        let count = countStorage[index * 2 + 1]
        let base = entryStorage + index * Self.maximumEntries
        return (0..<count).map { base[$0] }
    }

    /// Writes the spare table and publishes it. Call only when `canWrite` is true.
    func publish(windows: [WindowDescriptor], entries: [EntryDescriptor]) {
        let generation = published.load(ordering: .relaxed) &+ 1
        let index = Int(generation & 1)
        let windowCount = min(windows.count, Self.maximumWindows)
        let entryCount = min(entries.count, Self.maximumEntries)
        let windowBase = windowStorage + index * Self.maximumWindows
        for i in 0..<windowCount { windowBase[i] = windows[i] }
        let entryBase = entryStorage + index * Self.maximumEntries
        for i in 0..<entryCount { entryBase[i] = entries[i] }
        countStorage[index * 2] = windowCount
        countStorage[index * 2 + 1] = entryCount
        published.store(generation, ordering: .releasing)
    }

    /// Declares every table acknowledged. Only while no render callback can run (engine stopped
    /// and `AVAudioEngine.isRunning == false`), so that the feeder can publish before the start.
    func forceAcknowledge() {
        acknowledged.store(published.load(ordering: .acquiring), ordering: .releasing)
    }

    // MARK: Render side

    /// REAL-TIME: pointer arithmetic only.
    @inline(__always)
    func table(_ generation: UInt64) -> FeedTable {
        let index = Int(generation & 1)
        return FeedTable(
            windows: UnsafePointer(windowStorage + index * windowsPerTable),
            windowCount: countStorage[index * 2],
            entries: UnsafePointer(entryStorage + index * entriesPerTable),
            entryCount: countStorage[index * 2 + 1])
    }
}

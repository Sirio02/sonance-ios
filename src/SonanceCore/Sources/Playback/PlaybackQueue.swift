// The playback queue (SPEC 8 `PlaybackQueue`, ADR 0036): a pure value type, tested on Linux. It knows track IDs
// only; the app resolves them to files and hands the engine a short window (`window(count:)`).

/// Repeat of the queue (SPEC 7.3: off / all / one).
public enum RepeatMode: String, Sendable, Codable, CaseIterable {
    case off
    case all
    case one

    /// The next mode of the player's repeat button.
    public var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// One place in the queue. `entryID` tells apart the same track queued twice.
public struct QueueEntry: Sendable, Equatable, Codable {
    public let entryID: UInt64
    public let trackID: Int64
    /// `SearchKey` of the first credited artist ("" or nil: none); the shuffle keeps equal keys apart.
    public let artistKey: String?

    public init(entryID: UInt64, trackID: Int64, artistKey: String?) {
        self.entryID = entryID
        self.trackID = trackID
        self.artistKey = artistKey
    }
}

/// A track to put in the queue (the entry ID is given by the queue).
public struct QueueTrack: Sendable, Equatable {
    public let trackID: Int64
    public let artistKey: String?

    public init(trackID: Int64, artistKey: String?) {
        self.trackID = trackID
        self.artistKey = artistKey
    }
}

/// The persisted queue (JSON in the app). `version` lets a later app refuse or migrate an older file.
public struct QueueSnapshot: Sendable, Equatable, Codable {
    public static let currentVersion: Int = 1

    public var version: Int
    /// Play order.
    public var entries: [QueueEntry]
    /// Entry IDs in the order before the shuffle; nil when not shuffled.
    public var unshuffledOrder: [UInt64]?
    public var currentIndex: Int?
    /// Seconds into the current track.
    public var position: Double
    public var repeatMode: RepeatMode
    public var nextEntryID: UInt64

    public init(
        version: Int = QueueSnapshot.currentVersion, entries: [QueueEntry], unshuffledOrder: [UInt64]?,
        currentIndex: Int?, position: Double, repeatMode: RepeatMode, nextEntryID: UInt64
    ) {
        self.version = version
        self.entries = entries
        self.unshuffledOrder = unshuffledOrder
        self.currentIndex = currentIndex
        self.position = position
        self.repeatMode = repeatMode
        self.nextEntryID = nextEntryID
    }
}

/// The queue: play order, current place, repeat and shuffle.
///
/// - `entries` is the play order, the list the user sees; `currentIndex` points into it (nil = empty queue).
/// - Shuffle reorders `entries` with the current entry first and keeps the order from before
///   (`unshuffledOrder`): shuffle off returns to it, current entry kept, entries added meanwhile kept.
/// - `next()` / `previous()` are the buttons: with repeat all or one they wrap around the ends. The natural end of a
///   track is `advanceAtTrackEnd()`: with repeat one it stays on the same entry.
public struct PlaybackQueue: Sendable, Equatable {
    public private(set) var entries: [QueueEntry] = []
    public private(set) var currentIndex: Int?
    public var repeatMode: RepeatMode = .off
    /// Entry IDs in the order before the shuffle; nil when not shuffled.
    public private(set) var unshuffledOrder: [UInt64]?
    private var nextEntryID: UInt64 = 1

    public init() {}

    public var isShuffled: Bool { unshuffledOrder != nil }
    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    public var current: QueueEntry? {
        guard let index: Int = currentIndex, entries.indices.contains(index) else { return nil }
        return entries[index]
    }

    /// Entries after the current one, in play order (no wrap).
    public var upNext: ArraySlice<QueueEntry> {
        guard let index: Int = currentIndex else { return [] }
        return entries[(index + 1)...]
    }

    // MARK: Building

    /// Replaces the queue with `tracks`, current = `startAt` (clamped). With `shuffle` the start track comes first
    /// and the rest is shuffled (`disliked`: see `setShuffle`).
    public mutating func replace<G: RandomNumberGenerator>(
        with tracks: [QueueTrack], startAt: Int, shuffle: Bool, disliked: Set<Int64> = [], using generator: inout G
    ) {
        entries = makeEntries(tracks)
        unshuffledOrder = nil
        guard !entries.isEmpty else {
            currentIndex = nil
            return
        }
        currentIndex = min(max(startAt, 0), entries.count - 1)
        if shuffle { setShuffle(true, disliked: disliked, using: &generator) }
    }

    /// Replaces the queue without shuffling.
    public mutating func replace(with tracks: [QueueTrack], startAt: Int) {
        var generator: SystemRandomNumberGenerator = SystemRandomNumberGenerator()
        replace(with: tracks, startAt: startAt, shuffle: false, using: &generator)
    }

    /// "Riproduci dopo": right after the current entry (in the unshuffled order too). Empty queue: they become the
    /// queue, current = the first.
    public mutating func playNext(_ tracks: [QueueTrack]) {
        let added: [QueueEntry] = makeEntries(tracks)
        guard !added.isEmpty else { return }
        guard let index: Int = currentIndex else {
            entries = added
            currentIndex = 0
            unshuffledOrder = nil
            return
        }
        let currentID: UInt64 = entries[index].entryID
        entries.insert(contentsOf: added, at: index + 1)
        if var order: [UInt64] = unshuffledOrder {
            let at: Int = (order.firstIndex(of: currentID) ?? (order.count - 1)) + 1
            order.insert(contentsOf: added.map { (entry: QueueEntry) -> UInt64 in entry.entryID }, at: at)
            unshuffledOrder = order
        }
    }

    /// "Aggiungi in coda": at the end. Empty queue: they become the queue, current = the first.
    public mutating func append(_ tracks: [QueueTrack]) {
        let added: [QueueEntry] = makeEntries(tracks)
        guard !added.isEmpty else { return }
        entries.append(contentsOf: added)
        if currentIndex == nil {
            currentIndex = 0
            unshuffledOrder = nil
            return
        }
        if unshuffledOrder != nil {
            unshuffledOrder?.append(contentsOf: added.map { (entry: QueueEntry) -> UInt64 in entry.entryID })
        }
    }

    // MARK: Moving through

    /// The next button. Returns false (nothing changes) at the end with repeat off.
    @discardableResult
    public mutating func next() -> Bool {
        guard let index: Int = currentIndex else { return false }
        if index + 1 < entries.count {
            currentIndex = index + 1
            return true
        }
        guard repeatMode != .off else { return false }
        currentIndex = 0
        return true
    }

    /// The previous button (the 3 s rule is the player's). Returns false at the start with repeat off.
    @discardableResult
    public mutating func previous() -> Bool {
        guard let index: Int = currentIndex else { return false }
        if index > 0 {
            currentIndex = index - 1
            return true
        }
        guard repeatMode != .off, !entries.isEmpty else { return false }
        currentIndex = entries.count - 1
        return true
    }

    /// The current track ended by itself. Returns false when the queue is over (repeat off, last entry): the
    /// current entry stays.
    @discardableResult
    public mutating func advanceAtTrackEnd() -> Bool {
        if repeatMode == .one { return currentIndex != nil }
        return next()
    }

    /// Makes the entry at `index` current (a tap in the queue list).
    public mutating func jump(to index: Int) {
        guard entries.indices.contains(index) else { return }
        currentIndex = index
    }

    /// Makes the entry with `entryID` current. Returns false when it is not in the queue.
    @discardableResult
    public mutating func jump(toEntry entryID: UInt64) -> Bool {
        guard let index: Int = entries.firstIndex(where: { (entry: QueueEntry) -> Bool in entry.entryID == entryID })
        else { return false }
        currentIndex = index
        return true
    }

    /// The engine's window: the current entry, then up to `count - 1` that follow in play order. With repeat all
    /// the window wraps to the start, never listing an entry twice; with repeat one it is the current entry alone.
    /// `loopsCurrent`: the engine must loop that single entry (repeat one, or repeat all of a one-entry queue).
    public func window(count: Int) -> [QueueEntry] {
        guard let index: Int = currentIndex, count > 0 else { return [] }
        var result: [QueueEntry] = [entries[index]]
        if repeatMode == .one { return result }
        let limit: Int = min(count, entries.count)
        var position: Int = index
        while result.count < limit {
            position += 1
            if position >= entries.count {
                guard repeatMode == .all else { break }
                position = 0
            }
            result.append(entries[position])
        }
        return result
    }

    /// The engine loops the current entry by itself (see `window(count:)`).
    public var loopsCurrent: Bool {
        repeatMode == .one || (repeatMode == .all && entries.count == 1)
    }

    // MARK: Editing

    /// Moves the entries at `offsets` before `destination` (indices of `entries` before the move, as SwiftUI's
    /// `onMove`). The current entry stays current wherever it lands.
    public mutating func move(fromOffsets offsets: [Int], toOffset destination: Int) {
        let valid: [Int] = Array(Set(offsets.filter { (i: Int) -> Bool in entries.indices.contains(i) })).sorted()
        guard !valid.isEmpty, destination >= 0, destination <= entries.count else { return }
        let currentID: UInt64? = current?.entryID
        let moving: [QueueEntry] = valid.map { (i: Int) -> QueueEntry in entries[i] }
        let before: Int = valid.filter { (i: Int) -> Bool in i < destination }.count
        var rest: [QueueEntry] = []
        rest.reserveCapacity(entries.count - moving.count)
        let movingSet: Set<Int> = Set(valid)
        for (i, entry) in entries.enumerated() where !movingSet.contains(i) {
            rest.append(entry)
        }
        rest.insert(contentsOf: moving, at: destination - before)
        entries = rest
        restoreCurrent(currentID)
    }

    /// Removes the entries with these IDs. Removing the current entry makes the one that followed it current (else
    /// the one before, else none). Returns true when the current entry changed.
    @discardableResult
    public mutating func remove(entryIDs: Set<UInt64>) -> Bool {
        guard !entryIDs.isEmpty, let index: Int = currentIndex else { return false }
        let currentID: UInt64 = entries[index].entryID
        let removingCurrent: Bool = entryIDs.contains(currentID)
        var replacementID: UInt64?
        if removingCurrent {
            let kept: (QueueEntry) -> Bool = { (e: QueueEntry) -> Bool in !entryIDs.contains(e.entryID) }
            if let after: QueueEntry = entries[(index + 1)...].first(where: kept) {
                replacementID = after.entryID
            } else if let before: QueueEntry = entries[..<index].last(where: kept) {
                replacementID = before.entryID
            }
        }
        entries.removeAll { (entry: QueueEntry) -> Bool in entryIDs.contains(entry.entryID) }
        unshuffledOrder?.removeAll { (id: UInt64) -> Bool in entryIDs.contains(id) }
        if entries.isEmpty {
            currentIndex = nil
            unshuffledOrder = nil
            return true
        }
        restoreCurrent(removingCurrent ? replacementID : currentID)
        return removingCurrent
    }

    /// Keeps only the entries whose track is still in the library (after a restore or a deletion).
    @discardableResult
    public mutating func retainTracks(_ isKnown: (Int64) -> Bool) -> Bool {
        let gone: Set<UInt64> = Set(entries.filter { (e: QueueEntry) -> Bool in !isKnown(e.trackID) }.map {
            (e: QueueEntry) -> UInt64 in e.entryID
        })
        return remove(entryIDs: gone)
    }

    /// Other tracks in the place of these (track ID to track), except in the current entry: a guest that is in the library
    /// now (ADR 0053 #9). The entries keep their IDs, so the order before the shuffle and the engine's window still
    /// hold. Returns false when nothing changed.
    @discardableResult
    public mutating func replaceTracks(_ tracks: [Int64: QueueTrack]) -> Bool {
        var changed: Bool = false
        for index: Int in entries.indices where index != currentIndex {
            guard let track: QueueTrack = tracks[entries[index].trackID] else { continue }
            entries[index] = QueueEntry(
                entryID: entries[index].entryID, trackID: track.trackID, artistKey: track.artistKey)
            changed = true
        }
        return changed
    }

    public mutating func clear() {
        entries = []
        currentIndex = nil
        unshuffledOrder = nil
    }

    // MARK: Shuffle

    /// Shuffle on: the current entry first, every other entry once, in random order, keeping equal artists apart
    /// where the queue allows it. Shuffle off: back to the order from before, on the same current entry. Turning on
    /// while already on reshuffles. Tracks in `disliked` ("non mi piace", SPEC 10) weigh `dislikedWeight`: they tend
    /// to come late, none is left out.
    public mutating func setShuffle<G: RandomNumberGenerator>(
        _ on: Bool, disliked: Set<Int64> = [], using generator: inout G
    ) {
        guard let index: Int = currentIndex else {
            unshuffledOrder = nil
            return
        }
        let currentEntry: QueueEntry = entries[index]
        if on {
            if unshuffledOrder == nil {
                unshuffledOrder = entries.map { (entry: QueueEntry) -> UInt64 in entry.entryID }
            }
            var others: [QueueEntry] = entries
            others.remove(at: index)
            PlaybackQueue.shuffle(&others, disliked: disliked, using: &generator)
            entries = PlaybackQueue.spreadArtists([currentEntry] + others)
            currentIndex = 0
        } else {
            guard let order: [UInt64] = unshuffledOrder else { return }
            var byID: [UInt64: QueueEntry] = [:]
            for entry: QueueEntry in entries { byID[entry.entryID] = entry }
            var restored: [QueueEntry] = order.compactMap { (id: UInt64) -> QueueEntry? in byID.removeValue(forKey: id) }
            // Entries the unshuffled order does not know (none expected): kept at the end, in play order.
            for entry: QueueEntry in entries where byID[entry.entryID] != nil {
                restored.append(entry)
            }
            entries = restored
            unshuffledOrder = nil
            restoreCurrent(currentEntry.entryID)
        }
    }

    public mutating func setShuffle(_ on: Bool, disliked: Set<Int64> = []) {
        var generator: SystemRandomNumberGenerator = SystemRandomNumberGenerator()
        setShuffle(on, disliked: disliked, using: &generator)
    }

    /// Weight of a disliked track in the shuffle (any other track: 1). `shuffle(_:disliked:using:)` depends on it
    /// being 1/4.
    public static let dislikedWeight: Double = 0.25

    /// Random order: plain Fisher–Yates when no entry is disliked, else weighted sampling without replacement
    /// (Efraimidis–Spirakis: descending `u^(1/weight)`, so a disliked track's key is `u^4`).
    private static func shuffle<G: RandomNumberGenerator>(
        _ list: inout [QueueEntry], disliked: Set<Int64>, using generator: inout G
    ) {
        let weighted: Bool = !disliked.isEmpty
            && list.contains { (entry: QueueEntry) -> Bool in disliked.contains(entry.trackID) }
        guard weighted else {
            list.shuffle(using: &generator)
            return
        }
        var keyed: [(key: Double, index: Int)] = []
        keyed.reserveCapacity(list.count)
        for (index, entry) in list.enumerated() {
            let u: Double = Double.random(in: 0..<1, using: &generator)
            keyed.append((key: disliked.contains(entry.trackID) ? u * u * u * u : u, index: index))
        }
        keyed.sort { (a: (key: Double, index: Int), b: (key: Double, index: Int)) -> Bool in
            a.key != b.key ? a.key > b.key : a.index < b.index
        }
        let source: [QueueEntry] = list
        list = keyed.map { (item: (key: Double, index: Int)) -> QueueEntry in source[item.index] }
    }

    /// Anti-clump: rebuilds the list in its (random) order, taking at each step the first entry whose artist differs
    /// from the one just placed. When one artist would otherwise run out of gaps (its remaining count exceeds all
    /// the others), its next entry is taken at once. The first entry never moves; entries without an artist key never
    /// clash; when only one artist is left, the rest follows in order (clumps are then unavoidable).
    public static func spreadArtists(_ list: [QueueEntry]) -> [QueueEntry] {
        guard list.count > 2 else { return list }
        let pending: [QueueEntry] = Array(list.dropFirst())
        var result: [QueueEntry] = [list[0]]
        result.reserveCapacity(list.count)
        var taken: [Bool] = Array(repeating: false, count: pending.count)
        var counts: [String: Int] = [:]
        for entry: QueueEntry in pending {
            if let artist: String = key(entry) { counts[artist, default: 0] += 1 }
        }
        // buckets[c] = how many artists have c entries left; maxCount = the largest c in use.
        var buckets: [Int] = Array(repeating: 0, count: pending.count + 1)
        for (_, count) in counts { buckets[count] += 1 }
        var maxCount: Int = buckets.lastIndex { (n: Int) -> Bool in n > 0 } ?? 0
        var cursor: Int = 0
        var remaining: Int = pending.count
        while remaining > 0 {
            while cursor < pending.count && taken[cursor] { cursor += 1 }
            let previous: String? = key(result[result.count - 1])
            var forced: String?
            if maxCount > 0 && maxCount > remaining - maxCount {
                let previousIsTop: Bool = previous.map { (artist: String) -> Bool in counts[artist] == maxCount } ?? false
                if !previousIsTop {
                    forced = counts.first { (pair: (key: String, value: Int)) -> Bool in pair.value == maxCount }?.key
                }
            }
            var pick: Int?
            var i: Int = cursor
            while i < pending.count {
                if !taken[i] {
                    let artist: String? = key(pending[i])
                    if let wanted: String = forced {
                        if artist == wanted {
                            pick = i
                            break
                        }
                    } else if artist == nil || artist != previous {
                        pick = i
                        break
                    }
                }
                i += 1
            }
            guard let chosen: Int = pick else {
                // Every entry left has the artist just placed: the rest in order.
                for index: Int in cursor..<pending.count where !taken[index] {
                    result.append(pending[index])
                }
                break
            }
            taken[chosen] = true
            result.append(pending[chosen])
            remaining -= 1
            if let artist: String = key(pending[chosen]), let count: Int = counts[artist] {
                buckets[count] -= 1
                if count > 1 {
                    buckets[count - 1] += 1
                    counts[artist] = count - 1
                } else {
                    counts[artist] = nil
                }
                while maxCount > 0 && buckets[maxCount] == 0 { maxCount -= 1 }
            }
        }
        return result
    }

    private static func key(_ entry: QueueEntry) -> String? {
        guard let artist: String = entry.artistKey, !artist.isEmpty else { return nil }
        return artist
    }

    // MARK: Persistence

    public func snapshot(position: Double) -> QueueSnapshot {
        QueueSnapshot(
            entries: entries, unshuffledOrder: unshuffledOrder, currentIndex: currentIndex,
            position: max(position, 0), repeatMode: repeatMode, nextEntryID: nextEntryID)
    }

    /// The queue of a snapshot; nil for a snapshot from a newer version. Inconsistent parts are repaired: a
    /// current index out of range becomes the first entry, an unshuffled order that does not list exactly the
    /// entries is dropped.
    public init?(snapshot: QueueSnapshot) {
        guard snapshot.version <= QueueSnapshot.currentVersion else { return nil }
        var seen: Set<UInt64> = []
        entries = snapshot.entries.filter { (entry: QueueEntry) -> Bool in seen.insert(entry.entryID).inserted }
        repeatMode = snapshot.repeatMode
        let highest: UInt64 = entries.map { (entry: QueueEntry) -> UInt64 in entry.entryID }.max() ?? 0
        nextEntryID = max(snapshot.nextEntryID, highest &+ 1)
        if entries.isEmpty {
            currentIndex = nil
        } else if let index: Int = snapshot.currentIndex, entries.indices.contains(index) {
            currentIndex = index
        } else {
            currentIndex = 0
        }
        if let order: [UInt64] = snapshot.unshuffledOrder, order.count == entries.count, Set(order) == seen {
            unshuffledOrder = order
        } else {
            unshuffledOrder = nil
        }
    }

    // MARK: Private

    private mutating func makeEntries(_ tracks: [QueueTrack]) -> [QueueEntry] {
        var result: [QueueEntry] = []
        result.reserveCapacity(tracks.count)
        for track: QueueTrack in tracks {
            result.append(QueueEntry(entryID: nextEntryID, trackID: track.trackID, artistKey: track.artistKey))
            nextEntryID &+= 1
        }
        return result
    }

    private mutating func restoreCurrent(_ entryID: UInt64?) {
        guard !entries.isEmpty else {
            currentIndex = nil
            return
        }
        if let id: UInt64 = entryID,
            let index: Int = entries.firstIndex(where: { (entry: QueueEntry) -> Bool in entry.entryID == id }) {
            currentIndex = index
        } else {
            currentIndex = min(currentIndex ?? 0, entries.count - 1)
        }
    }
}

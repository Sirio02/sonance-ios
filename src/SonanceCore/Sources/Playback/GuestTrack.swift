// The guests of the player (slice 8.2, ADR 0052): tracks of "Scopri" that play on the disc without being in the library.
// Pure rules, tested on Linux: who is a guest, which file is downloaded now, what leaves the temporary folder.

/// The one check for "this track leaves no trace": no listens, ratings, playlists, lyrics, patina, even volume, queue
/// restore or backup. A library track has a positive ID (SQLite gives them from 1).
public enum GuestTrack {
    public static func isGuest(_ trackID: Int64) -> Bool {
        return trackID < 0
    }
}

extension PlaybackQueue {
    /// A queue with a guest is never stored: its files are temporary and its IDs mean nothing after this launch.
    public var hasGuests: Bool {
        return entries.contains { (entry: QueueEntry) -> Bool in GuestTrack.isGuest(entry.trackID) }
    }
}

/// A track of a record of "Scopri".
public struct GuestKey: Sendable, Hashable {
    public let recordID: String
    /// Path inside the item.
    public let fileName: String

    public init(recordID: String, fileName: String) {
        self.recordID = recordID
        self.fileName = fileName
    }
}

/// Negative IDs, the same for the same track as long as the app runs.
public struct GuestIDs: Sendable {
    private var ids: [GuestKey: Int64] = [:]
    private var keys: [Int64: GuestKey] = [:]

    public init() {}

    public mutating func id(for key: GuestKey) -> Int64 {
        if let known: Int64 = ids[key] { return known }
        let id: Int64 = -Int64(ids.count + 1)
        ids[key] = id
        keys[id] = key
        return id
    }

    public func key(of id: Int64) -> GuestKey? {
        return keys[id]
    }
}

/// What the player and the open page would like to have on the phone.
public struct GuestDemand: Sendable, Equatable {
    /// The user waits for it: a tap on "Ascolta", or the current entry of the queue.
    public var wanted: Int64?
    /// The next entry of the queue.
    public var upcoming: Int64?
    /// The first track of the record whose page is open.
    public var preload: Int64?
    /// The next track of a record being added to the library.
    public var keep: Int64?

    public init(wanted: Int64? = nil, upcoming: Int64? = nil, preload: Int64? = nil, keep: Int64? = nil) {
        self.wanted = wanted
        self.upcoming = upcoming
        self.preload = preload
        self.keep = keep
    }

    public var all: Set<Int64> {
        return Set([wanted, upcoming, preload, keep].compactMap { (id: Int64?) -> Int64? in id })
    }

    /// The one file to download now, nil for none. `running`: the one being downloaded. `isOpen`: false for a track that
    /// is already here or was refused.
    ///
    /// The one the user waits for comes before everything, and while it is wanted nothing else is asked (refused: the site
    /// does not answer). The others do not interrupt each other; a download nobody asks for any more stops.
    public func next(running: Int64?, isOpen: (Int64) -> Bool) -> Int64? {
        if let wanted: Int64 = wanted { return isOpen(wanted) ? wanted : nil }
        if let running: Int64 = running, isOpen(running), [upcoming, preload, keep].contains(running) {
            return running
        }
        if let upcoming: Int64 = upcoming, isOpen(upcoming) { return upcoming }
        if let preload: Int64 = preload, isOpen(preload) { return preload }
        if let keep: Int64 = keep, isOpen(keep) { return keep }
        return nil
    }
}

/// A file of the temporary folder.
public struct GuestFile: Sendable, Equatable {
    public let name: String
    public let bytes: Int64
    /// Seconds since any fixed date: when it was last put on the disc.
    public let usedAt: Double

    public init(name: String, bytes: Int64, usedAt: Double) {
        self.name = name
        self.bytes = bytes
        self.usedAt = usedAt
    }
}

public enum GuestRules {
    /// The temporary folder: about 30 tracks.
    public static let folderLimit: Int64 = 300_000_000
    /// A download that has not brought a byte after this offers another record (ADR 0051).
    public static let lateSeconds: Double = 20
    /// Tries for a track the user waits for, before "Riprova".
    public static let attempts: Int = 3

    /// The files to delete so that the folder stays within `limit`: the least recently used first, never one in `kept`.
    public static func leaving(_ files: [GuestFile], kept: Set<String>, limit: Int64 = folderLimit) -> [String] {
        var total: Int64 = files.reduce(0) { (sum: Int64, file: GuestFile) -> Int64 in sum + max(file.bytes, 0) }
        var names: [String] = []
        let oldest: [GuestFile] = files.sorted { (a: GuestFile, b: GuestFile) -> Bool in
            a.usedAt == b.usedAt ? a.name < b.name : a.usedAt < b.usedAt
        }
        for file: GuestFile in oldest where total > limit && !kept.contains(file.name) {
            names.append(file.name)
            total -= max(file.bytes, 0)
        }
        return names
    }
}

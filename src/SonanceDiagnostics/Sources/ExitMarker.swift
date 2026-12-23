import Foundation

/// Unclean-exit marker (ADR 0020, slice 2.2). The app records whether it is in the foreground or the background;
/// at the next launch a record still saying "foreground" means the previous run ended while the user was in
/// the app: a crash, a watchdog kill or a memory kill. iOS also ends suspended apps silently, but only in the
/// background, so those count as clean. A run that ended while audio played in the background is reported
/// apart: a crash or memory kill stops the music, but so does the user closing the app from the switcher.
/// A reinstall (re-sign or new build) while the app was open is not a crash either, nor is a run that ended while the app
/// was inactive: swiping an open app away from the switcher looked like a crash until slice 7.0.
public struct ExitMarker: Sendable {
    public enum Phase: String, Codable, Sendable {
        case foreground
        /// On the way out of the foreground: the app switcher is open, or a call or a system panel covers the app.
        case inactive
        case background
        /// In the background with audio playing (the process is not suspended).
        case backgroundAudio
    }

    /// What the marker file holds.
    public struct Record: Codable, Equatable, Sendable {
        public var phase: Phase
        public var since: Date
        public var build: String
        public var launches: Int
        public var uncleanCount: Int
        public var lastUnclean: Date?
        /// Runs that ended during background playback (crash, memory kill or closed from the switcher).
        public var audioEndCount: Int = 0
    }

    public enum PreviousExit: Equatable, Sendable {
        /// No marker yet (first launch after install, or the data container was wiped).
        case firstLaunch
        case clean
        /// The previous run ended in the foreground. `since` is when it last entered the foreground.
        case uncleanInForeground(since: Date, build: String)
        /// The previous run ended with the app switcher open: the user swiped the app away.
        case closedFromSwitcher(since: Date, build: String)
        /// The previous run ended while audio played in the background.
        case endedDuringBackgroundAudio(since: Date, build: String)
        /// The previous run ended in the foreground because the app was reinstalled (new build or re-sign).
        case reinstalledWhileOpen(build: String)
    }

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Call once per launch, before any `setPhase`. Classifies how the previous run ended and starts a new record.
    /// `installedAt` is when the current install was signed (the profile's creation date), if known.
    @discardableResult
    public func launch(
        build: String, phase: Phase, now: Date, installedAt: Date? = nil
    ) -> (previous: PreviousExit, record: Record) {
        let old = read()
        let previous: PreviousExit
        var record = Record(phase: phase, since: now, build: build, launches: 1, uncleanCount: 0, lastUnclean: nil)
        if let old {
            record.launches = old.launches + 1
            record.uncleanCount = old.uncleanCount
            record.lastUnclean = old.lastUnclean
            record.audioEndCount = old.audioEndCount
            let reinstalled = old.build != build || (installedAt.map { $0 > old.since } ?? false)
            switch old.phase {
            case .foreground where reinstalled:
                previous = .reinstalledWhileOpen(build: old.build)
            case .foreground:
                previous = .uncleanInForeground(since: old.since, build: old.build)
                record.uncleanCount += 1
                record.lastUnclean = old.since
            case .inactive where !reinstalled:
                previous = .closedFromSwitcher(since: old.since, build: old.build)
            case .backgroundAudio where !reinstalled:
                previous = .endedDuringBackgroundAudio(since: old.since, build: old.build)
                record.audioEndCount += 1
            case .inactive, .backgroundAudio, .background:
                previous = .clean
            }
        } else {
            previous = .firstLaunch
        }
        write(record)
        return (previous, record)
    }

    /// Records a lifecycle change. Writes only when the phase actually changes.
    public func setPhase(_ phase: Phase, now: Date) {
        guard var record = read(), record.phase != phase else { return }
        record.phase = phase
        record.since = now
        write(record)
    }

    public func read() -> Record? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder.marker.decode(Record.self, from: data)
    }

    private func write(_ record: Record) {
        guard let data = try? JSONEncoder.marker.encode(record) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}

extension ExitMarker.Record {
    /// Explicit decoding: records written before `audioEndCount` existed (build 11) must still decode.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decode(ExitMarker.Phase.self, forKey: .phase)
        since = try container.decode(Date.self, forKey: .since)
        build = try container.decode(String.self, forKey: .build)
        launches = try container.decode(Int.self, forKey: .launches)
        uncleanCount = try container.decode(Int.self, forKey: .uncleanCount)
        lastUnclean = try container.decodeIfPresent(Date.self, forKey: .lastUnclean)
        audioEndCount = try container.decodeIfPresent(Int.self, forKey: .audioEndCount) ?? 0
    }
}

extension JSONEncoder {
    /// Seconds since 1970, sorted keys: stable small files.
    static var marker: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var marker: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

import Foundation

/// Unclean-exit marker (ADR 0020, slice 2.2). The app records whether it is in the foreground or the background;
/// at the next launch a record still saying "foreground" means the previous run ended while the user was in
/// the app: a crash, a watchdog kill or a memory kill. iOS also ends suspended apps silently, but only in the
/// background, so those count as clean.
public struct ExitMarker: Sendable {
    public enum Phase: String, Codable, Sendable {
        case foreground
        case background
    }

    /// What the marker file holds.
    public struct Record: Codable, Equatable, Sendable {
        public var phase: Phase
        public var since: Date
        public var build: String
        public var launches: Int
        public var uncleanCount: Int
        public var lastUnclean: Date?
    }

    public enum PreviousExit: Equatable, Sendable {
        /// No marker yet (first launch after install, or the data container was wiped).
        case firstLaunch
        case clean
        /// The previous run ended in the foreground. `since` is when it last entered the foreground.
        case uncleanInForeground(since: Date, build: String)
    }

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Call once per launch, before any `setPhase`. Classifies how the previous run ended and starts a new record.
    @discardableResult
    public func launch(build: String, phase: Phase, now: Date) -> (previous: PreviousExit, record: Record) {
        let old = read()
        let previous: PreviousExit
        var record = Record(phase: phase, since: now, build: build, launches: 1, uncleanCount: 0, lastUnclean: nil)
        if let old {
            record.launches = old.launches + 1
            record.uncleanCount = old.uncleanCount
            record.lastUnclean = old.lastUnclean
            if old.phase == .foreground {
                previous = .uncleanInForeground(since: old.since, build: old.build)
                record.uncleanCount += 1
                record.lastUnclean = old.since
            } else {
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

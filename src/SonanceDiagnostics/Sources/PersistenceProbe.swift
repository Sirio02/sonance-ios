import Foundation

/// Gate condition C4 (ADR 0020): does app data survive a reinstall and a signature expiry? The app keeps one
/// sentinel per storage place (Application Support, Documents, UserDefaults, Keychain). Each launch reads it,
/// counts the launch and writes it back. A sentinel created by an older build proves that place survived
/// every install since; a missing one where an older one existed elsewhere shows which place was wiped.
public struct PersistenceSentinel: Codable, Equatable, Sendable {
    public var created: Date
    public var createdBuild: String
    public var lastSeen: Date
    public var lastBuild: String
    public var launches: Int
}

public enum PersistenceProbe {
    public struct Outcome: Equatable, Sendable {
        public let sentinel: PersistenceSentinel
        /// True when a readable sentinel was already there (the place kept its data).
        public let wasPresent: Bool
        /// The bytes to store back.
        public let encoded: Data
    }

    /// Reads `stored` (nil or unreadable = absent), counts this launch and returns what to store back.
    public static func touch(stored: Data?, build: String, now: Date) -> Outcome {
        var sentinel: PersistenceSentinel
        var present = false
        if let stored, let old = try? JSONDecoder.marker.decode(PersistenceSentinel.self, from: stored) {
            sentinel = old
            sentinel.launches += 1
            present = true
        } else {
            sentinel = PersistenceSentinel(
                created: now, createdBuild: build, lastSeen: now, lastBuild: build, launches: 1
            )
        }
        sentinel.lastSeen = now
        sentinel.lastBuild = build
        let encoded = (try? JSONEncoder.marker.encode(sentinel)) ?? Data()
        return Outcome(sentinel: sentinel, wasPresent: present, encoded: encoded)
    }

    /// File variant: reads, touches and atomically rewrites `fileURL`. Returns nil, writing nothing, when the
    /// file exists but cannot be read (e.g. protected data before the first unlock): a transient failure must
    /// never replace the sentinel with a new one.
    public static func touch(fileURL: URL, build: String, now: Date) -> Outcome? {
        var stored: Data?
        if FileManager.default.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL) else { return nil }
            stored = data
        }
        let outcome = touch(stored: stored, build: build, now: now)
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? outcome.encoded.write(to: fileURL, options: .atomic)
        return outcome
    }
}

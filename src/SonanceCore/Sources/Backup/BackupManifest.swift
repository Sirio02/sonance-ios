// The manifest of a backup folder (ADR 0033 #1): which format, which schema, how many tracks and exactly which audio
// and cover files the backup holds, with their sizes. Pure value types: the folder itself is read by the app, which
// hands `BackupValidator` a listing. Names are hash file names only: no titles, artists or paths.
import Foundation

/// One file of a backup: its name inside `Audio/` or `Covers/` and its size in bytes.
public struct BackupFileEntry: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var bytes: Int64

    public init(name: String, bytes: Int64) {
        self.name = name
        self.bytes = bytes
    }
}

/// `manifest.json`, written last: its presence marks a complete backup.
public struct BackupManifest: Codable, Sendable, Equatable {
    /// The only format this build writes and reads.
    public static let currentFormat: Int = 1
    public static let fileName: String = "manifest.json"
    /// A manifest larger than this (as bytes of JSON) is not read: a real one of 10,000 tracks is about 2 MB.
    public static let maximumEncodedBytes: Int = 16 * 1024 * 1024
    /// More audio or cover entries than this make the manifest invalid.
    public static let maximumEntries: Int = 500_000

    public var format: Int
    public var appVersion: String
    public var build: String
    /// `PRAGMA user_version` of the saved database.
    public var schema: Int
    /// Creation time, milliseconds since 1970.
    public var createdAt: Int64
    public var trackCount: Int
    public var albumCount: Int
    public var artistCount: Int
    public var includesAudio: Bool
    /// Empty when `includesAudio` is false.
    public var audioFiles: [BackupFileEntry]
    public var coverFiles: [BackupFileEntry]

    public init(
        format: Int = BackupManifest.currentFormat,
        appVersion: String,
        build: String,
        schema: Int,
        createdAt: Int64,
        trackCount: Int,
        albumCount: Int,
        artistCount: Int,
        includesAudio: Bool,
        audioFiles: [BackupFileEntry],
        coverFiles: [BackupFileEntry]
    ) {
        self.format = format
        self.appVersion = appVersion
        self.build = build
        self.schema = schema
        self.createdAt = createdAt
        self.trackCount = trackCount
        self.albumCount = albumCount
        self.artistCount = artistCount
        self.includesAudio = includesAudio
        self.audioFiles = audioFiles
        self.coverFiles = coverFiles
    }

    /// The JSON bytes (sorted keys, indented: stable and readable), nil if encoding failed.
    public func encoded() -> [UInt8]? {
        let encoder: JSONEncoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data: Data = try? encoder.encode(self) else { return nil }
        return [UInt8](data)
    }

    /// Reads a manifest. Nil for empty, oversized, truncated or otherwise malformed JSON; never traps. A manifest
    /// that parses can still be refused by `BackupValidator`.
    public static func parse(_ bytes: [UInt8]) -> BackupManifest? {
        if bytes.isEmpty || bytes.count > maximumEncodedBytes { return nil }
        return try? JSONDecoder().decode(BackupManifest.self, from: Data(bytes))
    }

    /// Bytes of every file the manifest lists (audio and covers), saturating at `Int64.max`.
    public var listedBytes: Int64 {
        var total: Int64 = 0
        for entry: BackupFileEntry in audioFiles + coverFiles {
            let added: (partialValue: Int64, overflow: Bool) = total.addingReportingOverflow(max(0, entry.bytes))
            if added.overflow { return Int64.max }
            total = added.partialValue
        }
        return total
    }

    /// Number of audio and cover files the manifest lists.
    public var listedFileCount: Int {
        return audioFiles.count + coverFiles.count
    }
}

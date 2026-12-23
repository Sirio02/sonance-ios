import Foundation
import SonanceAudio
import SonanceCore

/// What is kept of a measured track.
struct MoodRecord: Codable, Sendable, Equatable {
    let id: Int64
    /// The start of the audio file's hash: after a restore the same ID may be another track.
    let hash: String
    /// nil: nothing to measure (silence, or a track that is too short).
    let features: MoodFeatures?
    /// How long the measuring took.
    let seconds: Double

    static func hash(of row: TrackRow) -> String { return String(row.contentHash.prefix(16)) }
}

/// The measures of the mood trial: a file in Caches, not the database, because the trial may never become a feature.
/// One line of JSON per track, added as soon as it is measured: closing the app loses nothing, and a damaged line costs
/// only its own track. iOS may delete the file when space runs out; then the tracks are measured again.
actor MoodFile {
    private struct Header: Codable {
        let mood: Int
    }

    static let standardURL: URL = URL.cachesDirectory.appending(
        path: "mood-measure.jsonl", directoryHint: .notDirectory)

    private let url: URL
    private let version: Int

    /// - Parameter version: a file written with another one is dropped, because its numbers do not compare.
    init(url: URL = MoodFile.standardURL, version: Int = MoodProbe.version) {
        self.url = url
        self.version = version
    }

    func load() -> [Int64: MoodRecord] {
        guard let data: Data = try? Data(contentsOf: url) else { return [:] }
        let lines: [Data] = data.split(separator: 0x0A).map { (line: Data.SubSequence) -> Data in Data(line) }
        let decoder: JSONDecoder = JSONDecoder()
        guard let first: Data = lines.first, let header: Header = try? decoder.decode(Header.self, from: first),
            header.mood == version
        else {
            try? FileManager.default.removeItem(at: url)
            return [:]
        }
        var records: [Int64: MoodRecord] = [:]
        for line: Data in lines.dropFirst() {
            guard let record: MoodRecord = try? decoder.decode(MoodRecord.self, from: line),
                record.features?.isUsable ?? true
            else { continue }
            records[record.id] = record  // measured twice: the last one counts
        }
        return records
    }

    /// False when it could not be written (no space): the measure lives until the app closes.
    func append(_ record: MoodRecord) -> Bool {
        let encoder: JSONEncoder = JSONEncoder()
        do {
            // The line break comes first, so a line cut short by a kill does not spoil the next one too.
            let json: Data = try encoder.encode(record)
            let line: Data = Data([0x0A]) + json
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                let handle: FileHandle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                let start: Data = try encoder.encode(Header(mood: version))
                try (start + line).write(to: url, options: .atomic)
            }
            return true
        } catch {
            return false
        }
    }
}

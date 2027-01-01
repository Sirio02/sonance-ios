import Foundation
import SonanceCore

/// A track whose loudness is to be measured: enough to find its file.
public struct LoudnessJob: Sendable, Equatable {
    public let trackID: Int64
    public let contentHash: String
    public let fileExtension: String

    public init(trackID: Int64, contentHash: String, fileExtension: String) {
        self.trackID = trackID
        self.contentHash = contentHash
        self.fileExtension = fileExtension
    }
}

extension LibraryStore {
    // MARK: - Loudness (slice 7.4, ADR 0050; back with ADR 0067)

    /// True for a track (alias `t`) still to be measured: no ReplayGain track gain that `LoudnessRules` would use (beyond
    /// 60 dB a tag is damaged) and no row in `track_loudness`. An iTunNORM value alone does not count, because a measure
    /// comes before it.
    private static let unmeasured: String = """
        (t.rg_track_gain IS NULL OR abs(t.rg_track_gain) > 60)
        AND NOT EXISTS (SELECT 1 FROM track_loudness m WHERE m.track_id = t.id)
        """

    /// What is known about the loudness of these tracks, for `LoudnessRules.gainDB`. A track with nothing known has
    /// empty facts; an unknown ID is not in the result. Read in blocks of 500, like `tracks(ids:)`.
    public func loudnessFacts(ids: [Int64]) throws -> [Int64: LoudnessFacts] {
        var result: [Int64: LoudnessFacts] = [:]
        let unique: [Int64] = Array(Set(ids))
        var start: Int = 0
        while start < unique.count {
            var block: [Int64] = Array(unique[start..<min(start + 500, unique.count)])
            // Always 500 values (the last one repeated): one SQL text, so one cached statement.
            while block.count < 500 { block.append(block[block.count - 1]) }
            let rows: [(Int64, LoudnessFacts)] = try query(
                """
                SELECT t.id, t.rg_track_gain, t.rg_track_peak, m.lufs, m.peak, t.itunnorm_gain_db
                FROM track t LEFT JOIN track_loudness m ON m.track_id = t.id
                WHERE t.id IN (\(LibraryStore.fiveHundredMarks))
                """,
                block.map { (id: Int64) -> Argument in .integer(id) }
            ) { (row: SQLiteStatement) -> (Int64, LoudnessFacts) in
                var reader: RowReader = RowReader(statement: row)
                let id: Int64 = reader.integer()
                let replayGainDB: Double? = reader.optionalReal()
                let replayPeak: Double? = reader.optionalReal()
                let measuredLUFS: Double? = reader.optionalReal()
                let measuredPeak: Double? = reader.optionalReal()
                let itunnormDB: Double? = reader.optionalReal()
                let facts: LoudnessFacts = LoudnessFacts(
                    replayGainDB: replayGainDB, replayPeak: replayPeak, measuredLUFS: measuredLUFS,
                    measuredPeak: measuredPeak, itunnormDB: itunnormDB)
                return (id, facts)
            }
            for entry: (Int64, LoudnessFacts) in rows { result[entry.0] = entry.1 }
            start += 500
        }
        return result
    }

    /// The next tracks to measure, newest import first. A saved track is not in the next answer, so the work resumes by
    /// itself after a relaunch. `limit` is clamped to 1...1000.
    public func loudnessJobs(limit: Int) throws -> [LoudnessJob] {
        let size: Int = LibraryStore.clamp(limit, 1, 1000)
        return try query(
            """
            SELECT t.id, t.content_hash, t.file_ext FROM track t
            WHERE \(LibraryStore.unmeasured)
            ORDER BY t.added_at DESC, t.id DESC LIMIT ?
            """,
            [.integer(Int64(size))]
        ) { (row: SQLiteStatement) -> LoudnessJob in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let contentHash: String = reader.text()
            let fileExtension: String = reader.text()
            return LoudnessJob(trackID: trackID, contentHash: contentHash, fileExtension: fileExtension)
        }
    }

    /// Those of `ids` that are still to be measured, in the order given: what plays now and what comes next. At most 500.
    public func loudnessJobs(ids: [Int64]) throws -> [LoudnessJob] {
        var block: [Int64] = Array(ids.prefix(500))
        guard let last: Int64 = block.last else { return [] }
        while block.count < 500 { block.append(last) }
        let found: [LoudnessJob] = try query(
            """
            SELECT t.id, t.content_hash, t.file_ext FROM track t
            WHERE t.id IN (\(LibraryStore.fiveHundredMarks)) AND \(LibraryStore.unmeasured)
            """,
            block.map { (id: Int64) -> Argument in .integer(id) }
        ) { (row: SQLiteStatement) -> LoudnessJob in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let contentHash: String = reader.text()
            let fileExtension: String = reader.text()
            return LoudnessJob(trackID: trackID, contentHash: contentHash, fileExtension: fileExtension)
        }
        var seen: Set<Int64> = []
        return ids.compactMap { (id: Int64) -> LoudnessJob? in
            guard seen.insert(id).inserted else { return nil }
            return found.first { (job: LoudnessJob) -> Bool in job.trackID == id }
        }
    }

    /// How many tracks `loudnessJobs(limit:)` would give without a limit.
    public func pendingLoudnessCount() throws -> Int {
        let counts: [Int] = try query("SELECT count(*) FROM track t WHERE \(LibraryStore.unmeasured)") {
            (row: SQLiteStatement) -> Int in
            return Int(clamping: row.columnInt64(at: 0))
        }
        return counts.first ?? 0
    }

    /// Stores a measure, in place of an earlier one. A nil `lufs` (silence, or a file that cannot be read) is stored
    /// too, so the track is not measured again. A value that is not finite is stored as unknown. Throws
    /// `LibraryError.notFound` when there is no such track (it was deleted while it was measured).
    public func saveLoudness(trackID: Int64, lufs: Double?, peak: Double) throws {
        let saved: Int = try run(
            """
            INSERT INTO track_loudness (track_id, lufs, peak, measured_at)
            SELECT id, ?, ?, ? FROM track WHERE id = ?
            ON CONFLICT(track_id) DO UPDATE SET
                lufs = excluded.lufs, peak = excluded.peak, measured_at = excluded.measured_at
            """,
            [.optionalReal(lufs), .optionalReal(peak), .integer(clock()), .integer(trackID)]
        )
        if saved == 0 { throw LibraryError.notFound }
    }
}

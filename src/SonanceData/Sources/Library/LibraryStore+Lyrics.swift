import Foundation
import SonanceCore

/// The stored lyrics of a track, or the memory of a miss (`track_lyrics`).
public struct TrackLyricsRecord: Sendable, Equatable {
    public let kind: LyricsKind
    /// LRC text; only for `.synced`.
    public let synced: String?
    public let plain: String?
    /// The user's correction: positive = the text comes later.
    public let offsetMs: Int
    /// When the question was asked, ms.
    public let askedAt: Int64
    /// The song it was found for (`LyricsSong.key`); nil when it was not noted.
    public let song: String?

    public init(
        kind: LyricsKind, synced: String? = nil, plain: String? = nil, offsetMs: Int = 0, askedAt: Int64,
        song: String? = nil
    ) {
        self.kind = kind
        self.synced = synced
        self.plain = plain
        self.offsetMs = offsetMs
        self.askedAt = askedAt
        self.song = song
    }
}

extension LibraryStore {
    // MARK: - Lyrics (slice 6.3, ADR 0046)

    public func lyrics(trackID: Int64) throws -> TrackLyricsRecord? {
        return try query(
            "SELECT kind, synced, plain, offset_ms, asked_at, song FROM track_lyrics WHERE track_id = ?",
            [.integer(trackID)]
        ) { (row: SQLiteStatement) -> TrackLyricsRecord in
            var reader: RowReader = RowReader(statement: row)
            // An unknown kind comes from a newer app: asked again rather than trusted.
            let kind: LyricsKind = LyricsKind(rawValue: Int(clamping: reader.integer())) ?? .missing
            let synced: String? = reader.optionalText()
            let plain: String? = reader.optionalText()
            let offset: Int = Int(clamping: reader.integer())
            return TrackLyricsRecord(
                kind: kind, synced: synced, plain: plain, offsetMs: LyricsRules.clampedOffset(offset),
                askedAt: reader.integer(), song: reader.optionalText())
        }.first
    }

    /// Stores an answer in place of the old one, unless that one is of the same song and worth more (timed over untimed
    /// over nothing): then only its date moves. "Rimuovi testo" always goes through. The user's correction stays with
    /// the same timed text and goes with another. False when the track is gone.
    @discardableResult
    public func storeLyrics(
        trackID: Int64, kind: LyricsKind, synced: String?, plain: String?, askedAt: Int64, song: String? = nil
    ) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            let known: [Int64] = try self.query("SELECT id FROM track WHERE id = ?", [.integer(trackID)]) {
                (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0)
            }
            if known.isEmpty { return false }
            if kind != .removed, let old: TrackLyricsRecord = try self.lyrics(trackID: trackID),
                old.kind.worth > kind.worth, LyricsSong.isSame(old.song, song)
            {
                _ = try self.run(
                    "UPDATE track_lyrics SET asked_at = ? WHERE track_id = ?", [.integer(askedAt), .integer(trackID)])
                return true
            }
            _ = try self.run(
                """
                INSERT INTO track_lyrics (track_id, kind, synced, plain, offset_ms, asked_at, song)
                VALUES (?, ?, ?, ?, 0, ?, ?)
                ON CONFLICT(track_id) DO UPDATE SET
                    kind = excluded.kind, plain = excluded.plain, asked_at = excluded.asked_at,
                    song = excluded.song,
                    offset_ms = CASE WHEN track_lyrics.synced IS excluded.synced THEN track_lyrics.offset_ms ELSE 0 END,
                    synced = excluded.synced
                """,
                [
                    .integer(trackID), .integer(Int64(kind.rawValue)), .optionalText(synced), .optionalText(plain),
                    .integer(askedAt), .optionalText(song),
                ]
            )
            return true
        }
    }

    public func setLyricsOffset(trackID: Int64, milliseconds: Int) throws {
        _ = try run(
            "UPDATE track_lyrics SET offset_ms = ? WHERE track_id = ?",
            [.integer(Int64(LyricsRules.clampedOffset(milliseconds))), .integer(trackID)])
    }

    /// The tracks with words on the device (the mark in the lists).
    public func trackIDsWithLyrics() throws -> Set<Int64> {
        return Set(
            try query("SELECT track_id FROM track_lyrics WHERE kind IN (1, 2)") { (row: SQLiteStatement) -> Int64 in
                row.columnInt64(at: 0)
            })
    }

    /// Answers per kind, for the Diagnostics report.
    public func lyricsCounts() throws -> [LyricsKind: Int] {
        let rows: [(kind: Int64, count: Int64)] = try query("SELECT kind, count(*) FROM track_lyrics GROUP BY kind") {
            (row: SQLiteStatement) -> (kind: Int64, count: Int64) in
            var reader: RowReader = RowReader(statement: row)
            let kind: Int64 = reader.integer()
            return (kind: kind, count: reader.integer())
        }
        var result: [LyricsKind: Int] = [:]
        for row: (kind: Int64, count: Int64) in rows {
            guard let kind: LyricsKind = LyricsKind(rawValue: Int(clamping: row.kind)) else { continue }
            result[kind] = Int(clamping: row.count)
        }
        return result
    }
}

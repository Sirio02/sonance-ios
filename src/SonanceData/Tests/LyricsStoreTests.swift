import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Migration 10 and the lyrics of the tracks (slice 6.3). Every name and line is invented.
final class LyricsStoreTests: XCTestCase {
    private let lrc: String = "[00:01.00]il faro gira"

    private func track(_ store: LibraryStore, _ hash: String = "a") async throws -> Int64 {
        return try await store.insertTrack(
            NewTrack(contentHash: hash, fileExtension: "m4a", byteSize: 10, title: "Lanterna")).id
    }

    func testATextIsReadBackAndMarksItsTrack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let id: Int64 = try await track(store)
        let other: Int64 = try await track(store, "b")
        let before: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertNil(before)
        let stored: Bool = try await store.storeLyrics(
            trackID: id, kind: .synced, synced: lrc, plain: "il faro gira", askedAt: 7)
        XCTAssertTrue(stored)
        _ = try await store.storeLyrics(trackID: other, kind: .instrumental, synced: nil, plain: nil, askedAt: 7)
        let read: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(read, TrackLyricsRecord(kind: .synced, synced: lrc, plain: "il faro gira", askedAt: 7))
        let marked: Set<Int64> = try await store.trackIDsWithLyrics()
        XCTAssertEqual(marked, [id], "an instrumental has no words")
        let counts: [LyricsKind: Int] = try await store.lyricsCounts()
        XCTAssertEqual(counts, [.synced: 1, .instrumental: 1])
        let nobody: Bool = try await store.storeLyrics(
            trackID: 999, kind: .missing, synced: nil, plain: nil, askedAt: 7)
        XCTAssertFalse(nobody)
    }

    func testTheOffsetStaysWithTheSameTextOnly() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let id: Int64 = try await track(store)
        _ = try await store.storeLyrics(trackID: id, kind: .synced, synced: lrc, plain: nil, askedAt: 1)
        try await store.setLyricsOffset(trackID: id, milliseconds: 300)
        _ = try await store.storeLyrics(trackID: id, kind: .synced, synced: lrc, plain: "testo", askedAt: 2)
        let same: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(same?.offsetMs, 300)
        XCTAssertEqual(same?.plain, "testo")
        _ = try await store.storeLyrics(trackID: id, kind: .synced, synced: "[00:02.00]altro", plain: nil, askedAt: 3)
        let changed: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(changed?.offsetMs, 0)
        try await store.setLyricsOffset(trackID: id, milliseconds: -99_000)
        let bounded: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(bounded?.offsetMs, -LyricsRules.maxOffsetMs)
    }

    func testAWorseAnswerDoesNotTakeAGoodTextAway() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let id: Int64 = try await track(store)
        _ = try await store.storeLyrics(trackID: id, kind: .synced, synced: lrc, plain: nil, askedAt: 1)
        try await store.setLyricsOffset(trackID: id, milliseconds: 300)
        for kind: LyricsKind in [.missing, .instrumental, .plain] {
            _ = try await store.storeLyrics(
                trackID: id, kind: kind, synced: nil, plain: kind == .plain ? "testo" : nil, askedAt: 9)
            let kept: TrackLyricsRecord? = try await store.lyrics(trackID: id)
            XCTAssertEqual(kept, TrackLyricsRecord(kind: .synced, synced: lrc, plain: nil, offsetMs: 300, askedAt: 9))
        }
        _ = try await store.storeLyrics(trackID: id, kind: .removed, synced: nil, plain: nil, askedAt: 10)
        let removed: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(removed?.kind, .removed)
    }

    /// The track was corrected to another song: the old karaoke does not win over the right words.
    func testAnotherSongsTextIsAlwaysReplaced() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let id: Int64 = try await track(store)
        let wrong: String = LyricsSong.key(title: "Ombra", version: nil, artist: "Ada")
        let right: String = LyricsSong.key(title: "Lanterna", version: nil, artist: "Banda Uno")
        _ = try await store.storeLyrics(trackID: id, kind: .synced, synced: lrc, plain: nil, askedAt: 1, song: wrong)
        _ = try await store.storeLyrics(trackID: id, kind: .plain, synced: nil, plain: "testo", askedAt: 2, song: right)
        let words: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(words, TrackLyricsRecord(kind: .plain, plain: "testo", askedAt: 2, song: right))
        _ = try await store.storeLyrics(trackID: id, kind: .missing, synced: nil, plain: nil, askedAt: 3, song: right)
        let kept: TrackLyricsRecord? = try await store.lyrics(trackID: id)
        XCTAssertEqual(kept, TrackLyricsRecord(kind: .plain, plain: "testo", askedAt: 3, song: right))
    }

    func testTheTextGoesAwayWithTheTrack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let id: Int64 = try await track(store)
        _ = try await store.storeLyrics(trackID: id, kind: .plain, synced: nil, plain: "testo", askedAt: 1)
        _ = try await store.deleteTrack(id: id)
        let marked: Set<Int64> = try await store.trackIDsWithLyrics()
        XCTAssertEqual(marked, [])
    }
}

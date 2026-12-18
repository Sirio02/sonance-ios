import Foundation
import SonanceCore
import XCTest

/// SplitMix64: a seeded generator, so every shuffle in these tests is reproducible.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class PlaybackQueueTests: XCTestCase {
    private func tracks(_ ids: ClosedRange<Int64>, artist: (Int64) -> String? = { _ in nil }) -> [QueueTrack] {
        ids.map { (id: Int64) -> QueueTrack in QueueTrack(trackID: id, artistKey: artist(id)) }
    }

    private func trackIDs(_ queue: PlaybackQueue) -> [Int64] {
        queue.entries.map { (entry: QueueEntry) -> Int64 in entry.trackID }
    }

    private func queue(_ ids: ClosedRange<Int64>, startAt: Int = 0) -> PlaybackQueue {
        var queue: PlaybackQueue = PlaybackQueue()
        queue.replace(with: tracks(ids), startAt: startAt)
        return queue
    }

    // MARK: Order and moving through

    func testReplaceKeepsTheOrderAndClampsTheStart() {
        var q: PlaybackQueue = queue(1...5, startAt: 2)
        XCTAssertEqual(trackIDs(q), [1, 2, 3, 4, 5])
        XCTAssertEqual(q.current?.trackID, 3)
        XCTAssertEqual(q.upNext.map { (e: QueueEntry) -> Int64 in e.trackID }, [4, 5])
        q.replace(with: tracks(1...3), startAt: 99)
        XCTAssertEqual(q.current?.trackID, 3)
        q.replace(with: [], startAt: 0)
        XCTAssertNil(q.current)
        XCTAssertTrue(q.isEmpty)
        XCTAssertFalse(q.next())
    }

    func testEntryIDsAreUniqueEvenForTheSameTrack() {
        var q: PlaybackQueue = queue(1...2)
        q.append(tracks(1...2))
        let ids: [UInt64] = q.entries.map { (e: QueueEntry) -> UInt64 in e.entryID }
        XCTAssertEqual(Set(ids).count, 4)
        XCTAssertEqual(trackIDs(q), [1, 2, 1, 2])
    }

    func testNextAndPreviousWithRepeatOff() {
        var q: PlaybackQueue = queue(1...3)
        XCTAssertFalse(q.previous(), "at the start with repeat off")
        XCTAssertEqual(q.current?.trackID, 1)
        XCTAssertTrue(q.next())
        XCTAssertTrue(q.next())
        XCTAssertEqual(q.current?.trackID, 3)
        XCTAssertFalse(q.next(), "at the end with repeat off")
        XCTAssertFalse(q.advanceAtTrackEnd())
        XCTAssertEqual(q.current?.trackID, 3, "the last entry stays current")
        XCTAssertTrue(q.previous())
        XCTAssertEqual(q.current?.trackID, 2)
    }

    func testRepeatAllWrapsBothWays() {
        var q: PlaybackQueue = queue(1...3, startAt: 2)
        q.repeatMode = .all
        XCTAssertTrue(q.advanceAtTrackEnd())
        XCTAssertEqual(q.current?.trackID, 1)
        XCTAssertTrue(q.previous())
        XCTAssertEqual(q.current?.trackID, 3)
    }

    func testRepeatOneStaysAtTheTrackEndButTheButtonsMove() {
        var q: PlaybackQueue = queue(1...3)
        q.repeatMode = .one
        XCTAssertTrue(q.advanceAtTrackEnd())
        XCTAssertEqual(q.current?.trackID, 1)
        XCTAssertTrue(q.next())
        XCTAssertEqual(q.current?.trackID, 2)
        XCTAssertTrue(q.previous())
        XCTAssertTrue(q.previous(), "repeat one wraps on the buttons too")
        XCTAssertEqual(q.current?.trackID, 3)
    }

    func testRepeatModeCycle() {
        XCTAssertEqual(RepeatMode.off.next, .all)
        XCTAssertEqual(RepeatMode.all.next, .one)
        XCTAssertEqual(RepeatMode.one.next, .off)
    }

    func testJump() {
        var q: PlaybackQueue = queue(1...4)
        q.jump(to: 3)
        XCTAssertEqual(q.current?.trackID, 4)
        q.jump(to: 9)
        XCTAssertEqual(q.current?.trackID, 4, "out of range: nothing changes")
        let second: UInt64 = q.entries[1].entryID
        XCTAssertTrue(q.jump(toEntry: second))
        XCTAssertEqual(q.current?.trackID, 2)
        XCTAssertFalse(q.jump(toEntry: 9_999))
    }

    // MARK: Engine window

    func testWindowFollowsThePlayOrder() {
        var q: PlaybackQueue = queue(1...5, startAt: 3)
        XCTAssertEqual(q.window(count: 3).map { (e: QueueEntry) -> Int64 in e.trackID }, [4, 5])
        q.repeatMode = .all
        XCTAssertEqual(q.window(count: 3).map { (e: QueueEntry) -> Int64 in e.trackID }, [4, 5, 1])
        q.repeatMode = .one
        XCTAssertEqual(q.window(count: 3).map { (e: QueueEntry) -> Int64 in e.trackID }, [4])
        XCTAssertTrue(q.loopsCurrent)
        XCTAssertEqual(PlaybackQueue().window(count: 3), [])
    }

    func testRepeatAllWindowNeverListsAnEntryTwice() {
        var q: PlaybackQueue = queue(1...2, startAt: 1)
        q.repeatMode = .all
        XCTAssertEqual(q.window(count: 3).map { (e: QueueEntry) -> Int64 in e.trackID }, [2, 1])
        XCTAssertFalse(q.loopsCurrent)
        var single: PlaybackQueue = queue(7...7)
        single.repeatMode = .all
        XCTAssertEqual(single.window(count: 3).count, 1)
        XCTAssertTrue(single.loopsCurrent, "repeat all of one entry: the engine loops it")
    }

    // MARK: Play next, append, move, remove

    func testPlayNextGoesRightAfterTheCurrentEntry() {
        var q: PlaybackQueue = queue(1...3)
        q.next()
        q.playNext(tracks(8...9))
        XCTAssertEqual(trackIDs(q), [1, 2, 8, 9, 3])
        XCTAssertEqual(q.current?.trackID, 2)
        q.append(tracks(7...7))
        XCTAssertEqual(trackIDs(q), [1, 2, 8, 9, 3, 7])
    }

    func testAddingToAnEmptyQueueStartsIt() {
        var q: PlaybackQueue = PlaybackQueue()
        q.playNext(tracks(4...5))
        XCTAssertEqual(q.current?.trackID, 4)
        var r: PlaybackQueue = PlaybackQueue()
        r.append(tracks(6...6))
        XCTAssertEqual(r.current?.trackID, 6)
    }

    func testMoveKeepsTheCurrentEntry() {
        var q: PlaybackQueue = queue(1...5, startAt: 1)
        // Move the last entry before the third (SwiftUI onMove semantics).
        q.move(fromOffsets: [4], toOffset: 2)
        XCTAssertEqual(trackIDs(q), [1, 2, 5, 3, 4])
        XCTAssertEqual(q.current?.trackID, 2)
        // Move the current entry itself to the end.
        q.move(fromOffsets: [1], toOffset: 5)
        XCTAssertEqual(trackIDs(q), [1, 5, 3, 4, 2])
        XCTAssertEqual(q.current?.trackID, 2)
        // Several at once, and invalid offsets ignored.
        q.move(fromOffsets: [0, 2, 42], toOffset: 5)
        XCTAssertEqual(trackIDs(q), [5, 4, 2, 1, 3])
        q.move(fromOffsets: [0], toOffset: 99)
        XCTAssertEqual(trackIDs(q), [5, 4, 2, 1, 3], "destination out of range: nothing changes")
    }

    func testRemoveUpcomingAndCurrent() {
        var q: PlaybackQueue = queue(1...5, startAt: 2)
        XCTAssertFalse(q.remove(entryIDs: [q.entries[4].entryID]))
        XCTAssertEqual(trackIDs(q), [1, 2, 3, 4])
        XCTAssertEqual(q.current?.trackID, 3)
        XCTAssertTrue(q.remove(entryIDs: [q.entries[2].entryID]), "removing the current entry")
        XCTAssertEqual(q.current?.trackID, 4, "the one that followed becomes current")
        XCTAssertTrue(q.remove(entryIDs: [q.entries[2].entryID]))
        XCTAssertEqual(q.current?.trackID, 2, "nothing follows: the one before")
        XCTAssertTrue(q.remove(entryIDs: Set(q.entries.map { (e: QueueEntry) -> UInt64 in e.entryID })))
        XCTAssertNil(q.current)
    }

    func testRetainTracksDropsDeletedOnes() {
        var q: PlaybackQueue = queue(1...4, startAt: 1)
        q.retainTracks { (id: Int64) -> Bool in id != 2 && id != 4 }
        XCTAssertEqual(trackIDs(q), [1, 3])
        XCTAssertEqual(q.current?.trackID, 3)
    }

    // MARK: Shuffle

    func testShuffleIsAPermutationWithTheCurrentEntryFirst() {
        var generator: SeededGenerator = SeededGenerator(state: 42)
        var q: PlaybackQueue = queue(1...50, startAt: 9)
        q.setShuffle(true, using: &generator)
        XCTAssertTrue(q.isShuffled)
        XCTAssertEqual(q.current?.trackID, 10)
        XCTAssertEqual(q.currentIndex, 0)
        XCTAssertEqual(Set(trackIDs(q)), Set(1...50), "every entry exactly once")
        XCTAssertEqual(q.count, 50)
        XCTAssertNotEqual(trackIDs(q), Array(1...50).map { Int64($0) })
    }

    func testShuffleOffReturnsToTheOrderOnTheSameEntry() {
        var generator: SeededGenerator = SeededGenerator(state: 7)
        var q: PlaybackQueue = queue(1...10, startAt: 2)
        q.setShuffle(true, using: &generator)
        q.next()
        q.next()
        let playing: Int64? = q.current?.trackID
        q.setShuffle(false, using: &generator)
        XCTAssertFalse(q.isShuffled)
        XCTAssertEqual(trackIDs(q), Array(1...10).map { Int64($0) })
        XCTAssertEqual(q.current?.trackID, playing)
    }

    func testEntriesAddedWhileShuffledSurviveShuffleOff() {
        var generator: SeededGenerator = SeededGenerator(state: 3)
        var q: PlaybackQueue = queue(1...4, startAt: 1)
        q.setShuffle(true, using: &generator)
        q.playNext(tracks(8...8))
        q.append(tracks(9...9))
        XCTAssertEqual(q.entries[1].trackID, 8, "play next: right after the current entry while shuffled")
        q.remove(entryIDs: [q.entries.first { (e: QueueEntry) -> Bool in e.trackID == 4 }!.entryID])
        q.setShuffle(false, using: &generator)
        XCTAssertEqual(trackIDs(q), [1, 2, 8, 3, 9], "unshuffled order, with the additions in their places")
        XCTAssertEqual(q.current?.trackID, 2)
    }

    func testShuffleKeepsEqualArtistsApartWhenPossible() {
        // 20 tracks by A, 20 by B, 10 by C: a no-clump order exists.
        let artist: (Int64) -> String? = { (id: Int64) -> String? in id <= 20 ? "a" : (id <= 40 ? "b" : "c") }
        for seed: UInt64 in 1...20 {
            var generator: SeededGenerator = SeededGenerator(state: seed)
            var q: PlaybackQueue = PlaybackQueue()
            q.replace(with: tracks(1...50, artist: artist), startAt: 0, shuffle: true, using: &generator)
            XCTAssertEqual(Set(trackIDs(q)).count, 50)
            var clumps: Int = 0
            for i in 1..<q.count where q.entries[i].artistKey == q.entries[i - 1].artistKey {
                clumps += 1
            }
            XCTAssertEqual(clumps, 0, "seed \(seed)")
        }
    }

    func testSpreadForcesTheDominantArtistIntoEveryGap() {
        // After the first entry (b): a a a b c -> the only clump-free order puts an "a" in every other place.
        let keys: [String] = ["b", "a", "a", "b", "c", "a"]
        let list: [QueueEntry] = keys.enumerated().map { (pair: (offset: Int, element: String)) -> QueueEntry in
            QueueEntry(entryID: UInt64(pair.offset + 1), trackID: Int64(pair.offset + 1), artistKey: pair.element)
        }
        let spread: [QueueEntry] = PlaybackQueue.spreadArtists(list)
        XCTAssertEqual(spread.map { (e: QueueEntry) -> String? in e.artistKey }, ["b", "a", "b", "a", "c", "a"])
    }

    func testDislikedTracksComeLaterInTheShuffleAndNoneIsLost() {
        let disliked: Set<Int64> = Set((2...11).map { (id: Int) -> Int64 in Int64(id) })
        var dislikedSum: Int = 0
        var otherSum: Int = 0
        for seed: UInt64 in 1...200 {
            var generator: SeededGenerator = SeededGenerator(state: seed)
            var q: PlaybackQueue = queue(1...41)
            q.setShuffle(true, disliked: disliked, using: &generator)
            let ids: [Int64] = trackIDs(q)
            XCTAssertEqual(ids.first, 1)
            XCTAssertEqual(ids.sorted(), Array(1...41))
            for (place, id) in ids.enumerated().dropFirst() {
                if disliked.contains(id) { dislikedSum += place } else { otherSum += place }
            }
        }
        // 10 disliked and 30 other tracks share the places 1...40 (mean 20.5 without weights).
        let dislikedMean: Double = Double(dislikedSum) / Double(200 * 10)
        let otherMean: Double = Double(otherSum) / Double(200 * 30)
        XCTAssertGreaterThan(dislikedMean, 28)
        XCTAssertLessThan(otherMean, 19)
    }

    func testDislikesOutsideTheQueueDoNotChangeTheShuffle() {
        var first: SeededGenerator = SeededGenerator(state: 5)
        var second: SeededGenerator = SeededGenerator(state: 5)
        var plain: PlaybackQueue = queue(1...30)
        var other: PlaybackQueue = queue(1...30)
        plain.setShuffle(true, using: &first)
        other.setShuffle(true, disliked: [900, 901], using: &second)
        XCTAssertEqual(trackIDs(plain), trackIDs(other))
    }

    func testShuffleOfASingleArtistDoesNotLoop() {
        var generator: SeededGenerator = SeededGenerator(state: 1)
        var q: PlaybackQueue = PlaybackQueue()
        q.replace(with: tracks(1...2_000) { _ in "solo" }, startAt: 0, shuffle: true, using: &generator)
        XCTAssertEqual(Set(trackIDs(q)).count, 2_000)
    }

    func testTracksWithoutArtistNeverClash() {
        let list: [QueueEntry] = (1...4).map { (i: Int) -> QueueEntry in
            QueueEntry(entryID: UInt64(i), trackID: Int64(i), artistKey: i == 4 ? "" : nil)
        }
        let spread: [QueueEntry] = PlaybackQueue.spreadArtists(list)
        XCTAssertEqual(spread.map { (e: QueueEntry) -> Int64 in e.trackID }, [1, 2, 3, 4])
    }

    // MARK: Snapshot

    func testSnapshotRoundTripThroughJSON() throws {
        var generator: SeededGenerator = SeededGenerator(state: 11)
        var q: PlaybackQueue = queue(1...6, startAt: 3)
        q.repeatMode = .all
        q.setShuffle(true, using: &generator)
        q.next()
        let snapshot: QueueSnapshot = q.snapshot(position: 42.5)
        let data: Data = try JSONEncoder().encode(snapshot)
        let decoded: QueueSnapshot = try JSONDecoder().decode(QueueSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.position, 42.5)
        var restored: PlaybackQueue = try XCTUnwrap(PlaybackQueue(snapshot: decoded))
        XCTAssertEqual(restored, q)
        // New entries never reuse an ID.
        restored.append(tracks(9...9))
        XCTAssertEqual(Set(restored.entries.map { (e: QueueEntry) -> UInt64 in e.entryID }).count, 7)
    }

    func testSnapshotRepairsAndRefuses() {
        let entries: [QueueEntry] = [
            QueueEntry(entryID: 5, trackID: 1, artistKey: nil),
            QueueEntry(entryID: 5, trackID: 2, artistKey: nil),
            QueueEntry(entryID: 6, trackID: 3, artistKey: nil),
        ]
        let broken: QueueSnapshot = QueueSnapshot(
            entries: entries, unshuffledOrder: [6], currentIndex: 7, position: 0, repeatMode: .one, nextEntryID: 1)
        let q: PlaybackQueue? = PlaybackQueue(snapshot: broken)
        XCTAssertEqual(q?.entries.map { (e: QueueEntry) -> Int64 in e.trackID }, [1, 3], "duplicate entry ID dropped")
        XCTAssertEqual(q?.currentIndex, 0)
        XCTAssertEqual(q?.isShuffled, false, "an order that does not match the entries is dropped")
        XCTAssertEqual(q?.repeatMode, .one)
        var newer: QueueSnapshot = broken
        newer.version = QueueSnapshot.currentVersion + 1
        XCTAssertNil(PlaybackQueue(snapshot: newer))
    }
}

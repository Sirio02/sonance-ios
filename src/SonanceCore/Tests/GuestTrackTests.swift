import XCTest
@testable import SonanceCore

final class GuestTrackTests: XCTestCase {
    private func key(_ file: String, record: String = "porto") -> GuestKey {
        return GuestKey(recordID: record, fileName: file)
    }

    func testOnlyNegativeIDsAreGuests() {
        XCTAssertTrue(GuestTrack.isGuest(-1))
        XCTAssertFalse(GuestTrack.isGuest(0))
        XCTAssertFalse(GuestTrack.isGuest(1))
    }

    func testTheSameTrackKeepsItsID() {
        var ids: GuestIDs = GuestIDs()
        let first: Int64 = ids.id(for: key("1.mp3"))
        let second: Int64 = ids.id(for: key("2.mp3"))
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(first, ids.id(for: key("1.mp3", record: "faro")), "the same name on another record")
        XCTAssertEqual(ids.id(for: key("1.mp3")), first)
        XCTAssertEqual(ids.key(of: second), key("2.mp3"))
        XCTAssertNil(ids.key(of: 7))
        XCTAssertTrue(GuestTrack.isGuest(first) && GuestTrack.isGuest(second))
    }

    func testAQueueWithAGuestSaysSo() {
        var queue: PlaybackQueue = PlaybackQueue()
        XCTAssertFalse(queue.hasGuests)
        queue.replace(with: [QueueTrack(trackID: 4, artistKey: nil)], startAt: 0)
        XCTAssertFalse(queue.hasGuests)
        queue.append([QueueTrack(trackID: -1, artistKey: nil)])
        XCTAssertTrue(queue.hasGuests)
    }

    // MARK: What is downloaded now

    private func next(_ demand: GuestDemand, running: Int64? = nil, closed: Set<Int64> = []) -> Int64? {
        return demand.next(running: running) { (id: Int64) -> Bool in !closed.contains(id) }
    }

    func testTheTrackTheUserWaitsForComesFirst() {
        let demand: GuestDemand = GuestDemand(wanted: -3, upcoming: -4, preload: -9)
        XCTAssertEqual(next(demand), -3)
        XCTAssertEqual(next(demand, running: -9), -3, "it takes the place of another download")
        XCTAssertEqual(next(demand, running: -3), -3)
    }

    func testNothingElseIsAskedWhileTheWantedOneIsRefused() {
        XCTAssertNil(next(GuestDemand(wanted: -3, upcoming: -4, preload: -9), closed: [-3]))
    }

    func testTheOthersDoNotInterruptEachOther() {
        let demand: GuestDemand = GuestDemand(upcoming: -4, preload: -9)
        XCTAssertEqual(next(demand), -4)
        XCTAssertEqual(next(demand, running: -9), -9)
        XCTAssertEqual(next(demand, closed: [-4]), -9)
        XCTAssertNil(next(demand, closed: [-4, -9]))
    }

    func testADownloadNobodyAsksForStops() {
        XCTAssertNil(next(GuestDemand(), running: -9))
        XCTAssertEqual(next(GuestDemand(upcoming: -4), running: -9), -4)
        XCTAssertEqual(GuestDemand(wanted: -1, preload: -1).all, [-1])
    }

    func testARecordBeingAddedComesLastAndIsNotCutShort() {
        let demand: GuestDemand = GuestDemand(upcoming: -4, preload: -9, keep: -12)
        XCTAssertEqual(next(demand), -4)
        XCTAssertEqual(next(demand, closed: [-4]), -9)
        XCTAssertEqual(next(demand, closed: [-4, -9]), -12)
        XCTAssertEqual(next(demand, running: -12), -12, "only the track the user waits for takes its place")
        XCTAssertEqual(next(GuestDemand(wanted: -1, keep: -12), running: -12), -1)
        XCTAssertNil(next(GuestDemand(wanted: -1, keep: -12), closed: [-1]))
        XCTAssertEqual(GuestDemand(keep: -12).all, [-12])
    }

    // MARK: The temporary folder

    private func file(_ name: String, _ bytes: Int64, _ usedAt: Double) -> GuestFile {
        return GuestFile(name: name, bytes: bytes, usedAt: usedAt)
    }

    func testTheLeastRecentlyUsedLeaveFirst() {
        let files: [GuestFile] = [file("c", 40, 3), file("a", 40, 1), file("b", 40, 2)]
        XCTAssertEqual(GuestRules.leaving(files, kept: [], limit: 120), [])
        XCTAssertEqual(GuestRules.leaving(files, kept: [], limit: 80), ["a"])
        XCTAssertEqual(GuestRules.leaving(files, kept: [], limit: 50), ["a", "b"])
        XCTAssertEqual(GuestRules.leaving(files, kept: [], limit: 0), ["a", "b", "c"])
    }

    func testAFileInUseStaysWhateverTheLimit() {
        let files: [GuestFile] = [file("a", 40, 1), file("b", 40, 2), file("c", 40, 3)]
        XCTAssertEqual(GuestRules.leaving(files, kept: ["a"], limit: 50), ["b", "c"])
        XCTAssertEqual(GuestRules.leaving(files, kept: ["a", "b", "c"], limit: 0), [])
        XCTAssertEqual(GuestRules.leaving([], kept: [], limit: 0), [])
    }
}

import Foundation
import SonanceCore
import UIKit
import XCTest
@testable import Sonance

/// Slice 5.3a (ADR 0039): ratings kept in memory with their writes, the sleep timer's clock, the lock-screen image.
@MainActor
final class RatingsAndSleepTests: XCTestCase {
    private struct WriteFailure: Error {}

    /// The writes asked for, in order.
    private actor WriteLog {
        private(set) var writes: [String] = []
        func add(_ trackID: Int64, _ value: Int) { writes.append("\(trackID):\(value)") }
    }

    // MARK: Ratings

    func testLikeAndDislikeExcludeEachOtherAndTapAgainClears() async {
        let log: WriteLog = WriteLog()
        let ratings: TrackRatings = TrackRatings(writer: { (id: Int64, value: Int) in await log.add(id, value) })
        ratings.toggleLike(7)
        XCTAssertTrue(ratings.isLiked(7))
        ratings.toggleDislike(7)
        XCTAssertFalse(ratings.isLiked(7))
        XCTAssertTrue(ratings.isDisliked(7))
        ratings.toggleDislike(7)
        XCTAssertFalse(ratings.isDisliked(7))
        await ratings.settle()
        let writes: [String] = await log.writes
        XCTAssertEqual(writes, ["7:1", "7:-1", "7:0"], "written in the order of the taps")
    }

    /// SQLite may give the ID of a deleted track to the next one (ADR 0056).
    func testADeletedTrackLeavesNoRatingToTheNextOneWithItsID() async {
        let log: WriteLog = WriteLog()
        let ratings: TrackRatings = TrackRatings(writer: { (id: Int64, value: Int) in
            await log.add(id, value)
            if value == -1 { throw WriteFailure() }
        })
        ratings.toggleLike(7)
        ratings.toggleLike(8)
        await ratings.settle()
        ratings.forget([7])
        XCTAssertFalse(ratings.isLiked(7))
        XCTAssertTrue(ratings.isLiked(8))
        ratings.toggleDislike(7)
        await ratings.settle()
        XCTAssertFalse(ratings.isLiked(7), "a failed write goes back to nothing, not to the old like")
        XCTAssertFalse(ratings.isDisliked(7))
    }

    func testAFailedWritePutsTheOldRatingBack() async {
        let ratings: TrackRatings = TrackRatings(writer: { (_: Int64, _: Int) in throw WriteFailure() })
        var changes: Int = 0
        ratings.onChange = { (_: Int64) in changes += 1 }
        ratings.toggleLike(3)
        XCTAssertTrue(ratings.isLiked(3), "shown at once")
        await ratings.settle()
        XCTAssertFalse(ratings.isLiked(3))
        XCTAssertEqual(changes, 2)
    }

    func testFailedWritesGoBackToTheStoredRatingNotToAnUnsavedOne() async {
        let failing: TrackRatings = TrackRatings(writer: { (_: Int64, _: Int) in throw WriteFailure() })
        failing.toggleLike(3)
        failing.toggleDislike(3)
        await failing.settle()
        XCTAssertFalse(failing.isLiked(3), "the like was never stored")
        XCTAssertFalse(failing.isDisliked(3))

        // Like (fails), unlike, like again (both stored): the late failure does not undo the last tap.
        let attempts: WriteLog = WriteLog()
        let ratings: TrackRatings = TrackRatings(writer: { (id: Int64, value: Int) in
            await attempts.add(id, value)
            let count: Int = await attempts.writes.count
            if count == 1 { throw WriteFailure() }
        })
        ratings.toggleLike(4)
        ratings.toggleLike(4)
        ratings.toggleLike(4)
        await ratings.settle()
        XCTAssertTrue(ratings.isLiked(4))
    }

    // MARK: Sleep timer

    @MainActor
    private final class TestClock {
        var now: Double = 100
    }

    func testACommandDuringTheFadeSwitchesTheTimerOffAndRestoresTheVolume() {
        let clock: TestClock = TestClock()
        let sleep: SleepTimerModel = SleepTimerModel(clock: { clock.now })
        var gains: [Double] = []
        sleep.onGain = { (gain: Double) in gains.append(gain) }
        sleep.start(minutes: 5)
        XCTAssertEqual(sleep.remaining, 300)
        clock.now = 200
        sleep.userActed()
        XCTAssertTrue(sleep.isActive, "before the fade a command leaves the timer on")
        XCTAssertEqual(gains, [])
        clock.now = 395
        XCTAssertEqual(sleep.gain, 0.25, accuracy: 1e-9)
        sleep.userActed()
        XCTAssertFalse(sleep.isActive)
        XCTAssertEqual(gains, [1])
    }

    func testPastTimeStopsOnceWithTheTimerOff() async throws {
        let clock: TestClock = TestClock()
        let sleep: SleepTimerModel = SleepTimerModel(clock: { clock.now })
        var stops: Int = 0
        sleep.onExpire = { stops += 1 }
        sleep.start(minutes: 5)
        clock.now = 1_000  // over before the waiting task first looks
        let deadline: Date = Date.now.addingTimeInterval(5)
        while stops == 0 && Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(stops, 1)
        XCTAssertFalse(sleep.isActive)
    }

    func testEndOfTrackModeReportsItsSwitches() {
        let sleep: SleepTimerModel = SleepTimerModel()
        var switches: Int = 0
        sleep.onTrackEndModeChange = { switches += 1 }
        sleep.startEndOfTrack()
        XCTAssertTrue(sleep.stopsAtTrackEnd)
        XCTAssertEqual(switches, 1)
        sleep.start(minutes: 10)
        XCTAssertFalse(sleep.stopsAtTrackEnd)
        XCTAssertEqual(switches, 2)
        sleep.startEndOfTrack()
        sleep.trackEnded()
        XCTAssertFalse(sleep.isActive)
        XCTAssertEqual(switches, 3, "the player is stopping by itself: no callback")
    }

    // MARK: Lock-screen image

    private func request(_ title: String) -> NowPlayingArtwork.Request {
        let track: DiscTrack = DiscTrack(
            trackID: 1, albumID: nil, title: title, artist: nil, coverFile: nil, palette: nil)
        return NowPlayingArtwork.Request(
            coverFile: nil, disc: DiscModel.request(mode: .default, track: track, side: "A"))
    }

    func testALateImageOfAnOlderTrackIsDropped() async throws {
        let first: NowPlayingArtwork.Request = request("First")
        let second: NowPlayingArtwork.Request = request("Second")
        let artwork: NowPlayingArtwork = NowPlayingArtwork(renderer: { (wanted) -> UIImage? in
            if wanted == first { try? await Task.sleep(for: .milliseconds(300)) }
            return UIImage()
        })
        var arrivals: Int = 0
        artwork.onReady = { arrivals += 1 }
        XCTAssertNil(artwork.artwork(for: first))
        XCTAssertNil(artwork.artwork(for: second))
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(arrivals, 1)
        XCTAssertNotNil(artwork.artwork(for: second))
    }

    func testATrackWithoutCoverGetsItsDisc() {
        let image: UIImage? = NowPlayingArtwork.image(request("No cover"))
        XCTAssertEqual(image?.size, CGSize(width: NowPlayingArtwork.pixels, height: NowPlayingArtwork.pixels))
    }
}

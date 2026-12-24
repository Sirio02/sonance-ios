import Foundation
import XCTest
@testable import SonanceDiagnostics

final class SelfTestRulesTests: XCTestCase {
    private func verdict(_ id: String, _ measures: SelfTestMeasures) throws -> SelfTestVerdict {
        try XCTUnwrap(SelfTestRules.checks(measures).first { $0.id == id }, "no check \(id)").verdict
    }

    private func scratch(
        samples: Int = 2_000, software: Double = 0.0165, output: Double = 0.0150, guaranteed: Bool = true,
        falsePositives: Int = 0, dropped: Int = 0
    ) -> SelfTestMeasures {
        var measures = SelfTestMeasures()
        measures.fingerScratch = SelfTestMeasures.Scratch(
            samples: samples, softwareP95: software, outputLatency: output, guaranteedRoute: guaranteed,
            falsePositives: falsePositives, frames: SelfTestFrames(expected: 3_600, dropped: dropped, longest: 0.017))
        return measures
    }

    func testNothingMeasuredIsNeverAPass() {
        let checks = SelfTestRules.checks(SelfTestMeasures())
        XCTAssertFalse(checks.isEmpty)
        XCTAssertTrue(checks.allSatisfy { $0.verdict == .notMeasured })
        XCTAssertEqual(Set(checks.map(\.id)).count, checks.count, "duplicate ids")
        XCTAssertEqual(
            SelfTestRules.summary(checks), "superati 0 · non superati 0 · non misurati \(checks.count)")
    }

    func testEveryCheckKeepsItsPlaceWhateverWasMeasured() {
        XCTAssertEqual(
            SelfTestRules.checks(SelfTestMeasures()).map(\.id), SelfTestRules.checks(scratch()).map(\.id))
    }

    func testOneStarvedFrameOrLateCallbackFails() throws {
        var measures = SelfTestMeasures()
        measures.audio = SelfTestMeasures.Audio(
            callbacks: 10_000, starvedFrames: 0, lateCallbacks: 0, maximumCallback: 0.00017, bufferAtMaximum: 0.00252)
        XCTAssertEqual(try verdict("starved", measures), .pass)
        XCTAssertEqual(try verdict("callback", measures), .pass)
        measures.audio?.starvedFrames = 1
        measures.audio?.lateCallbacks = 1
        XCTAssertEqual(try verdict("starved", measures), .fail)
        XCTAssertEqual(try verdict("callback", measures), .fail)
    }

    func testPlayToSoundUsesTheWorstSample() throws {
        var measures = SelfTestMeasures()
        measures.coldPlay = 0.179
        measures.warmPlays = [0.04, 0.1]
        XCTAssertEqual(try verdict("play.cold", measures), .fail)
        measures.coldPlay = 0.150  // ADR 0043: its own limit
        XCTAssertEqual(try verdict("play.cold", measures), .pass)
        measures.coldPlay = 0.151
        XCTAssertEqual(try verdict("play.cold", measures), .fail)
        XCTAssertEqual(try verdict("play.warm", measures), .pass)
        measures.warmPlays.append(0.101)
        XCTAssertEqual(try verdict("play.warm", measures), .fail)
    }

    /// The test's first play is either the launch's first or a new track's: the other one says why it is missing.
    func testAFirstPlayAndANewTrackAreJudgedApart() throws {
        var measures = SelfTestMeasures()
        measures.newTrackPlay = 0.1049
        XCTAssertEqual(try verdict("play.new", measures), .fail)
        XCTAssertEqual(try verdict("play.cold", measures), .notMeasured)
        measures.newTrackPlay = nil
        measures.coldPlay = 0.1049
        XCTAssertEqual(try verdict("play.cold", measures), .pass)
        XCTAssertEqual(try verdict("play.new", measures), .notMeasured)
        let line: String = try XCTUnwrap(SelfTestRules.checks(measures).first { $0.id == "play.new" }).line
        XCTAssertTrue(line.contains("era il primo play"), line)
    }

    func testAPausedRecordMustFollowTheHandAndStayPaused() throws {
        var measures = SelfTestMeasures()
        var scratch = SelfTestMeasures.PausedScratch(
            answered: true, wake: 0.02, moved: 1.70, expected: 1.72, stayedPaused: true)
        measures.pausedScratch = scratch
        XCTAssertEqual(try verdict("scratch.paused", measures), .pass)
        scratch.moved = 1.5
        measures.pausedScratch = scratch
        XCTAssertEqual(try verdict("scratch.paused", measures), .fail, "left behind")
        scratch.moved = 1.72
        scratch.stayedPaused = false
        measures.pausedScratch = scratch
        XCTAssertEqual(try verdict("scratch.paused", measures), .fail, "it started to play")
        measures.pausedScratch = SelfTestMeasures.PausedScratch(
            answered: false, wake: 0, moved: 0, expected: 0, stayedPaused: true)
        XCTAssertEqual(try verdict("scratch.paused", measures), .fail, "no answer")
    }

    func testTheKaraokeIsJudgedOnItsWorstLineAndTap() throws {
        var measures = SelfTestMeasures()
        XCTAssertEqual(try verdict("karaoke.line", measures), .notMeasured)
        measures.karaoke = SelfTestMeasures.Karaoke(lineErrors: [0.01, 0.03, 0.02, 0.01, -0.02], taps: [0.03, 0.02, 0.04])
        XCTAssertEqual(try verdict("karaoke.line", measures), .pass)
        XCTAssertEqual(try verdict("karaoke.tap", measures), .pass)
        measures.karaoke = SelfTestMeasures.Karaoke(lineErrors: [0.01, 0.03, 0.02, 0.01, -0.2], taps: [0.03, 0.02, 0.14])
        XCTAssertEqual(try verdict("karaoke.line", measures), .fail, "too early counts too")
        XCTAssertEqual(try verdict("karaoke.tap", measures), .fail)
        measures.karaoke = SelfTestMeasures.Karaoke(lineErrors: [0.01], taps: [0.03])
        XCTAssertEqual(try verdict("karaoke.line", measures), .notMeasured, "one line proves nothing")
        XCTAssertEqual(try verdict("karaoke.tap", measures), .notMeasured)
    }

    func testFadesMustAllComplete() throws {
        var measures = SelfTestMeasures()
        measures.fades = SelfTestMeasures.Fades(asked: 2, completed: 2, skipped: 0, abandoned: 0)
        XCTAssertEqual(try verdict("fades", measures), .pass)
        measures.fades = SelfTestMeasures.Fades(asked: 2, completed: 1, skipped: 1, abandoned: 0)
        XCTAssertEqual(try verdict("fades", measures), .fail)
    }

    func testTransitionsAreJudgedOnTheP95() throws {
        var measures = SelfTestMeasures()
        measures.opens = Array(repeating: 0.32, count: 19) + [0.43]
        XCTAssertEqual(try verdict("open", measures), .pass)
        measures.opens = Array(repeating: 0.32, count: 9) + [0.43]
        XCTAssertEqual(try verdict("open", measures), .fail)
    }

    func testDroppedFramesMustStayUnderOnePercent() throws {
        var measures = SelfTestMeasures()
        measures.scrollFrames = SelfTestFrames(expected: 1_000, dropped: 9, longest: 0.033)
        XCTAssertEqual(try verdict("scroll", measures), .pass)
        measures.scrollFrames = SelfTestFrames(expected: 1_000, dropped: 10, longest: 0.033)
        XCTAssertEqual(try verdict("scroll", measures), .fail)
        measures.scrollFrames = SelfTestFrames(expected: 99, dropped: 0, longest: 0.017)
        XCTAssertEqual(try verdict("scroll", measures), .notMeasured)
    }

    func testDragsNeedThirtySessionsAndNoDroppedFrame() throws {
        var measures = SelfTestMeasures()
        measures.fingerDrags = 29
        measures.fingerDragFrames = SelfTestFrames(expected: 1_300, dropped: 0, longest: 0.017)
        XCTAssertEqual(try verdict("drag.finger", measures), .notMeasured)
        measures.fingerDrags = 30
        XCTAssertEqual(try verdict("drag.finger", measures), .pass)
        measures.fingerDragFrames = SelfTestFrames(expected: 1_395, dropped: 2, longest: 0.034)
        let check = try XCTUnwrap(SelfTestRules.checks(measures).first { $0.id == "drag.finger" })
        XCTAssertEqual(check.verdict, .fail)
        XCTAssertTrue(check.value.contains("sotto l'1%"), check.value)
    }

    func testLatencyLimitsAreThoseOfTheSixtyHertzDevice() throws {
        // IPA #49: 16.5 + 15.6 = 32.1 ms.
        XCTAssertEqual(try verdict("latency.software", scratch(output: 0.0156)), .pass)
        XCTAssertEqual(try verdict("latency.total", scratch(output: 0.0156)), .fail)
        XCTAssertEqual(try verdict("latency.total", scratch(output: 0.0154)), .pass)
    }

    func testLatencyNeedsSamplesAndAGuaranteedRoute() throws {
        XCTAssertEqual(try verdict("latency.software", scratch(samples: 299)), .notMeasured)
        XCTAssertEqual(try verdict("latency.total", scratch(samples: 299)), .notMeasured)
        XCTAssertEqual(try verdict("latency.total", scratch(output: 0.2, guaranteed: false)), .notMeasured)
        XCTAssertEqual(try verdict("scratch.false", scratch(samples: 10)), .notMeasured)
        XCTAssertEqual(try verdict("scratch.false", scratch(samples: 10, falsePositives: 1)), .fail)
    }

    func testMemoryLimit() throws {
        var measures = SelfTestMeasures()
        measures.peakMemory = 160 * 1_048_576
        XCTAssertEqual(try verdict("memory", measures), .pass)
        measures.peakMemory = 201 * 1_048_576
        XCTAssertEqual(try verdict("memory", measures), .fail)
    }

    func testThePeakSinceTheLaunchCountsOnlyWhenTheTestRaisedIt() {
        var measures = SelfTestMeasures()
        measures.launchPeakAtStart = 190
        measures.noteMemory(now: 140, launchPeak: 190)
        XCTAssertEqual(measures.peakMemory, 140, "an import before the test set that peak")
        measures.noteMemory(now: 150, launchPeak: 195)
        XCTAssertEqual(measures.peakMemory, 195, "between two readings the memory rose to 195")
        measures.noteMemory(now: 120, launchPeak: nil)
        XCTAssertEqual(measures.peakMemory, 195)
    }

    func testWithoutTheStartingPeakOnlyTheReadingsCount() {
        var measures = SelfTestMeasures()
        measures.noteMemory(now: 140, launchPeak: 190)
        XCTAssertEqual(measures.peakMemory, 140)
    }
}

final class BackgroundPlaybackTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testOnlyPlaybackInTheBackgroundCounts() {
        var meter = BackgroundPlayback()
        meter.update(playing: true, inBackground: false, starved: 0, now: start)
        meter.update(playing: true, inBackground: true, starved: 0, now: start.addingTimeInterval(100))
        meter.update(playing: true, inBackground: false, starved: 0, now: start.addingTimeInterval(400))
        XCTAssertEqual(meter.longest, 300)
        // In the foreground nothing more is added.
        meter.update(playing: true, inBackground: false, starved: 0, now: start.addingTimeInterval(4_000))
        XCTAssertEqual(meter.longest, 300)
    }

    func testAPauseEndsTheRunAndTheLongestIsKept() {
        var meter = BackgroundPlayback()
        meter.update(playing: true, inBackground: true, starved: 5, now: start)
        meter.update(playing: false, inBackground: true, starved: 5, now: start.addingTimeInterval(3_700))
        meter.update(playing: true, inBackground: true, starved: 5, now: start.addingTimeInterval(3_800))
        XCTAssertFalse(
            meter.update(playing: false, inBackground: true, starved: 5, now: start.addingTimeInterval(3_900)))
        XCTAssertEqual(meter.longest, 3_700)
        XCTAssertEqual(meter.longestStarved, 0)
        XCTAssertTrue(meter.summary.contains("61 min (60 min ok)"), meter.summary)
    }

    func testHeartbeatsKeepTheRecordOfARunThatNeverEnded() throws {
        var meter = BackgroundPlayback()
        meter.update(playing: true, inBackground: true, starved: 0, now: start)
        XCTAssertTrue(meter.update(playing: true, inBackground: true, starved: 7, now: start.addingTimeInterval(60)))
        let restored = try JSONDecoder().decode(BackgroundPlayback.self, from: JSONEncoder().encode(meter))
        XCTAssertEqual(restored.longest, 60)
        XCTAssertEqual(restored.longestStarved, 7)
        // The restored value starts no run by itself.
        var next = restored
        XCTAssertFalse(next.update(playing: false, inBackground: true, starved: 0, now: start.addingTimeInterval(9_000)))
        XCTAssertEqual(next.longest, 60)
    }

    /// A long night with starved frames must not hide the clean hour that comes after the fix.
    func testACleanHourBeatsALongerRunWithStarvedFrames() {
        var meter = BackgroundPlayback()
        meter.update(playing: true, inBackground: true, starved: 0, now: start)
        meter.update(playing: false, inBackground: true, starved: 5, now: start.addingTimeInterval(10_800))
        XCTAssertFalse(meter.meetsTarget)
        let second: Date = start.addingTimeInterval(20_000)
        meter.update(playing: true, inBackground: true, starved: 5, now: second)
        let early: Date = second.addingTimeInterval(3_000)
        XCTAssertFalse(meter.update(playing: true, inBackground: true, starved: 5, now: early))
        let late: Date = second.addingTimeInterval(4_200)
        XCTAssertTrue(meter.update(playing: true, inBackground: true, starved: 5, now: late))
        XCTAssertEqual(meter.longest, 4_200)
        XCTAssertTrue(meter.summary.contains("70 min (60 min ok)"), meter.summary)
        // Frames starved later in the same run do not take the proven hour back.
        let end: Date = second.addingTimeInterval(20_000)
        XCTAssertFalse(meter.update(playing: false, inBackground: true, starved: 9, now: end))
        XCTAssertTrue(meter.meetsTarget)
    }

    func testStarvedFramesSpoilTheTarget() {
        var meter = BackgroundPlayback()
        meter.update(playing: true, inBackground: true, starved: 0, now: start)
        meter.update(playing: true, inBackground: true, starved: 3, now: start.addingTimeInterval(3_600))
        XCTAssertTrue(meter.summary.contains("con frame affamati"), meter.summary)
    }
}

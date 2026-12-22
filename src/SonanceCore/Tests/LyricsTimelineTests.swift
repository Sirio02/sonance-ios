import XCTest
import SonanceCore

/// Active line, fill and seek times of synced lyrics (invented lines).
final class LyricsTimelineTests: XCTestCase {
    private func line(_ startMs: Int, _ text: String = "vela") -> LyricLine {
        return LyricLine(startMs: startMs, text: text)
    }

    private var song: LyricsTimeline {
        return LyricsTimeline(
            lines: [line(1000, "uno"), line(3000, "due"), line(3000, "due bis"), line(8000, "tre")], durationMs: 20_000)
    }

    func testActiveLine() {
        XCTAssertNil(song.activeIndex(atMs: 999, offsetMs: 0))
        XCTAssertEqual(song.activeIndex(atMs: 1000, offsetMs: 0), 0)
        XCTAssertEqual(song.activeIndex(atMs: 2999, offsetMs: 0), 0)
        XCTAssertEqual(song.activeIndex(atMs: 3000, offsetMs: 0), 2, "the last of equal stamps")
        XCTAssertEqual(song.activeIndex(atMs: 999_999, offsetMs: 0), 3)
        XCTAssertNil(LyricsTimeline(lines: []).activeIndex(atMs: 0, offsetMs: 0))
    }

    func testAPositiveOffsetMakesTheTextLater() {
        XCTAssertNil(song.activeIndex(atMs: 1400, offsetMs: 500))
        XCTAssertEqual(song.activeIndex(atMs: 1500, offsetMs: 500), 0)
        XCTAssertEqual(song.activeIndex(atMs: 500, offsetMs: -500), 0)
    }

    func testUnorderedLinesAreSorted() {
        let timeline: LyricsTimeline = LyricsTimeline(lines: [line(5000, "b"), line(1000, "a")])
        XCTAssertEqual(timeline.lines, [line(1000, "a"), line(5000, "b")])
    }

    func testLineEnd() {
        XCTAssertEqual(song.lineEndMs(0), 3000)
        XCTAssertEqual(song.lineEndMs(1), 8000, "an equal stamp is not the end")
        XCTAssertEqual(song.lineEndMs(3), 20_000)
        XCTAssertNil(song.lineEndMs(4))
        XCTAssertNil(song.lineEndMs(-1))
        XCTAssertEqual(LyricsTimeline(lines: [line(1000)]).lineEndMs(0), 6000)
        XCTAssertEqual(LyricsTimeline(lines: [line(9000)], durationMs: 4000).lineEndMs(0), 14_000)
    }

    func testAShortLineDoesNotCrawlThroughALongPause() {
        let timeline: LyricsTimeline = LyricsTimeline(lines: [line(1000, "vela"), line(30_000)])
        XCTAssertEqual(timeline.progress(atMs: 0, offsetMs: 0), 0)
        XCTAssertEqual(timeline.progress(atMs: 1500, offsetMs: 0), 0.5, accuracy: 0.000_001)
        XCTAssertEqual(timeline.progress(atMs: 2000, offsetMs: 0), 1, accuracy: 0.000_001)
        XCTAssertEqual(timeline.progress(atMs: 20_000, offsetMs: 0), 1, accuracy: 0.000_001)
    }

    func testTheFillFollowsTheLengthOfTheWordsAndOfTheLine() {
        let words: String = "abcdefghijklmnopqrst"  // 20 characters: 1.8 s
        let slow: LyricsTimeline = LyricsTimeline(lines: [line(0, words), line(10_000)])
        XCTAssertEqual(slow.progress(atMs: 900, offsetMs: 0), 0.5, accuracy: 0.000_001)
        let quick: LyricsTimeline = LyricsTimeline(lines: [line(0, words), line(1200)])
        XCTAssertEqual(quick.progress(atMs: 600, offsetMs: 0), 0.5, accuracy: 0.000_001)
        XCTAssertEqual(quick.progress(atMs: 1100, offsetMs: 500), 0.5, accuracy: 0.000_001)
    }

    func testSeek() {
        XCTAssertEqual(song.seekMs(forLine: 3, offsetMs: 0), 8000)
        XCTAssertEqual(song.seekMs(forLine: 3, offsetMs: 250), 8250)
        XCTAssertEqual(song.seekMs(forLine: 0, offsetMs: -5000), 0)
        XCTAssertNil(song.seekMs(forLine: 4, offsetMs: 0))
    }

    func testNextChange() {
        XCTAssertEqual(song.nextChangeMs(afterMs: 0, offsetMs: 0), 1000)
        XCTAssertEqual(song.nextChangeMs(afterMs: 1000, offsetMs: 0), 3000)
        XCTAssertEqual(song.nextChangeMs(afterMs: 3000, offsetMs: 0), 8000)
        XCTAssertNil(song.nextChangeMs(afterMs: 8000, offsetMs: 0))
        XCTAssertEqual(song.nextChangeMs(afterMs: 1000, offsetMs: 500), 1500)
        XCTAssertNil(LyricsTimeline(lines: []).nextChangeMs(afterMs: 0, offsetMs: 0))
    }

    func testExtremeValuesNeverTrap() {
        let timeline: LyricsTimeline = LyricsTimeline(lines: [line(Int.min), line(0), line(Int.max)])
        for time: Int in [Int.min, -1, 0, 1, Int.max] {
            for offset: Int in [Int.min, -1, 0, 1, Int.max] {
                _ = timeline.activeIndex(atMs: time, offsetMs: offset)
                _ = timeline.nextChangeMs(afterMs: time, offsetMs: offset)
                let progress: Double = timeline.progress(atMs: time, offsetMs: offset)
                XCTAssertTrue(progress >= 0 && progress <= 1)
                for index: Int in 0..<3 {
                    _ = timeline.lineEndMs(index)
                    _ = timeline.seekMs(forLine: index, offsetMs: offset)
                }
            }
        }
    }
}

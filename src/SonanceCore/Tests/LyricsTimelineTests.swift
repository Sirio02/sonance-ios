import XCTest
import SonanceCore

/// Active line and seek times of synced lyrics (invented lines).
final class LyricsTimelineTests: XCTestCase {
    private func line(_ startMs: Int, _ text: String = "vela") -> LyricLine {
        return LyricLine(startMs: startMs, text: text)
    }

    private var song: LyricsTimeline {
        return LyricsTimeline(
            lines: [line(1000, "uno"), line(3000, "due"), line(3000, "due bis"), line(8000, "tre")])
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
                for index: Int in 0..<3 {
                    _ = timeline.seekMs(forLine: index, offsetMs: offset)
                }
            }
        }
    }
}

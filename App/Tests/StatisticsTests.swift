import SonanceCore
import XCTest
@testable import Sonance

/// Slices 7.3-7.4 (ADR 0049, 0050): the bars of the chart and the words around them. The periods are tested in SonanceCore.
@MainActor
final class StatisticsTests: XCTestCase {
    /// 2026-12-23 12:00 UTC.
    private let now: Int64 = 1_798_027_200_000

    private func bars(
        _ period: ListeningPeriod, firstPlay: Int64? = nil, series: [Int64] = []
    ) -> [StatisticsBar] {
        let calendar: Calendar = Calendar.current
        let range: ListeningRange = ListeningPeriodRules.range(
            period, now: now, firstPlay: firstPlay, calendar: calendar)
        return StatisticsText.bars(range, period: period, series: series, now: now, calendar: calendar)
    }

    private func labelled(_ bars: [StatisticsBar]) -> Int {
        return bars.filter { (bar: StatisticsBar) -> Bool in bar.axis != nil }.count
    }

    func testTheAxisHasRoomForItsTexts() {
        XCTAssertEqual(labelled(bars(.week)), 7)
        XCTAssertEqual(labelled(bars(.month)), 5, "1, 8, 15, 22, 29")
        XCTAssertEqual(labelled(bars(.year)), 12)
        let day: Int64 = 86_400_000
        XCTAssertLessThanOrEqual(labelled(bars(.always, firstPlay: now - 700 * day)), 4)
        XCTAssertLessThanOrEqual(labelled(bars(.always, firstPlay: now - 5_000 * day)), 5)
    }

    /// The chart tells the bars apart by `id`, VoiceOver by name.
    func testEveryBarHasItsOwnName() {
        for period: ListeningPeriod in ListeningPeriod.allCases {
            let all: [StatisticsBar] = bars(period, firstPlay: now - 600 * 86_400_000)
            XCTAssertEqual(Set(all.map { (bar: StatisticsBar) -> String in bar.name }).count, all.count)
            XCTAssertEqual(Set(all.map { (bar: StatisticsBar) -> String in bar.id }).count, all.count)
        }
    }

    func testTheDaysToComeAreMarked() {
        let month: [StatisticsBar] = bars(.month, series: [60_000])
        XCTAssertEqual(month.first?.heardMs, 60_000)
        XCTAssertEqual(month.last?.heardMs, 0, "a value that is missing is no time")
        XCTAssertEqual(month.first?.isFuture, false)
        XCTAssertEqual(month.last?.isFuture, true)
        XCTAssertFalse(bars(.week).contains { (bar: StatisticsBar) -> Bool in bar.isFuture })
    }

    func testTheTimeInWordsFollowsTheOneOnScreen() {
        XCTAssertEqual(StatisticsView.time(ms: 0), "0 min")
        XCTAssertEqual(StatisticsText.spokenTime(ms: 20_000), StatisticsText.spokenTime(ms: 60_000))
        XCTAssertEqual(StatisticsText.spokenTime(ms: 119_000), StatisticsText.spokenTime(ms: 60_000))
        XCTAssertNotEqual(StatisticsText.spokenTime(ms: 120_000), StatisticsText.spokenTime(ms: 60_000))
    }

    func testTheSpeedHasNoUselessZeros() {
        XCTAssertEqual(PlaybackSpeedText.short(1), "1×")
        XCTAssertEqual(PlaybackSpeedText.short(1.25).filter { (c: Character) -> Bool in c.isNumber }, "125")
    }
}

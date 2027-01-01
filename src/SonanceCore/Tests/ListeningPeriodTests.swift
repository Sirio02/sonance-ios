import Foundation
import SonanceCore
import XCTest

/// Bounds and buckets of the statistics' periods (ADR 0049 #2).
final class ListeningPeriodTests: XCTestCase {
    private let hour: Int64 = 3_600_000

    private func calendar(_ zone: String, firstWeekday: Int = 2) throws -> Calendar {
        var calendar: Calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// "2026-03-29T00:00:00+01:00" -> milliseconds: the expected values do not go through the calendar under test.
    private func ms(_ text: String) throws -> Int64 {
        let date: Date = try XCTUnwrap(ISO8601DateFormatter().date(from: text), text)
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private func range(
        _ period: ListeningPeriod, _ now: String, first: String? = nil, zone: String = "Europe/Rome"
    ) throws -> ListeningRange {
        let firstPlay: Int64? = try first.map { (text: String) -> Int64 in try ms(text) }
        return ListeningPeriodRules.range(
            period, now: try ms(now), firstPlay: firstPlay, calendar: try calendar(zone))
    }

    /// What the store asks for: ascending, from the start, all inside the period.
    private func assertSound(_ range: ListeningRange, line: UInt = #line) {
        XCTAssertEqual(range.buckets.first, range.from, line: line)
        XCTAssertLessThan(range.buckets.last ?? Int64.max, range.to, line: line)
        for (a, b) in zip(range.buckets, range.buckets.dropFirst()) { XCTAssertLessThan(a, b, line: line) }
    }

    // MARK: - Seven days

    func testSevenDaysEndWithToday() throws {
        let range: ListeningRange = try range(.week, "2026-12-23T18:30:00+01:00")
        XCTAssertEqual(range.unit, .day)
        XCTAssertEqual(range.buckets.count, 7)
        XCTAssertEqual(range.from, try ms("2026-12-17T00:00:00+01:00"))
        XCTAssertEqual(range.buckets.last, try ms("2026-12-23T00:00:00+01:00"))
        XCTAssertEqual(range.to, try ms("2026-12-24T00:00:00+01:00"))
        assertSound(range)
    }

    func testTheFirstDayOfTheWeekChangesNothing() throws {
        let now: Int64 = try ms("2026-12-23T18:30:00+01:00")
        let ranges: [ListeningRange] = try [1, 2, 7].map { (weekday: Int) -> ListeningRange in
            ListeningPeriodRules.range(
                .week, now: now, firstPlay: nil, calendar: try calendar("Europe/Rome", firstWeekday: weekday))
        }
        XCTAssertEqual(ranges[0], ranges[1])
        XCTAssertEqual(ranges[1], ranges[2])
    }

    func testTheClocksGoBack() throws {
        let range: ListeningRange = try range(.week, "2026-10-28T12:00:00+01:00")
        XCTAssertEqual(range.buckets.count, 7)
        XCTAssertEqual(range.from, try ms("2026-10-22T00:00:00+02:00"))
        XCTAssertEqual(range.buckets[3], try ms("2026-10-25T00:00:00+02:00"))
        XCTAssertEqual(range.buckets[4], try ms("2026-10-26T00:00:00+01:00"))
        XCTAssertEqual(range.buckets[4] - range.buckets[3], 25 * hour)
        XCTAssertEqual(range.to, try ms("2026-10-29T00:00:00+01:00"))
        assertSound(range)
    }

    func testTheClocksGoForward() throws {
        let range: ListeningRange = try range(.month, "2026-03-10T12:00:00+01:00")
        XCTAssertEqual(range.buckets.count, 31)
        XCTAssertEqual(range.from, try ms("2026-03-01T00:00:00+01:00"))
        XCTAssertEqual(range.buckets[29] - range.buckets[28], 23 * hour, "29 March")
        XCTAssertEqual(range.buckets[30], try ms("2026-03-31T00:00:00+02:00"))
        XCTAssertEqual(range.to, try ms("2026-04-01T00:00:00+02:00"))
        assertSound(range)
    }

    /// São Paulo, 4 November 2018: the day began at 01:00.
    func testADayWithoutItsMidnight() throws {
        let range: ListeningRange = try range(.week, "2018-11-06T12:00:00-02:00", zone: "America/Sao_Paulo")
        XCTAssertEqual(range.buckets.count, 7)
        XCTAssertEqual(range.from, try ms("2018-10-31T00:00:00-03:00"))
        XCTAssertEqual(range.to, try ms("2018-11-07T00:00:00-02:00"))
        assertSound(range)
    }

    // MARK: - Month and year

    func testTheFirstMomentOfTheMonth() throws {
        let midnight: ListeningRange = try range(.month, "2026-11-01T00:00:00+01:00")
        XCTAssertEqual(midnight.from, try ms("2026-11-01T00:00:00+01:00"))
        XCTAssertEqual(midnight.buckets.count, 30)
        let before: ListeningRange = try range(.month, "2026-10-31T23:59:59+01:00")
        XCTAssertEqual(before.from, try ms("2026-10-01T00:00:00+02:00"))
        XCTAssertEqual(before.buckets.count, 31)
        XCTAssertEqual(before.to, midnight.from)
    }

    func testTheTwentyNinthOfFebruary() throws {
        let month: ListeningRange = try range(.month, "2028-02-29T12:00:00+01:00")
        XCTAssertEqual(month.buckets.count, 29)
        XCTAssertEqual(month.buckets.last, try ms("2028-02-29T00:00:00+01:00"))
        XCTAssertEqual(month.to, try ms("2028-03-01T00:00:00+01:00"))
        let year: ListeningRange = try range(.year, "2028-02-29T12:00:00+01:00")
        XCTAssertEqual(year.unit, .month)
        XCTAssertEqual(year.buckets.count, 12)
        XCTAssertEqual(year.buckets[2], try ms("2028-03-01T00:00:00+01:00"))
        XCTAssertEqual(year.to, try ms("2029-01-01T00:00:00+01:00"))
        XCTAssertEqual(try range(.month, "2027-02-10T12:00:00+01:00").buckets.count, 28)
    }

    /// The same moment is still 2026 in London and already 2027 in Rome.
    func testTheYearFollowsTheTimeZone() throws {
        let now: String = "2026-12-31T23:30:00Z"
        XCTAssertEqual(try range(.year, now).from, try ms("2027-01-01T00:00:00+01:00"))
        let london: ListeningRange = try range(.year, now, zone: "Europe/London")
        XCTAssertEqual(london.from, try ms("2026-01-01T00:00:00Z"))
        XCTAssertEqual(london.to, try ms("2027-01-01T00:00:00Z"))
    }

    // MARK: - Always

    func testAlwaysStartsWithTheFirstListen() throws {
        let range: ListeningRange = try range(
            .always, "2026-12-23T12:00:00+01:00", first: "2026-10-15T08:00:00+02:00")
        XCTAssertEqual(range.unit, .month)
        XCTAssertEqual(range.buckets, [
            try ms("2026-10-01T00:00:00+02:00"), try ms("2026-11-01T00:00:00+01:00"),
            try ms("2026-12-01T00:00:00+01:00"),
        ])
        XCTAssertEqual(range.to, try ms("2027-01-01T00:00:00+01:00"))
    }

    func testAlwaysTurnsToYearsAfterTwoYears() throws {
        let now: String = "2028-12-23T12:00:00+01:00"
        let months: ListeningRange = try range(.always, now, first: "2027-01-01T00:00:00+01:00")
        XCTAssertEqual(months.unit, .month)
        XCTAssertEqual(months.buckets.count, 24)
        let years: ListeningRange = try range(.always, now, first: "2026-12-31T23:59:59+01:00")
        XCTAssertEqual(years.unit, .year)
        XCTAssertEqual(years.buckets.count, 3)
        XCTAssertEqual(years.from, try ms("2026-01-01T00:00:00+01:00"))
        XCTAssertEqual(years.to, try ms("2029-01-01T00:00:00+01:00"))
        assertSound(years)
    }

    func testAlwaysWithoutAListenOrWithOneInTheFutureIsThisMonth() throws {
        let now: String = "2026-12-23T12:00:00+01:00"
        let none: ListeningRange = try range(.always, now)
        XCTAssertEqual(none.buckets, [try ms("2026-12-01T00:00:00+01:00")])
        XCTAssertEqual(try range(.always, now, first: "2031-05-01T00:00:00+02:00"), none)
    }

    func testAFirstListenFromAWrongClockStaysReadable() throws {
        let range: ListeningRange = try range(.always, "2026-12-23T12:00:00+01:00", first: "1970-01-02T00:00:00Z")
        XCTAssertEqual(range.unit, .year)
        XCTAssertEqual(range.buckets.count, 57)
        assertSound(range)
    }
}

import Foundation

// The periods of the statistics (ADR 0049 #2): bounds and chart buckets in the user's calendar. The store only gets
// milliseconds since 1970.

public enum ListeningPeriod: String, CaseIterable, Sendable {
    /// Today and the six days before it.
    case week
    case month
    case year
    case always
}

/// A period as the store wants it: `from` <= time < `to`, cut at the ascending starts in `buckets` (the first is `from`).
public struct ListeningRange: Sendable, Equatable {
    /// How long a bucket is.
    public enum Unit: Sendable, Equatable {
        case day
        case month
        case year
    }

    public let from: Int64
    public let to: Int64
    public let buckets: [Int64]
    public let unit: Unit

    public init(from: Int64, to: Int64, buckets: [Int64], unit: Unit) {
        self.from = from
        self.to = to
        self.buckets = buckets
        self.unit = unit
    }
}

public enum ListeningPeriodRules {
    /// "Always" is drawn by month up to here, then by year.
    static let maximumMonths: Int = 24
    /// A phone whose clock was once wrong must not ask for thousands of bars.
    static let maximumYears: Int = 200

    /// The month and the year run to their end, so the chart keeps its shape while they fill up. `firstPlay` is the oldest
    /// event: "always" starts with its month (or year); without one, or with one in the future, with the current month.
    public static func range(
        _ period: ListeningPeriod, now: Int64, firstPlay: Int64?, calendar: Calendar
    ) -> ListeningRange {
        let today: Date = date(now)
        switch period {
        case .week:
            let start: Date = begin(.day, adding: -6, to: begin(.day, of: today, calendar), calendar)
            return range(from: start, through: today, unit: .day, end: .day, calendar: calendar)
        case .month:
            return range(
                from: begin(.month, of: today, calendar), through: today, unit: .day, end: .month, calendar: calendar)
        case .year:
            return range(
                from: begin(.year, of: today, calendar), through: today, unit: .month, end: .year, calendar: calendar)
        case .always:
            let first: Date = date(min(max(firstPlay ?? now, 0), now))
            let months: ListeningRange = range(
                from: begin(.month, of: first, calendar), through: today, unit: .month, end: .month, calendar: calendar,
                limit: maximumMonths + 1)
            if months.buckets.count <= maximumMonths { return months }
            return range(
                from: begin(.year, of: first, calendar), through: today, unit: .year, end: .year, calendar: calendar,
                limit: maximumYears)
        }
    }

    // MARK: - Steps

    /// From `start` to the end of the `end` component that holds `last`, cut in `unit`s.
    private static func range(
        from start: Date, through last: Date, unit: ListeningRange.Unit, end: Calendar.Component, calendar: Calendar,
        limit: Int = 366
    ) -> ListeningRange {
        let component: Calendar.Component
        switch unit {
        case .day: component = .day
        case .month: component = .month
        case .year: component = .year
        }
        let to: Int64 = milliseconds(begin(end, adding: 1, to: begin(end, of: last, calendar), calendar))
        var buckets: [Int64] = [milliseconds(start)]
        for step: Int in 1..<max(limit, 2) {
            // Always counted from the start: a day that is an hour shorter or longer moves nothing.
            let next: Int64 = milliseconds(begin(component, adding: step, to: start, calendar))
            if next >= to { break }
            if let previous: Int64 = buckets.last, next > previous { buckets.append(next) }
        }
        return ListeningRange(from: buckets[0], to: to, buckets: buckets, unit: unit)
    }

    /// The first moment of the day, month or year that holds `date`. Not always midnight: some zones skip it when the
    /// clocks go forward.
    private static func begin(_ component: Calendar.Component, of date: Date, _ calendar: Calendar) -> Date {
        if component == .day { return calendar.startOfDay(for: date) }
        return calendar.dateInterval(of: component, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private static func begin(
        _ component: Calendar.Component, adding count: Int, to start: Date, _ calendar: Calendar
    ) -> Date {
        let moved: Date = calendar.date(byAdding: component, value: count, to: start) ?? start
        return begin(component, of: moved, calendar)
    }

    private static func date(_ milliseconds: Int64) -> Date {
        return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

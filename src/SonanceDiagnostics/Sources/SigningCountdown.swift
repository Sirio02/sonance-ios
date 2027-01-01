import Foundation

/// How long the free signature (7 days, ADR 0006) still lasts, for the countdown in Ascolti and the reminder.
/// After expiry iOS refuses to launch the app, so the warning must come before.
public struct SigningCountdown: Equatable, Sendable {
    public enum Level: Equatable, Sendable {
        /// No profile found (e.g. Simulator) or no expiry date in it.
        case unknown
        /// More than `soonThreshold` left.
        case ok
        /// Less than `soonThreshold` left: plan the re-sign.
        case soon
        /// Less than `urgentThreshold` left: re-sign today.
        case urgent
        case expired
    }

    public static let soonThreshold: TimeInterval = 72 * 3600
    public static let urgentThreshold: TimeInterval = 24 * 3600
    /// The reminder fires this long before expiry.
    public static let reminderLead: TimeInterval = 24 * 3600

    public let expiration: Date?
    /// Seconds left, never negative; nil when the expiry is unknown.
    public let remaining: TimeInterval?
    public let level: Level

    public init(expiration: Date?, now: Date) {
        self.expiration = expiration
        guard let expiration else {
            remaining = nil
            level = .unknown
            return
        }
        let left = expiration.timeIntervalSince(now)
        remaining = max(0, left)
        if left <= 0 {
            level = .expired
        } else if left < Self.urgentThreshold {
            level = .urgent
        } else if left < Self.soonThreshold {
            level = .soon
        } else {
            level = .ok
        }
    }

    /// Home warns in the last `urgentThreshold` (slice 9.3). Never when the expiry is unknown.
    public var needsNotice: Bool {
        level == .urgent || level == .expired
    }

    /// Whole days and the remaining whole hours (e.g. 2 d 5 h), nil when unknown.
    public var daysAndHours: (days: Int, hours: Int)? {
        guard let remaining else { return nil }
        let hours = Int(remaining / 3600)
        return (hours / 24, hours % 24)
    }

    /// The time left in one unit, for a line with room for few words.
    public enum Short: Equatable, Sendable {
        case unknown
        /// Whole days, at least 1.
        case days(Int)
        /// Whole hours of the last day; 0 = less than one.
        case hours(Int)
        case expired
    }

    public var short: Short {
        guard level != .expired else { return .expired }
        guard let parts = daysAndHours else { return .unknown }
        return parts.days > 0 ? .days(parts.days) : .hours(parts.hours)
    }

    /// When the reminder should fire: `reminderLead` before expiry, or nil if that moment is already past
    /// (or the expiry is unknown).
    public func reminderDate(now: Date) -> Date? {
        guard let expiration else { return nil }
        let date = expiration.addingTimeInterval(-Self.reminderLead)
        return date > now ? date : nil
    }
}

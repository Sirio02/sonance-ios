import Foundation

// Search on YouTube (slice 10.6c, ADR 0065): the pure part. The app finds a video, opens it in YouTube or copies its
// address. Nothing here plays or fetches a video.

/// The user's own key of the YouTube Data API, typed by the user and kept in the Keychain only. Whatever prints it, a log
/// or a crash, shows nothing of it.
public struct VideoSearchKey: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let value: String

    /// nil when the text cannot be a key: only its characters are checked, the server says the rest.
    public init?(_ typed: String) {
        let text: String = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlain: Bool = text.utf8.allSatisfy { (byte: UInt8) -> Bool in
            let isDigit: Bool = byte >= 0x30 && byte <= 0x39
            let isLetter: Bool = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
            return isDigit || isLetter || byte == 0x2D || byte == 0x5F || byte == 0x2E
        }
        guard isPlain, (20...200).contains(text.utf8.count) else { return nil }
        value = text
    }

    public var description: String { return "VideoSearchKey(hidden)" }
    public var debugDescription: String { return description }
    public var customMirror: Mirror {
        let nothing: [Mirror.Child] = []
        return Mirror(self, children: nothing)
    }
}

/// One video found.
public struct VideoHit: Sendable, Equatable, Codable, Identifiable {
    public enum Length: Sendable, Equatable, Codable {
        case seconds(Int)
        case live
    }

    public let id: String
    public let title: String
    public let channel: String
    public let thumbnail: URL?
    /// nil: not known.
    public var length: Length?

    /// nil when `id` is not one of a video: it becomes part of an address.
    public init?(id: String, title: String, channel: String, thumbnail: URL?, length: Length? = nil) {
        let isPlain: Bool = id.utf8.allSatisfy { (byte: UInt8) -> Bool in
            let isDigit: Bool = byte >= 0x30 && byte <= 0x39
            let isLetter: Bool = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
            return isDigit || isLetter || byte == 0x2D || byte == 0x5F
        }
        guard isPlain, (6...20).contains(id.utf8.count) else { return nil }
        self.id = id
        self.title = title
        self.channel = channel
        self.thumbnail = thumbnail
        self.length = length
    }

    /// The ordinary address of the video: what is opened and what is copied.
    public var address: String { return "https://www.youtube.com/watch?v=\(id)" }
}

/// The day of the search service: it begins at midnight on the Pacific coast, 9:00 in Italy for most of the year.
public enum VideoSearchDay {
    private static var calendar: Calendar {
        var calendar: Calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? TimeZone(secondsFromGMT: -8 * 3_600) ?? .current
        return calendar
    }

    /// "2026-12-31".
    public static func name(of date: Date) -> String {
        let parts: DateComponents = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// When the next one begins.
    public static func end(of date: Date) -> Date {
        let start: Date = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(86_400)
    }
}

/// The searches of the day and the last things searched: what the app keeps between launches.
public struct VideoSearchLedger: Sendable, Equatable, Codable {
    /// Google's default allowance for searches, apart from every other call (read on 2026-12-31).
    public static let dailyLimit: Int = 100
    public static let recentLimit: Int = 5

    public struct Recent: Sendable, Equatable, Codable {
        public let words: String
        /// The day of `hits`.
        public let day: String
        public var hits: [VideoHit]
    }

    private var day: String = ""
    private var used: Int = 0
    public private(set) var recents: [Recent] = []

    public init() {}

    public func left(at date: Date) -> Int {
        guard day == VideoSearchDay.name(of: date) else { return Self.dailyLimit }
        return max(Self.dailyLimit - used, 0)
    }

    /// Before the request leaves, so that a search never goes uncounted.
    public mutating func spend(at date: Date) {
        let today: String = VideoSearchDay.name(of: date)
        if day != today {
            day = today
            used = 0
        }
        used = min(used + 1, Self.dailyLimit)
    }

    /// The request never left the phone.
    public mutating func giveBack(at date: Date) {
        if day == VideoSearchDay.name(of: date) { used = max(used - 1, 0) }
    }

    /// The server says the day is over, whatever was counted here (the key is used elsewhere too).
    /// A refusal about a day that is already over says nothing of the new one.
    public mutating func exhaust(at date: Date) {
        let refused: String = VideoSearchDay.name(of: date)
        guard refused >= day else { return }
        day = refused
        used = Self.dailyLimit
    }

    /// What the same words found today.
    public func hits(for words: String, at date: Date) -> [VideoHit]? {
        let today: String = VideoSearchDay.name(of: date)
        let wanted: String = Self.folded(words)
        return recents.first { (recent: Recent) -> Bool in recent.day == today && Self.folded(recent.words) == wanted }?.hits
    }

    /// Newest first, each once.
    public mutating func remember(_ words: String, hits: [VideoHit], at date: Date) {
        let wanted: String = Self.folded(words)
        recents.removeAll { (recent: Recent) -> Bool in Self.folded(recent.words) == wanted }
        recents.insert(Recent(words: words, day: VideoSearchDay.name(of: date), hits: hits), at: 0)
        recents = Array(recents.prefix(Self.recentLimit))
    }

    /// The results of the days before go, the words stay.
    public mutating func forgetOldHits(at date: Date) {
        let today: String = VideoSearchDay.name(of: date)
        for index: Int in recents.indices where recents[index].day != today { recents[index].hits = [] }
    }

    public mutating func forgetRecents() { recents = [] }

    private static func folded(_ words: String) -> String {
        return words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The small readings of the answers.
enum VideoSearchText {
    /// Titles come with the five characters of HTML escaped. One pass, so that "&amp;lt;" becomes "&lt;" and stops there.
    static func plain(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let signs: [(String, String)] = [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")]
        var result: String = ""
        var rest: Substring = text[...]
        while let first: Character = rest.first {
            if first == "&", let sign: (String, String) = signs.first(where: { (sign: (String, String)) -> Bool in
                rest.hasPrefix(sign.0)
            }) {
                result += sign.1
                rest = rest.dropFirst(sign.0.count)
            } else {
                result.append(first)
                rest = rest.dropFirst()
            }
        }
        return result
    }

    /// ISO 8601: "PT3M58S", "PT1H2M3S", "P1DT2H"; "P0D" is a broadcast that is going on. nil for anything else.
    static func length(_ text: String) -> VideoHit.Length? {
        guard text.hasPrefix("P"), text.count > 2 else { return nil }
        var seconds: Int = 0
        var digits: String = ""
        var isTime: Bool = false
        for character: Character in text.dropFirst() {
            if character == "T" {
                guard !isTime, digits.isEmpty else { return nil }
                isTime = true
                continue
            }
            if character.isASCII, character.isNumber {
                digits.append(character)
                continue
            }
            guard digits.count <= 6, let value: Int = Int(digits) else { return nil }
            digits = ""
            switch (character, isTime) {
            case ("W", false): seconds += value * 604_800
            case ("D", false): seconds += value * 86_400
            case ("H", true): seconds += value * 3_600
            case ("M", true): seconds += value * 60
            case ("S", true): seconds += value
            default: return nil
            }
        }
        guard digits.isEmpty else { return nil }
        return seconds == 0 ? .live : .seconds(seconds)
    }
}

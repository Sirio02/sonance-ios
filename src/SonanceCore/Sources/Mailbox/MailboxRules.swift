/// Where a request is, as far as the two boxes tell.
public enum MailboxRequestState: Sendable, Equatable {
    /// Written, not seen by the bot yet.
    case waiting
    /// No result of any kind for `MailboxRules.silenceSeconds`: the home computer seems off. The request stays and is
    /// served later.
    case computerOff
    case queued
    /// 1, 2 or 3.
    case working(step: Int)
    /// The file can be fetched.
    case ready(MailboxFile)
    case failed(MailboxFailure)
}

public enum MailboxRules {
    /// The bot reads its box every 3 seconds when it is on.
    public static let silenceSeconds: Double = 15
    /// Between two readings of the results, with a request open and the app in front.
    public static let pollSeconds: Double = 2
    /// The eighth fits, a ninth does not.
    public static let maximumEntries: Int = 8
    /// A box stays under this many characters, commands and descriptions together, counted as UTF-8 bytes.
    public static let characterLimit: Int = 4_000
    /// What `getFile` gives a bot.
    public static let maximumFileBytes: Int64 = 20_000_000

    /// - Parameter secondsWaited: from the moment the request was added (or found in the box at launch) to the last time
    ///   the results were read; nil when they never were.
    public static func state(answer: MailboxAnswer?, secondsWaited: Double?) -> MailboxRequestState {
        guard let answer: MailboxAnswer = answer else {
            guard let waited: Double = secondsWaited, waited >= silenceSeconds else { return .waiting }
            return .computerOff
        }
        switch answer {
        case .queued: return .queued
        case .working(let step): return .working(step: step)
        case .done(let file): return .ready(file)
        case .failed(let failure): return .failed(failure)
        }
    }

    /// Whether a box can hold these requests.
    public static func fits(_ requests: [MailboxRequest]) -> Bool {
        guard requests.count <= maximumEntries else { return false }
        let characters: Int = requests.reduce(0) { (sum: Int, request: MailboxRequest) -> Int in
            let entry: MailboxEntry = request.entry
            return sum + entry.command.utf8.count + entry.text.utf8.count
        }
        return characters < characterLimit
    }

    /// Seconds before the next try after `failures` failed ones in a row: 2, 4, 8 and so on up to `limit`.
    public static func retryDelay(failures: Int, limit: Double) -> Double {
        var delay: Double = pollSeconds
        var left: Int = min(failures, 12)
        while left > 1 {
            delay *= 2
            left -= 1
        }
        return min(delay, limit)
    }
}

public enum MailboxFileName {
    /// In UTF-8 bytes, extension apart: the file system stops at 255.
    public static let maximumBytes: Int = 180
    /// For a name with nothing left.
    static let fallback: String = "Brano"

    /// A name that can be one file in one folder: no separators, no control characters, no leading dot, bounded; the
    /// extension stays. It is also the text the recognition reads, so nothing else changes.
    public static func safe(_ name: String) -> String {
        var cleaned: String = ""
        for scalar: Unicode.Scalar in name.unicodeScalars.prefix(1_024) {
            let value: UInt32 = scalar.value
            if value == 0x2F || value == 0x5C || value == 0x3A {  // "/", "\", ":"
                cleaned.append("-")
            } else if value < 0x20 || (value >= 0x7F && value < 0xA0) || value == 0x2028 || value == 0x2029 {
                cleaned.append(" ")
            } else {
                cleaned.unicodeScalars.append(scalar)
            }
        }
        var base: String = cleaned
        while let first: Character = base.first, first == "." || first.isWhitespace { base.removeFirst() }
        trimEnd(&base)
        var ending: String = ""
        if let dot: String.Index = base.lastIndex(of: "."), dot != base.startIndex {
            let after: String = String(base[base.index(after: dot)...])
            if isExtension(after) {
                ending = "." + after
                base = String(base[..<dot])
            }
        }
        while base.utf8.count > maximumBytes { base.removeLast() }
        trimEnd(&base)
        return (base.isEmpty ? fallback : base) + ending
    }

    /// The name as a person reads it: without its extension.
    public static func title(_ name: String) -> String {
        guard let dot: String.Index = name.lastIndex(of: "."), dot != name.startIndex,
            isExtension(String(name[name.index(after: dot)...]))
        else { return name }
        return String(name[..<dot])
    }

    /// Whether the import takes a file of this name as music.
    public static func isAudio(_ name: String) -> Bool {
        if case .audio = ImportCandidate.classify(relativePath: name) { return true }
        return false
    }

    private static func trimEnd(_ text: inout String) {
        while let last: Character = text.last, last == "." || last.isWhitespace { text.removeLast() }
    }

    private static func isExtension(_ text: String) -> Bool {
        let bytes: String.UTF8View = text.utf8
        guard !bytes.isEmpty, bytes.count <= 8 else { return false }
        return bytes.allSatisfy { (byte: UInt8) -> Bool in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
        }
    }
}

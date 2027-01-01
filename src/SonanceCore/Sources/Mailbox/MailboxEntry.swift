// The mailbox between the app and the user's personal Telegram bot that delivers audio files (slice 10.6): two lists of
// bot commands, one written by the app (requests), one by the bot (results). Pure text rules, version 1 of the
// contract; everything read here comes from the network and never traps.

/// One line of a box: a bot command and its description.
public struct MailboxEntry: Sendable, Equatable {
    public let command: String
    public let text: String

    public init(command: String, text: String) {
        self.command = command
        self.text = text
    }
}

/// The name of a request: 6-12 characters `0-9a-z`, made by the app and never used twice. Its command is `r` + the ID;
/// the bot ignores any other form.
public enum MailboxID {
    public static let length: Int = 10
    private static let alphabet: [Character] = Array("0123456789abcdefghijklmnopqrstuvwxyz")

    public static func isValid(_ id: String) -> Bool {
        let bytes: String.UTF8View = id.utf8
        guard bytes.count >= 6, bytes.count <= 12 else { return false }
        return bytes.allSatisfy { (byte: UInt8) -> Bool in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x7A)
        }
    }

    public static func command(for id: String) -> String {
        return "r" + id
    }

    /// The ID in a command, nil for any other command.
    public static func read(command: String) -> String? {
        guard command.hasPrefix("r") else { return nil }
        let id: String = String(command.dropFirst())
        return isValid(id) ? id : nil
    }

    public static func make<Generator: RandomNumberGenerator>(using generator: inout Generator) -> String {
        var id: String = ""
        for _ in 0..<length {
            id.append(alphabet[Int.random(in: 0..<alphabet.count, using: &generator)])
        }
        return id
    }

    /// A new ID, never one of `taken`.
    public static func make(avoiding taken: Set<String> = []) -> String {
        var generator: SystemRandomNumberGenerator = SystemRandomNumberGenerator()
        var id: String = make(using: &generator)
        while taken.contains(id) { id = make(using: &generator) }
        return id
    }
}

/// The address of a request.
public enum MailboxAddress {
    /// In UTF-16 units: a description holds 256 characters, two are the version's.
    public static let maximumLength: Int = 250

    /// The address without the spaces around it, with `https://` before it when the user typed no scheme; nil when it is
    /// not an http or https address, is too long or holds a space.
    public static func clean(_ text: String) -> String? {
        let scalars: [Unicode.Scalar] = Array(text.unicodeScalars)
        guard let first: Int = scalars.firstIndex(where: { (scalar: Unicode.Scalar) -> Bool in !isBlank(scalar) }),
            let last: Int = scalars.lastIndex(where: { (scalar: Unicode.Scalar) -> Bool in !isBlank(scalar) })
        else { return nil }
        var address: String = ""
        for scalar: Unicode.Scalar in scalars[first...last] {
            if isBlank(scalar) { return nil }
            address.unicodeScalars.append(scalar)
        }
        guard let start: Int = lengthOfScheme(address) else {
            return hasOtherScheme(address) ? nil : checked("https://" + address, schemeLength: 8)
        }
        return checked(address, schemeLength: start)
    }

    /// How a list shows it: without "https://", which says nothing to a person.
    public static func shown(_ address: String) -> String {
        guard let start: Int = lengthOfScheme(address), address.count > start else { return address }
        return String(address.dropFirst(start))
    }

    private static func checked(_ address: String, schemeLength: Int) -> String? {
        guard address.utf16.count <= maximumLength else { return nil }
        let host: Substring = address.dropFirst(schemeLength).prefix { (character: Character) -> Bool in
            character != "/" && character != "?" && character != "#"
        }
        guard let first: Character = host.first, first.isLetter || first.isNumber, host.contains("."),
            !host.contains("@"), host.last != "."
        else { return nil }
        return address
    }

    private static func lengthOfScheme(_ address: String) -> Int? {
        let start: String = String(address.prefix(8)).lowercased()
        if start.hasPrefix("https://") { return 8 }
        if start.hasPrefix("http://") { return 7 }
        return nil
    }

    /// "name://" before any "/", "?" or "#".
    private static func hasOtherScheme(_ address: String) -> Bool {
        let head: Substring = address.prefix { (character: Character) -> Bool in
            character != "/" && character != "?" && character != "#"
        }
        return head.hasSuffix(":") && address.dropFirst(head.count).hasPrefix("//")
    }

    /// White space and control characters.
    private static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        return scalar.value <= 0x20 || (scalar.value >= 0x7F && scalar.value < 0xA0) || scalar.properties.isWhitespace
    }
}

/// What the app asks: one entry of the requests box.
public struct MailboxRequest: Sendable, Equatable, Identifiable {
    /// Version of the contract, first field of the description.
    public static let version: String = "1"

    public let id: String
    public let address: String

    public init(id: String, address: String) {
        self.id = id
        self.address = address
    }

    /// nil for anything this version of the app did not write.
    public init?(entry: MailboxEntry) {
        guard let id: String = MailboxID.read(command: entry.command) else { return nil }
        let start: String = MailboxRequest.version + " "
        guard entry.text.hasPrefix(start),
            let address: String = MailboxAddress.clean(String(entry.text.dropFirst(start.count)))
        else { return nil }
        self.init(id: id, address: address)
    }

    public var entry: MailboxEntry {
        return MailboxEntry(command: MailboxID.command(for: id), text: MailboxRequest.version + " " + address)
    }
}

/// Why the bot could not deliver. The raw values are the codes of the contract.
public enum MailboxFailure: String, Sendable, Equatable, CaseIterable {
    case unavailable
    case live
    case tooLong = "too_long"
    case unsupported
    /// Over the 20,000,000 bytes the app can fetch. The file is usually in the Telegram chat, not always: never promise it.
    case tooLarge = "too_large"
    /// The address has the form of a list: single tracks only, even when the list holds one.
    case list
    case address
    case version
    case space
    case timeout
    /// Anything else, and every code this version does not know.
    case failed
}

/// A file that waits on Telegram.
public struct MailboxFile: Sendable, Equatable {
    public let bytes: Int64
    public let fileID: String
    /// As the bot wrote it: `MailboxFileName.safe` before it touches the disk.
    public let name: String

    public init(bytes: Int64, fileID: String, name: String) {
        self.bytes = bytes
        self.fileID = fileID
        self.name = name
    }
}

/// What the bot says about a request: the description of an entry of the results box. Any state may come first and any
/// may be skipped: whatever is there, the request was seen.
public enum MailboxAnswer: Sendable, Equatable {
    /// Seen, waiting.
    case queued
    /// 1, 2 or 3.
    case working(step: Int)
    case done(MailboxFile)
    case failed(MailboxFailure)

    /// A state this version does not know, or a file that makes no sense, counts as `failed`.
    public init(text: String) {
        let parts: [Substring] = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        let letter: String = parts.first.map { (part: Substring) -> String in String(part) } ?? ""
        let rest: String = parts.count > 1 ? String(parts[1]) : ""
        switch letter {
        case "q":
            self = .queued
        case "w":
            self = .working(step: min(max(Int(rest) ?? 1, 1), 3))
        case "d":
            let fields: [Substring] = rest.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let bytes: Int64 = Int64(String(fields[0])), bytes > 0, !fields[1].isEmpty,
                !fields[2].isEmpty
            else {
                self = .failed(.failed)
                return
            }
            self = .done(MailboxFile(bytes: bytes, fileID: String(fields[1]), name: String(fields[2])))
        case "e":
            self = .failed(MailboxFailure(rawValue: rest) ?? .failed)
        default:
            self = .failed(.failed)
        }
    }

    /// The description the bot writes (tests and demo: the app never writes a result).
    public var text: String {
        switch self {
        case .queued: return "q"
        case .working(let step): return "w \(step)"
        case .done(let file): return "d \(file.bytes) \(file.fileID) \(file.name)"
        case .failed(let failure): return "e " + failure.rawValue
        }
    }
}

/// One entry of the results box.
public struct MailboxResult: Sendable, Equatable, Identifiable {
    public let id: String
    public let answer: MailboxAnswer

    public init(id: String, answer: MailboxAnswer) {
        self.id = id
        self.answer = answer
    }

    /// nil when the command is not one of a request.
    public init?(entry: MailboxEntry) {
        guard let id: String = MailboxID.read(command: entry.command) else { return nil }
        self.init(id: id, answer: MailboxAnswer(text: entry.text))
    }

    public var entry: MailboxEntry {
        return MailboxEntry(command: MailboxID.command(for: id), text: answer.text)
    }
}

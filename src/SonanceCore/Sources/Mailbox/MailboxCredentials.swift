/// The bot's token and the user's chat ID, typed by the user and kept in the Keychain only. Whatever prints it, a log
/// or a crash, shows nothing of either.
public struct MailboxCredentials: Sendable, Equatable, Codable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    public let token: String
    public let chat: Int64

    /// The two texts as typed; nil when either cannot be right (`cleanToken`, `cleanChat` say which).
    public init?(token typedToken: String, chat typedChat: String) {
        guard let token: String = MailboxCredentials.cleanToken(typedToken),
            let chat: Int64 = MailboxCredentials.cleanChat(typedChat)
        else { return nil }
        self.token = token
        self.chat = chat
    }

    /// Digits, a colon, a secret of letters, digits, "-" and "_": nothing that could change the path of an address.
    public static func cleanToken(_ text: String) -> String? {
        let token: String = trimmed(text)
        let parts: [Substring] = token.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 2, token.utf8.count <= 128, !parts[0].isEmpty, parts[1].utf8.count >= 20 else { return nil }
        let isNumber: Bool = parts[0].utf8.allSatisfy { (byte: UInt8) -> Bool in byte >= 0x30 && byte <= 0x39 }
        let isSecret: Bool = parts[1].utf8.allSatisfy { (byte: UInt8) -> Bool in
            let isDigit: Bool = byte >= 0x30 && byte <= 0x39
            let isLetter: Bool = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
            return isDigit || isLetter || byte == 0x2D || byte == 0x5F
        }
        return isNumber && isSecret ? token : nil
    }

    public static func cleanChat(_ text: String) -> Int64? {
        guard let chat: Int64 = Int64(trimmed(text)), chat != 0 else { return nil }
        return chat
    }

    private static func trimmed(_ text: String) -> String {
        var rest: String = text
        while let first: Character = rest.first, first.isWhitespace { rest.removeFirst() }
        while let last: Character = rest.last, last.isWhitespace { rest.removeLast() }
        return rest
    }

    public var description: String { return "MailboxCredentials(hidden)" }
    public var debugDescription: String { return description }
    public var customMirror: Mirror {
        let nothing: [Mirror.Child] = []
        return Mirror(self, children: nothing)
    }
}

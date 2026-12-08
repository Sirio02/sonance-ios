// Turns what the user types into a safe SQLite FTS5 MATCH expression (ADR 0029 #5). Pure Swift, no Foundation.

/// Builds FTS5 `MATCH` expressions from raw user input.
///
/// Rules:
/// - The input is cut into tokens at every character that is not a letter, a number or a combining mark. That is
///   the same boundary the `unicode61` tokenizer uses, so `Jay-Z` becomes `jay` and `z`, `AC/DC` becomes `ac` and
///   `dc`, and quotes, `*`, `:`, `^`, `-`, `+`, parentheses and emoji can never reach the FTS5 parser as syntax.
/// - Every token is wrapped in double quotes, so `AND`, `OR`, `NOT`, `NEAR` and `column:` are plain words.
///   A quoted token never contains a quote (quotes are separators), so there is nothing to escape.
/// - Tokens are joined with `AND`; the last token also matches as a prefix (`"tok"*`), so results appear while the
///   user is still typing.
/// - Input and result are capped (`maximumTokens`, `maximumTokenLength`) so a pasted wall of text stays cheap.
public enum FTSQuery {
    public static let maximumTokens: Int = 12
    public static let maximumTokenLength: Int = 64

    /// Returns the MATCH expression, or nil when the input holds no token (empty, spaces, only punctuation).
    public static func make(from userInput: String) -> String? {
        let tokens: [String] = Self.tokens(of: userInput)
        if tokens.isEmpty { return nil }
        var parts: [String] = []
        parts.reserveCapacity(tokens.count)
        for (index, token) in tokens.enumerated() {
            let isLast: Bool = index == tokens.count - 1
            parts.append(isLast ? "\"\(token)\"*" : "\"\(token)\"")
        }
        return parts.joined(separator: " AND ")
    }

    /// The word tokens of `text`, in order (at most `maximumTokens`, each at most `maximumTokenLength` scalars).
    static func tokens(of text: String) -> [String] {
        var result: [String] = []
        var current: String.UnicodeScalarView = String.UnicodeScalarView()
        var currentLength: Int = 0
        var hasBase: Bool = false  // a token of combining marks alone would tokenize to nothing: skip it
        func flush() {
            if currentLength > 0 && hasBase {
                result.append(String(current))
            }
            current = String.UnicodeScalarView()
            currentLength = 0
            hasBase = false
        }
        for scalar: Unicode.Scalar in text.unicodeScalars {
            if result.count >= maximumTokens { break }
            if isTokenScalar(scalar) {
                if currentLength < maximumTokenLength {
                    current.append(scalar)
                    currentLength += 1
                    if !isMark(scalar) { hasBase = true }
                }
            } else {
                flush()
            }
        }
        if result.count < maximumTokens { flush() }
        return result
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }

    private static func isTokenScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .decimalNumber, .letterNumber, .otherNumber,
            .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }
}

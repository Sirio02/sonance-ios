import Foundation

/// Query-string helpers shared by the providers.
enum QueryEncoding {
    /// RFC 3986 unreserved characters (the probe's `Uri.EscapeDataString`): everything else is percent-encoded as
    /// UTF-8, so spaces, `+`, `&`, `=`, `:` and non-ASCII letters never break the query string. Built per call: a
    /// stored static `CharacterSet` would need it to be `Sendable` on every Foundation.
    static func component(_ text: String) -> String {
        let unreserved: CharacterSet = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        )
        return text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    /// Lucene query syntax characters (MusicBrainz search). Name tokens are folded letters and digits, so this is a
    /// defensive step: a stray operator can never change the query.
    private static let luceneSpecials: Set<Character> = [
        "+", "-", "&", "|", "!", "(", ")", "{", "}", "[", "]", "^", "\"", "~", "*", "?", ":", "\\", "/",
    ]

    static func luceneEscaped(_ token: String) -> String {
        var escaped: String = ""
        for character in token {
            if luceneSpecials.contains(character) {
                escaped.append("\\")
            }
            escaped.append(character)
        }
        return escaped
    }
}

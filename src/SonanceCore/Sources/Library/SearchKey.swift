// Library search/dedup key (SPEC 9.2: "Unicode NFC, case-fold, accenti, apostrofi tipografici").
// This is the only SonanceCore file that needs Foundation (canonical mapping and folding); both APIs exist in
// swift-corelibs-foundation on Linux and in Apple's Foundation.
import Foundation

/// Builds the normalized key used for `name_key` / `title_key` (dedup and sort) in the library database.
///
/// The key is NOT for display: the display string keeps the user's spelling. Two spellings that differ only in
/// Unicode form, case, accents, typographic quotes/dashes or whitespace share one key.
public enum SearchKey {
    /// Normalizes `text`: NFC, typographic apostrophes/quotes/dashes to ASCII, case and diacritics folded,
    /// whitespace runs collapsed to one space, ends trimmed. Emoji and other symbols are left as they are.
    /// An empty or whitespace-only string gives an empty key.
    public static func make(_ text: String) -> String {
        let composed: String = text.precomposedStringWithCanonicalMapping
        var ascii: String.UnicodeScalarView = String.UnicodeScalarView()
        for scalar: Unicode.Scalar in composed.unicodeScalars {
            if let replacement: Unicode.Scalar = Self.asciiReplacement(for: scalar) {
                ascii.append(replacement)
            } else {
                ascii.append(scalar)
            }
        }
        let folded: String = String(ascii).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        // Fold may leave a decomposed form for some scripts: compose again so equal text gives equal bytes.
        let recomposed: String = folded.precomposedStringWithCanonicalMapping
        return Self.collapseWhitespace(recomposed)
    }

    /// Typographic punctuation mapped to its ASCII twin; nil when the scalar is kept.
    private static func asciiReplacement(for scalar: Unicode.Scalar) -> Unicode.Scalar? {
        switch scalar.value {
        case 0x2018, 0x2019, 0x201A, 0x201B, 0x2032, 0x02BC:  // single quotes, prime, modifier apostrophe
            return "'"
        case 0x201C, 0x201D, 0x201E, 0x201F, 0x2033:  // double quotes, double prime
            return "\""
        case 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x2212:  // hyphens, dashes, minus sign
            return "-"
        case 0x00A0, 0x2007, 0x202F:  // no-break spaces
            return " "
        default:
            return nil
        }
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var result: String = ""
        var pendingSpace: Bool = false
        for character: Character in text {
            if character.isWhitespace {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace {
                    result.append(" ")
                    pendingSpace = false
                }
                result.append(character)
            }
        }
        return result
    }
}

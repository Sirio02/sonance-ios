// Library search/dedup key (SPEC 9.2: "Unicode NFC, case-fold, accenti, apostrofi tipografici").
// This is the only SonanceCore file that needs Foundation (canonical mapping and folding); both APIs exist in
// swift-corelibs-foundation on Linux and in Apple's Foundation.
import Foundation

/// Builds the normalized key used for `name_key` / `title_key` (dedup and sort) in the library database.
///
/// The key is NOT for display: the display string keeps the user's spelling. Two spellings that differ only in
/// Unicode form, case, Latin/Greek accents, typographic quotes/dashes, invisible format characters or whitespace
/// share one key. Accents are folded only on Latin and Greek letters: marks that distinguish letters in other
/// scripts (Japanese dakuten, Cyrillic breve, Devanagari vowel signs, ...) are kept.
public enum SearchKey {
    /// Normalizes `text`: NFC, typographic apostrophes/quotes/dashes to ASCII, zero-width and other format scalars
    /// dropped (a ZWJ between emoji is kept), Latin/Greek diacritics removed, case folded, whitespace runs collapsed
    /// to one space, ends trimmed. Emoji and other symbols are left as they are.
    /// An empty or whitespace-only string gives an empty key.
    public static func make(_ text: String) -> String {
        let composed: String = text.precomposedStringWithCanonicalMapping
        let cleaned: String = Self.dropFormatScalars(Self.mapPunctuation(composed))
        let stripped: String = Self.stripLatinGreekDiacritics(cleaned)
        let folded: String = stripped.folding(options: [.caseInsensitive], locale: nil)
        // Folding may leave a decomposed form for some scripts: compose again so equal text gives equal bytes.
        let recomposed: String = folded.precomposedStringWithCanonicalMapping
        return Self.collapseWhitespace(recomposed)
    }

    private static func mapPunctuation(_ text: String) -> String {
        var ascii: String.UnicodeScalarView = String.UnicodeScalarView()
        for scalar: Unicode.Scalar in text.unicodeScalars {
            if let replacement: Unicode.Scalar = Self.asciiReplacement(for: scalar) {
                ascii.append(replacement)
            } else {
                ascii.append(scalar)
            }
        }
        return String(ascii)
    }

    /// Removes format characters (category Cf: BOM, zero-width space and joiners, word joiner, soft hyphen,
    /// bidi marks). A ZWJ (U+200D) stays only between two emoji, where it builds a sequence.
    private static func dropFormatScalars(_ text: String) -> String {
        let scalars: [Unicode.Scalar] = Array(text.unicodeScalars)
        var kept: String.UnicodeScalarView = String.UnicodeScalarView()
        var previousKept: Unicode.Scalar? = nil
        for (index, scalar) in scalars.enumerated() {
            if scalar.properties.generalCategory == .format {
                var keepJoiner: Bool = false
                if scalar.value == 0x200D, let before: Unicode.Scalar = previousKept, index + 1 < scalars.count {
                    keepJoiner = Self.isEmojiLike(before) && Self.isEmojiLike(scalars[index + 1])
                }
                if !keepJoiner { continue }
            }
            kept.append(scalar)
            previousKept = scalar
        }
        return String(kept)
    }

    /// Emoji and the scalars that ride inside an emoji sequence (variation selector 16, skin tones are emoji).
    /// ASCII digits, `#` and `*` carry the Emoji property but are not emoji here.
    private static func isEmojiLike(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value == 0xFE0F { return true }
        return scalar.value > 0xFF && scalar.properties.isEmoji
    }

    /// Decomposes (NFD), drops combining diacritical marks (U+0300...U+036F) that follow a Latin or Greek letter,
    /// and composes again. Marks after any other base, and all other marks, stay.
    private static func stripLatinGreekDiacritics(_ text: String) -> String {
        var kept: String.UnicodeScalarView = String.UnicodeScalarView()
        var baseIsLatinOrGreek: Bool = false
        for scalar: Unicode.Scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark:
                if baseIsLatinOrGreek && scalar.value >= 0x0300 && scalar.value <= 0x036F { continue }
            default:
                baseIsLatinOrGreek = Self.isLatinOrGreekLetter(scalar)
            }
            kept.append(scalar)
        }
        return String(kept).precomposedStringWithCanonicalMapping
    }

    /// Latin and Greek letter blocks (no script property in the standard library, so explicit ranges).
    private static func isLatinOrGreekLetter(_ scalar: Unicode.Scalar) -> Bool {
        let v: UInt32 = scalar.value
        switch v {
        case 0x41...0x5A, 0x61...0x7A, 0xAA, 0xBA:  // ASCII letters, feminine/masculine ordinals
            return true
        case 0xC0...0x24F:  // Latin-1 Supplement letters, Latin Extended-A/B
            return v != 0xD7 && v != 0xF7
        case 0x250...0x2AF, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return true  // IPA, Latin Extended Additional / C / D, fullwidth Latin
        case 0x370...0x3FF, 0x1F00...0x1FFF:  // Greek and Coptic, Greek Extended
            return true
        default:
            return false
        }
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

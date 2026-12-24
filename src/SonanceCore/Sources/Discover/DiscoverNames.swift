import Foundation

/// Readable names out of the catalogue's titles (slice 8.0). Labels write "[ABC012] Artist - Title" in the title and
/// leave the author empty on one record in eight.
public enum DiscoverNames {
    private static let separators: Set<Character> = ["-", "\u{2013}", "\u{2014}", "_", ":", "|", "~", "/", ".", ","]
    private static let dashes: Set<Character> = ["-", "\u{2013}", "\u{2014}"]
    static let longestCode: Int = 24

    /// Title and artist of a record. The artist is nil when neither the author field nor the title names one.
    public static func record(title: String, creators: [String], id: String) -> (title: String, artist: String?) {
        let known: [String] = creators.map(clean).filter(hasLetterOrDigit)
        let creator: String? = known.isEmpty ? nil : artistName(known.joined(separator: ", "))
        let cleaned: String = withoutCodes(clean(title), creator: creator, id: id)
        guard let (first, rest) = splitAtDash(cleaned), hasLetter(rest) else { return (cleaned, creator) }
        guard let creator: String = creator else { return (rest, artistName(first)) }
        let same: Bool = nameKey(artistName(first)) == nameKey(creator)
        return (same ? rest : cleaned, creator)
    }

    /// A track's title from its file name: "02 - Artist - Some_Song.mp3" is "Some Song". nil when nothing is left that
    /// names it ("03.mp3", "track 3.mp3").
    public static func trackTitle(fileName: String, artist: String) -> String? {
        var text: String = String(fileName.split(separator: "/").last ?? "")
        if let dot: String.Index = text.lastIndex(of: "."), dot > text.startIndex { text = String(text[..<dot]) }
        text = clean(text.replacingOccurrences(of: "_", with: " "))
        let artistKey: String = nameKey(artist)
        // One number only: "03 - 7 Days" is "7 Days".
        var isNumbered: Bool = false
        for _ in 0..<3 {
            let before: String = text
            if !isNumbered {
                text = withoutLeadingNumber(text)
                isNumbered = text != before
            }
            if let (first, rest) = splitAtDash(text), nameKey(first) == artistKey { text = rest }
            if text == before { break }
        }
        guard hasLetter(text) else { return nil }
        let words: [String] = NameFold.tokens(text)
        let generic: Set<String> = ["track", "audiotrack", "traccia", "pista", "untitled", "audio"]
        if let first: String = words.first, words.count <= 2, generic.contains(first),
           words.dropFirst().allSatisfy({ (word: String) -> Bool in Int(word) != nil }) {
            return nil
        }
        return text
    }

    /// Entities decoded, a broken encoding repaired, spaces collapsed.
    public static func clean(_ text: String) -> String {
        // Twice: "&amp;ntilde;" exists too.
        let decoded: String = HTMLEntities.decoded(HTMLEntities.decoded(repaired(text)))
        return decoded.split(whereSeparator: { (character: Character) -> Bool in character.isWhitespace })
            .joined(separator: " ")
    }

    /// UTF-8 read as Latin-1 somewhere on its way ("Ã¼" for "ü"): put back when every byte fits. A real Latin-1 text is
    /// practically never valid UTF-8.
    static func repaired(_ text: String) -> String {
        var bytes: [UInt8] = []
        var hasHighByte: Bool = false
        for scalar: Unicode.Scalar in text.unicodeScalars {
            guard scalar.value <= 0xFF else { return text }
            if scalar.value >= 0x80 { hasHighByte = true }
            bytes.append(UInt8(scalar.value))
        }
        guard hasHighByte, let decoded: String = String(bytes: bytes, encoding: .utf8) else { return text }
        return decoded
    }

    // MARK: - Catalogue codes

    /// Without the label's catalogue numbers: "[ABC012]", "(ABC 012)" in front, "ABC012 - " in front, "(abc012)" at the
    /// end when it is the item's own ID. A bracket without digits is part of the title, like "(Vol. 2)" at the end.
    static func withoutCodes(_ title: String, creator: String?, id: String) -> String {
        let idKey: String = squeezed(id)
        var text: String = title.contains(" ") ? title : clean(title.replacingOccurrences(of: "_", with: " "))
        for _ in 0..<3 {
            let before: String = text
            text = withoutLeadingBracket(text, idKey: idKey)
            text = withoutTrailingBracket(text, idKey: idKey)
            text = withoutLeadingCode(text, creator: creator, idKey: idKey)
            if text == before { break }
        }
        return text
    }

    private static let brackets: [(Character, Character)] = [("[", "]"), ("(", ")"), ("{", "}")]

    private static func withoutLeadingBracket(_ text: String, idKey: String) -> String {
        for (opening, closing): (Character, Character) in brackets where text.first == opening {
            guard let end: String.Index = text.firstIndex(of: closing) else { continue }
            let inner: Substring = text[text.index(after: text.startIndex)..<end]
            let rest: String = trimmed(String(text[text.index(after: end)...]))
            if isCode(inner, idKey: idKey), hasLetterOrDigit(rest) { return rest }
        }
        return text
    }

    private static func withoutTrailingBracket(_ text: String, idKey: String) -> String {
        for (opening, closing): (Character, Character) in brackets where text.last == closing {
            guard let start: String.Index = text.lastIndex(of: opening) else { continue }
            let inner: Substring = text[text.index(after: start)..<text.index(before: text.endIndex)]
            let rest: String = trimmedEnd(String(text[..<start]))
            guard isCode(inner, idKey: idKey), hasLetter(String(inner)), hasLetterOrDigit(rest) else { continue }
            if opening == "[" { return rest }
            let key: String = squeezed(String(inner))
            if !inner.contains(" "), key.count >= 4, idKey.contains(key) { return rest }
        }
        return text
    }

    /// "ABC012" or "abc012" in front. IDs start with the artist's name just as often ("blink182-live"), so a code is all
    /// capitals or has a zero after its letters, is not the artist, and does not take the artist's place.
    private static func withoutLeadingCode(_ text: String, creator: String?, idKey: String) -> String {
        guard let end: String.Index = text.firstIndex(where: { (character: Character) -> Bool in
            character.isWhitespace || character == ":" || character == "-"
        }) else { return text }
        let word: String = String(text[..<end])
        let key: String = squeezed(word)
        let digits: Int = key.filter { (character: Character) -> Bool in character.isNumber }.count
        let rest: String = trimmed(String(text[end...]))
        guard digits >= 2, key.count - digits >= 2, idKey.hasPrefix(key), hasLetterOrDigit(rest) else { return text }
        let isCapital: Bool = !word.contains { (character: Character) -> Bool in character.isLowercase }
        let firstDigit: Character? = key.first { (character: Character) -> Bool in character.isNumber }
        guard isCapital || firstDigit == "0" else { return text }
        if let creator: String = creator {
            return squeezed(creator) == key ? text : rest
        }
        return splitAtDash(rest) == nil ? text : rest
    }

    private static let editionWords: Set<String> = [
        "vol", "volume", "part", "pt", "parte", "remaster", "remastered", "edition", "version", "remix", "mix", "live",
        "disc", "disk", "cd", "bonus", "track", "tracks", "demo", "ep", "lp", "deluxe", "reissue", "side", "chapter", "bpm",
    ]

    /// A bracket with digits that is a catalogue number, not a volume, an edition or a year.
    private static func isCode(_ inner: Substring, idKey: String) -> Bool {
        let text: String = String(inner)
        guard text.count <= longestCode,
              text.contains(where: { (character: Character) -> Bool in character.isNumber }) else { return false }
        if hasLetter(text), idKey.hasPrefix(squeezed(text)) { return true }
        if pieces(text).contains(where: { (piece: String) -> Bool in editionWords.contains(piece) }) { return false }
        return !NameFold.tokens(text).contains { (word: String) -> Bool in
            word.count == 4 && (1900...2100).contains(Int(word) ?? 0)
        }
    }

    // MARK: - Pieces

    /// Cut at the first dash between spaces.
    static func splitAtDash(_ text: String) -> (String, String)? {
        let words: [Substring] = text.split(separator: " ")
        guard let index: Int = words.firstIndex(where: { (word: Substring) -> Bool in
            word.allSatisfy { (character: Character) -> Bool in dashes.contains(character) }
        }) else { return nil }
        let first: String = words[..<index].joined(separator: " ")
        let rest: String = words[(index + 1)...].joined(separator: " ")
        guard hasLetterOrDigit(first), hasLetterOrDigit(rest) else { return nil }
        return (first, rest)
    }

    static func withoutLeadingNumber(_ text: String) -> String {
        let digits: Substring = text.prefix { (character: Character) -> Bool in character.isASCII && character.isNumber }
        guard (1...3).contains(digits.count) else { return text }
        let after: Substring = text.dropFirst(digits.count)
        // "7even" and "4'33" are names; "01 Song", "01. Song", "01-Song" are numbered.
        guard let next: Character = after.first, " .-)_".contains(next) else { return text }
        let rest: String = trimmed(after.first == ")" ? String(after.dropFirst()) : String(after))
        return hasLetter(rest) ? rest : text
    }

    /// "VA", "V/A" and "Various" are one name.
    private static func artistName(_ name: String) -> String {
        let key: String = NameFold.fold(name)
        return ["va", "v a", "various", "various artists", "various artist"].contains(key) ? "Various Artists" : name
    }

    private static func nameKey(_ name: String) -> String {
        let key: String = GuestBracket.matchKey(name)
        return key.hasPrefix("the ") ? String(key.dropFirst(4)) : key
    }

    private static func squeezed(_ text: String) -> String {
        return NameFold.tokens(text).joined()
    }

    private static func trimmed(_ text: String) -> String {
        // The full stop goes only in front ("01. Song"): "Vol." and "S.O.S." keep theirs.
        return String(text.drop { (character: Character) -> Bool in
            character.isWhitespace || separators.contains(character)
        }).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func trimmedEnd(_ text: String) -> String {
        var end: Substring = text[...]
        while let last: Character = end.last, last.isWhitespace || dashes.contains(last) || last == ":" || last == "|" {
            end = end.dropLast()
        }
        return String(end)
    }

    /// The words of a file name or a code: cut at signs, between letters and digits, and at a capital after a small letter
    /// ("AB012_FrontCover" is ab, 012, front, cover). In small letters.
    static func pieces(_ text: String) -> [String] {
        var result: [String] = []
        var current: String = ""
        var previous: Character? = nil
        for character: Character in text {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { result.append(current) }
                current = ""
                previous = nil
                continue
            }
            if let previous: Character = previous,
               previous.isNumber != character.isNumber || (previous.isLowercase && character.isUppercase) {
                result.append(current)
                current = ""
            }
            current += character.lowercased()
            previous = character
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    static func hasLetter(_ text: String) -> Bool {
        return text.contains { (character: Character) -> Bool in character.isLetter }
    }

    static func hasLetterOrDigit(_ text: String) -> Bool {
        return text.contains { (character: Character) -> Bool in character.isLetter || character.isNumber }
    }
}

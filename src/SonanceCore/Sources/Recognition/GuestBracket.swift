import Foundation

/// A catalog title that carries its guests at the end: "Song (feat. A & B)", "Song [ft. A]", "Song (featuring A)".
/// MusicBrainz style puts guests in the artist credit, but many imported releases keep them in the title; applied
/// as is, the guests would be missing from the track's credits and their artist pages (ADR 0034 #8). Pure.
public enum GuestBracket {
    private static let markers: Set<String> = ["feat", "ft", "featuring"]

    /// Whether the words between two names of a catalogue credit (" feat. ", " (ft. ") say that guests follow.
    public static func isMarked(_ joinPhrase: String) -> Bool {
        return NameFold.tokens(joinPhrase).contains { (word: String) -> Bool in markers.contains(word) }
    }

    /// The title without the trailing guest bracket and the bracket's text after the marker (one element, or none
    /// when the bracket names nobody); nil when the title has no such bracket, or nothing would be left of it. The
    /// names are split by `merge`, which knows the credits already given.
    public static func split(_ title: String) -> (title: String, guests: [String])? {
        let trimmed: String = title.trimmingCharacters(in: .whitespaces)
        guard let last: Character = trimmed.last, last == ")" || last == "]" else { return nil }
        let open: Character = last == ")" ? "(" : "["
        guard let start: String.Index = trimmed.lastIndex(of: open) else { return nil }
        let inside: String = String(trimmed[trimmed.index(after: start)..<trimmed.index(before: trimmed.endIndex)])
        let words: [Substring] = inside.split(separator: " ", maxSplits: 1)
        guard let first: Substring = words.first else { return nil }
        let marker: String = String(first).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
        guard markers.contains(marker) else { return nil }
        let head: String = String(trimmed[..<start]).trimmingCharacters(in: .whitespaces)
        if head.isEmpty { return nil }
        let rest: String = words.count > 1 ? String(words[1]).trimmingCharacters(in: .whitespaces) : ""
        return (head, [rest].filter { (text: String) -> Bool in !text.isEmpty })
    }

    /// At most this many guest pieces are read (a real guest list is a handful; this bounds the work).
    public static let maxPieces: Int = 32

    /// `names` followed by the guests of `guestText` (the bracket's text after the marker) not already credited.
    /// The text is cut only at ",", " & " and " and " (never at "e", "x", "with": they live inside Italian and band
    /// names). Consecutive pieces that together match a credited name ("Earth Wind & Fire" for "Earth, Wind &
    /// Fire", "Lumen and the Tide" cut in two) are that artist and add nothing; any other piece is a guest unless it
    /// matches a credited name ("Khal" next to "DJ Khal" is another artist). Names match on their folded words
    /// without "and", so "&" and "and" are the same. Order kept.
    public static func merge(_ names: [String], guestText: String) -> [String] {
        var seen: Set<String> = Set(names.map(matchKey).filter { (key: String) -> Bool in !key.isEmpty })
        // The longest credited name in words: no run of pieces longer than that can match one.
        var longest: Int = seen.map { (key: String) -> Int in key.split(separator: " ").count }.max() ?? 0
        var result: [String] = names
        let parts: [Piece] = Array(pieces(of: guestText).prefix(maxPieces))
        let spans: [String] = parts.map { (piece: Piece) -> String in piece.text }
        let keys: [String] = spans.map(matchKey)
        var index: Int = 0
        while index < spans.count {
            // Longest run from `index` that matches a credited name, built one piece at a time.
            // The run's key joins the pieces' own keys (a guest that is just "AND" keeps its word).
            var credited: Int? = nil
            var joined: String = ""
            var last: Int = index
            while last < spans.count {
                if !keys[last].isEmpty { joined = joined.isEmpty ? keys[last] : joined + " " + keys[last] }
                if joined.split(separator: " ").count > longest { break }
                if !joined.isEmpty && seen.contains(joined) { credited = last }
                last += 1
            }
            // A piece that lost a leading "and" may be a credited "And …" name.
            if credited == nil, let original: String = parts[index].original, seen.contains(matchKey(original)) {
                credited = index
            }
            if let end: Int = credited {
                index = end + 1
                continue
            }
            let key: String = keys[index]
            if !key.isEmpty {
                seen.insert(key)
                longest = max(longest, key.split(separator: " ").count)
                result.append(spans[index])
            }
            index += 1
        }
        return result
    }

    /// Folded words without an "and" between two words (the separator the pieces lose); a first or last "and"
    /// stays ("And One", a band named "AND").
    public static func matchKey(_ name: String) -> String {
        let words: [Substring] = NameFold.fold(name).split(separator: " ")
        var kept: [Substring] = []
        for (index, word) in words.enumerated() {
            if word == "and" && index > 0 && index < words.count - 1 { continue }
            kept.append(word)
        }
        return kept.joined(separator: " ")
    }

    /// One guest piece: its text, and the text it had before a leading "and" was dropped (", and Delta").
    struct Piece: Equatable {
        var text: String
        var original: String?
    }

    /// Cut at ","; inside each part, "&" or "and" between two words (any whitespace) cuts too, and the word right
    /// after a cut is never a cut itself ("Beta & And One"). A part after a comma that starts with "and" or "&" and
    /// has more words is the English list comma (", and Delta"): the word goes, and the first piece keeps the
    /// original text for matching a credited "And …" name. Known limit: an uncredited guest named "And …" listed
    /// after a comma loses its "And".
    static func pieces(of text: String) -> [Piece] {
        var result: [Piece] = []
        for (partIndex, part) in text.split(separator: ",").enumerated() {
            var words: [Substring] = part.split(whereSeparator: { (character: Character) -> Bool in
                character.isWhitespace
            })
            if words.isEmpty { continue }
            var dropped: Substring? = nil
            let head: String = words[0].lowercased()
            if partIndex > 0 && words.count > 1 && (head == "and" || head == "&") {
                dropped = words.removeFirst()
            }
            var current: [Substring] = []
            var firstPiece: Bool = true
            func flush() {
                if current.isEmpty { return }
                let text: String = current.joined(separator: " ")
                var original: String? = nil
                if firstPiece, let word: Substring = dropped { original = String(word) + " " + text }
                result.append(Piece(text: text, original: original))
                firstPiece = false
                current = []
            }
            for (index, word) in words.enumerated() {
                let lower: String = word.lowercased()
                let inner: Bool = index > 0 && index < words.count - 1
                if inner && !current.isEmpty && (lower == "&" || lower == "and") {
                    flush()
                } else {
                    current.append(word)
                }
            }
            flush()
        }
        return result
    }
}

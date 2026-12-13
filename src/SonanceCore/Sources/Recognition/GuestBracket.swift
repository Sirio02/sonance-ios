import Foundation

/// A catalog title that carries its guests at the end: "Song (feat. A & B)", "Song [ft. A]", "Song (featuring A)".
/// MusicBrainz style puts guests in the artist credit, but many imported releases keep them in the title; applied
/// as is, the guests would be missing from the track's credits and their artist pages (ADR 0034 #8). Pure.
public enum GuestBracket {
    private static let markers: Set<String> = ["feat", "ft", "featuring"]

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

    /// `names` followed by the guests of `guestText` (the bracket's text after the marker) not already credited.
    /// The whole text already credited (a name holding "&" or ",", such as a band) adds nothing. Otherwise the text
    /// is split only at ",", " & " and " and " (never at "e", "x", "with": they live inside Italian and band names);
    /// a piece equal to a name already credited is skipped ("Khal" next to "DJ Khal" is another artist). Folded
    /// comparisons, order kept.
    public static func merge(_ names: [String], guestText: String) -> [String] {
        let credited: [String] = names.map { (name: String) -> String in NameFold.fold(name) }
        let whole: String = NameFold.fold(guestText)
        if whole.isEmpty || credited.contains(whole) { return names }
        var result: [String] = names
        var seen: [String] = credited
        // A credited name listed among other guests ("Sun & Rain, Delta") is taken out whole before the split.
        for piece: String in pieces(of: removingCredited(names, from: guestText)) {
            let key: String = NameFold.fold(piece)
            if key.isEmpty { continue }
            if seen.contains(key) { continue }
            seen.append(key)
            result.append(piece)
        }
        return result
    }

    /// `text` with every credited name that stands between separators (or the ends) replaced by a comma.
    /// Case- and diacritic-insensitive; longer names first, so a band is taken out before a member's name.
    static func removingCredited(_ names: [String], from text: String) -> String {
        var result: String = text
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let sorted: [String] = names.map { (name: String) -> String in name.trimmingCharacters(in: .whitespaces) }
            .filter { (name: String) -> Bool in !NameFold.fold(name).isEmpty }  // never a bare "," or "&"
            .sorted { (left: String, right: String) -> Bool in left.count > right.count }
        for name: String in sorted {
            var searchStart: String.Index = result.startIndex
            while let found: Range<String.Index> = result.range(of: name, options: options, range: searchStart..<result.endIndex) {
                let before: String = String(result[..<found.lowerBound]).trimmingCharacters(in: .whitespaces)
                let after: String = String(result[found.upperBound...]).trimmingCharacters(in: .whitespaces)
                if endsAtSeparator(before) && startsAtSeparator(after) {
                    result.replaceSubrange(found, with: ",")
                    searchStart = result.startIndex
                } else {
                    searchStart = found.upperBound
                }
            }
        }
        return result
    }

    private static func endsAtSeparator(_ text: String) -> Bool {
        let lower: String = text.lowercased()
        return lower.isEmpty || lower.hasSuffix(",") || lower.hasSuffix("&") || lower.hasSuffix(" and") || lower == "and"
    }

    private static func startsAtSeparator(_ text: String) -> Bool {
        let lower: String = text.lowercased()
        return lower.isEmpty || lower.hasPrefix(",") || lower.hasPrefix("&") || lower.hasPrefix("and ")
    }

    private static func pieces(of text: String) -> [String] {
        var unified: String = text
        for separator: String in [" & ", " and ", " And ", " AND "] {
            unified = unified.replacingOccurrences(of: separator, with: ",")
        }
        return unified.split(separator: ",").map { (piece: Substring) -> String in
            piece.trimmingCharacters(in: .whitespaces)
        }.filter { (piece: String) -> Bool in !piece.isEmpty }
    }
}

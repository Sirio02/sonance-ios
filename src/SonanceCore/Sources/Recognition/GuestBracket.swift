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
    /// a piece already credited, or part of a credited name, is skipped. Folded comparisons, order kept.
    public static func merge(_ names: [String], guestText: String) -> [String] {
        let credited: [String] = names.map { (name: String) -> String in NameFold.fold(name) }
        let whole: String = NameFold.fold(guestText)
        if whole.isEmpty || credited.contains(whole) { return names }
        var result: [String] = names
        var seen: [String] = credited
        for piece: String in pieces(of: guestText) {
            let key: String = NameFold.fold(piece)
            if key.isEmpty { continue }
            let covered: Bool = seen.contains { (name: String) -> Bool in
                name == key || (" " + name + " ").contains(" " + key + " ")
            }
            if covered { continue }
            seen.append(key)
            result.append(piece)
        }
        return result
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

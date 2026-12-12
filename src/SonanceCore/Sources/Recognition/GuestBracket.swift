import Foundation

/// A catalog title that carries its guests at the end: "Song (feat. A & B)", "Song [ft. A]", "Song (featuring A)".
/// MusicBrainz style puts guests in the artist credit, but many imported releases keep them in the title; applied
/// as is, the guests would be missing from the track's credits and their artist pages (ADR 0034 #8). Pure.
public enum GuestBracket {
    private static let markers: Set<String> = ["feat", "ft", "featuring"]

    /// The title without the trailing guest bracket and the guest names in order; nil when the title has no such
    /// bracket, or nothing would be left of it.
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
        let rest: String = words.count > 1 ? String(words[1]) : ""
        let guests: [String] = NameParser.splitArtists(rest).filter { (name: String) -> Bool in !name.isEmpty }
        return (head, guests)
    }

    /// `names` followed by the `guests` not already among them (folded comparison), in order.
    public static func merge(_ names: [String], guests: [String]) -> [String] {
        var result: [String] = names
        var seen: Set<String> = Set(names.map { (name: String) -> String in NameFold.fold(name) })
        for guest: String in guests {
            let key: String = NameFold.fold(guest)
            if key.isEmpty || seen.contains(key) { continue }
            seen.insert(key)
            result.append(guest)
        }
        return result
    }
}

// Text rules for turning embedded tags into library fields (ADR 0030 #6). Pure, no Foundation. Nothing is
// normalized or case-folded here: `SearchKey` is the store's job.

public enum ImportTagText {
    /// The text without leading and trailing whitespace, newlines and NUL characters; nil when nothing is left.
    public static func clean(_ text: String?) -> String? {
        guard let text: String = text else { return nil }
        let characters: [Character] = Array(text)
        var start: Int = 0
        var end: Int = characters.count
        while start < end && isBlank(characters[start]) { start += 1 }
        while end > start && isBlank(characters[end - 1]) { end -= 1 }
        if start == end { return nil }
        return String(characters[start..<end])
    }

    private static func isBlank(_ character: Character) -> Bool {
        return character.isWhitespace || character.isNewline || character == "\u{0}"
    }

    /// Artist names of a tag value. `TagSet.artist` joins several artists with "; ": each part is cleaned, empty
    /// parts and exact repeats are dropped, the order is kept.
    public static func artistNames(from text: String?) -> [String] {
        guard let text: String = text else { return [] }
        var names: [String] = []
        for part: Substring in text.split(separator: ";", omittingEmptySubsequences: true) {
            guard let name: String = clean(String(part)) else { continue }
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// A file name without its extension, used as the title of a track that has none ("a.b.mp3" gives "a.b").
    public static func baseName(ofFileName fileName: String) -> String {
        guard let dot: String.Index = fileName.lastIndex(of: "."), dot != fileName.startIndex else { return fileName }
        return String(fileName[fileName.startIndex..<dot])
    }
}

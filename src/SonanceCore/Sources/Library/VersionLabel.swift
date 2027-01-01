/// What follows the title on screen, " · Live" (ADR 0066 #6). Pure.
public enum VersionLabel {
    /// `version` without the spaces around it; nil when it is empty, or when the title says it already: all its words, in
    /// their order, inside one bracket ("Song (Zeno Remix)" says "Remix") or as the last words after others ("Song - Live").
    /// A title that begins with "Live" does not say "Live", and a song that is called just "Live" does not either.
    public static func shown(title: String, version: String?) -> String? {
        let label: String = NameText.trim(version ?? "")
        if label.isEmpty { return nil }
        let words: [String] = NameFold.tokens(label)
        if words.isEmpty { return label }
        let titleWords: [String] = NameFold.tokens(title)
        if titleWords.count > words.count && Array(titleWords.suffix(words.count)) == words { return nil }
        for bracket: String in brackets(of: title) where holds(NameFold.tokens(bracket), words) { return nil }
        return label
    }

    /// The text of every closed bracket, up to its first closing one.
    private static func brackets(of title: String) -> [String] {
        var found: [String] = []
        var open: String? = nil
        for character: Character in title {
            switch character {
            case "(", "[":
                open = (open ?? "") + " "
            case ")", "]":
                if let text: String = open { found.append(text) }
                open = nil
            default:
                open?.append(character)
            }
        }
        return found
    }

    /// Whether `words` are all in `text`, in their order; others may stand between them.
    private static func holds(_ text: [String], _ words: [String]) -> Bool {
        var next: Int = 0
        for word: String in text where next < words.count && word == words[next] { next += 1 }
        return next == words.count
    }
}

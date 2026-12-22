// Which song a stored text is of (slice 6.5, ADR 0046): a corrected track must not keep another song's words. Pure.

public enum LyricsSong {
    /// Title proper, what makes it another recording, first artist. Stored (`track_lyrics.song`), compared by `isSame`.
    public static func key(title: String, version: String?, artist: String) -> String {
        let main: String = NameFold.fold(NameFold.mainTitle(title))
        let said: String = title + " " + (version ?? "")
        var kinds: Set<String> = AlbumTracklist.otherRecording(said)
        if NameFold.tokens(said).contains("live") { kinds.insert("live") }
        return [main.isEmpty ? NameFold.fold(title) : main, kinds.sorted().joined(separator: " "), artist]
            .joined(separator: "\n")
    }

    /// True when either is unknown, too: a good text is not lost for a doubt. The artist may be spelled another way.
    public static func isSame(_ first: String?, _ second: String?) -> Bool {
        guard let first: String = first, let second: String = second, first != second else { return true }
        let a: [Substring] = first.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        let b: [Substring] = second.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        guard a.count == 3, b.count == 3, a[0] == b[0], a[1] == b[1] else { return false }
        return a[2] == b[2] || ArtistImageRules.isSpelling(String(a[2]), of: String(b[2]))
    }
}

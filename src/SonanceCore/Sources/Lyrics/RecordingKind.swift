// What makes a title another recording of a song (slice 6.5, ADR 0046): one reading for the search and for the store. Pure.

public enum RecordingKind {
    /// The words of `text`, beyond those of the title proper (`main`), that make it another recording ("Live Forever" is
    /// not live; "Live Forever (Live)" is). "Live" counts here, because the times differ;
    /// "Unplugged" is a concert too.
    public static func kinds(_ text: String, beside main: [String] = []) -> Set<String> {
        var rest: [String] = NameFold.tokens(text)
        for word: String in main {
            if let index: Int = rest.firstIndex(of: word) { rest.remove(at: index) }
        }
        var found: Set<String> = AlbumTracklist.otherRecording(rest.joined(separator: " "))
        let tokens: Set<String> = Set(rest)
        if tokens.contains("live") || tokens.contains("unplugged") || tokens.isSuperset(of: ["dal", "vivo"]) { found.insert("live") }
        return found
    }

    /// The title without the brackets that say a version ("(Live)", "[Orsa remix]", "(Remastered 2011)"); any other one
    /// is part of the title ("(Parte 2)"). The title as it is when nothing else would be left.
    public static func withoutVersions(_ title: String) -> String {
        var kept: String = ""
        var rest: Substring = title[...]
        while let open: String.Index = rest.firstIndex(where: { (c: Character) -> Bool in c == "(" || c == "[" }) {
            guard let close: String.Index = rest[open...].firstIndex(where: { (c: Character) -> Bool in c == ")" || c == "]" })
            else { break }
            let after: String.Index = rest.index(after: close)
            kept += rest[..<open]
            if !saysVersion(String(rest[open..<after])) { kept += rest[open..<after] }
            rest = rest[after...]
        }
        kept += rest
        return NameFold.fold(kept).isEmpty ? title : kept.split(separator: " ").joined(separator: " ")
    }

    private static func saysVersion(_ text: String) -> Bool {
        if !kinds(text).isEmpty { return true }
        return NameFold.tokens(text).contains { (word: String) -> Bool in
            word == "remaster" || word == "remastered" || word == "rimasterizzato"
        }
    }
}

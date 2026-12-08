// File-name parser of the recognition pipeline (ADR 0031 #1, SPEC 9.2). Ports `Get-CleanName`, `Get-NameTokens` and
// `Get-SplitCandidates` of `tools/api-probe/Invoke-RecognitionProbe.ps1` and adds the SPEC 9.2 extras: leading track
// numbers, typographic separators, URLs and bitrate noise. Pure Swift on top of `NameFold`; works on Unicode scalars,
// every index is checked, the input is capped (hostile input never traps).

/// Turns a file name (without extension) into a `ParsedName`.
public struct NameParser: Sendable {
    public let config: RecognitionConfig

    public init(config: RecognitionConfig = RecognitionConfig()) {
        self.config = config
    }

    /// Longest name looked at, in Unicode scalars. Anything beyond is ignored.
    static let maxScalars: Int = 512

    /// Bracket and word noise the probe list lacks (SPEC 9.2: bitrate, formats, download tags).
    private static let extraNoiseTokens: Set<String> = [
        "kbps", "kbit", "kbits", "mp3", "flac", "m4a", "wav", "aac", "explicit", "music", "lossless", "free", "download",
        "www", "com", "net", "org",
    ]

    /// Words that open a featuring bracket (probe: `feat|ft|featuring|con|with`).
    private static let featureWords: Set<String> = ["feat", "ft", "featuring", "con", "with"]

    /// Featuring markers recognized in running text (moved out of a title into the artist).
    private static let titleFeatureWords: Set<String> = ["feat", "ft", "featuring"]

    /// Words that separate artists in `splitArtists`.
    private static let artistSeparatorWords: Set<String> = [
        "feat", "ft", "featuring", "with", "con", "and", "x", "e", "&", ",",
    ]

    /// Top-level domains that make a word a URL ("name.com").
    private static let domainSuffixes: Set<String> = [
        "com", "net", "org", "it", "ru", "info", "biz", "cc", "fm", "tv", "ws", "eu", "de", "fr", "es", "uk", "io", "us",
    ]

    private static let leadingWordPunctuation: Set<Unicode.Scalar> = ["(", "[", "{", "<"]
    private static let trailingWordPunctuation: Set<Unicode.Scalar> = [")", "]", "}", ">", ".", ",", ";", ":", "!"]

    // MARK: Parse

    /// `baseName` is the file name without its extension.
    public func parse(_ baseName: String) -> ParsedName {
        var raw: [Unicode.Scalar] = []
        for scalar: Unicode.Scalar in baseName.unicodeScalars {
            if raw.count >= Self.maxScalars { break }
            raw.append(scalar)
        }
        let cleanedScalars: [Unicode.Scalar] = cleanScalars(raw)
        let cleaned: String = NameText.make(cleanedScalars)

        var tokens: [String] = []
        for token: String in NameFold.tokens(cleaned) where !config.noiseTokens.contains(token) {
            tokens.append(token)
        }
        let isLive: Bool = tokens.contains("live") || tokens.contains("unplugged")
        var versions: [String] = []
        for token: String in tokens where config.versionTokens.contains(token) && !versions.contains(token) {
            versions.append(token)
        }

        let pairs: [NameSplit] = splitPairs(cleaned)
        let provisional: NameSplit
        if let first: NameSplit = pairs.first {
            provisional = first
        } else if cleaned.isEmpty {
            // A name that is only noise: show what the file is called rather than nothing.
            let shown: String = NameText.make(NameText.collapse(raw))
            provisional = NameSplit(artist: "", title: shown)
        } else {
            provisional = NameSplit(artist: "", title: cleaned)
        }
        return ParsedName(
            cleaned: cleaned,
            tokens: tokens,
            isLive: isLive,
            versions: versions,
            splitPairs: pairs,
            provisional: provisional
        )
    }

    // MARK: Artists

    /// Splits an artist string into names at "feat./ft./featuring/with/con/and/x/e/&" (as whole words) and at "," and
    /// ";". A marker that is the first or the last word stays part of the name ("Malcolm X"). The first element is
    /// the primary artist. Names are not folded; an empty or blank input gives an empty list.
    public static func splitArtists(_ text: String) -> [String] {
        var prepared: [Unicode.Scalar] = []
        var count: Int = 0
        for scalar: Unicode.Scalar in text.unicodeScalars {
            if count >= maxScalars { break }
            count += 1
            if scalar.value == 0x2C || scalar.value == 0x3B {
                prepared.append(" ")
                prepared.append(",")
                prepared.append(" ")
            } else {
                prepared.append(scalar)
            }
        }
        let words: [String] = wordsOf(prepared)
        var parts: [[String]] = []
        var current: [String] = []
        for (index, word) in words.enumerated() {
            var marker: String = word.lowercased()
            if marker.count > 1 && marker.hasSuffix(".") { marker.removeLast() }
            let isLast: Bool = index == words.count - 1
            if artistSeparatorWords.contains(marker) && !current.isEmpty && !isLast {
                parts.append(current)
                current = []
            } else if marker == "," {
                // Commas always separate; a lone or doubled comma adds nothing.
                if !current.isEmpty {
                    parts.append(current)
                    current = []
                }
            } else if current.isEmpty && artistSeparatorWords.contains(marker) && index != 0 {
                // A marker right after another marker: skip it.
                continue
            } else {
                current.append(word)
            }
        }
        if !current.isEmpty { parts.append(current) }
        var names: [String] = []
        for part: [String] in parts { names.append(part.joined(separator: " ")) }
        return names
    }

    private static func wordsOf(_ scalars: [Unicode.Scalar]) -> [String] {
        var words: [String] = []
        var current: [Unicode.Scalar] = []
        for scalar: Unicode.Scalar in scalars {
            if NameText.isSpace(scalar) {
                if !current.isEmpty {
                    words.append(NameText.make(current))
                    current = []
                }
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { words.append(NameText.make(current)) }
        return words
    }

    // MARK: Cleaning (probe Get-CleanName + SPEC 9.2 extras)

    private func cleanScalars(_ raw: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var s: [Unicode.Scalar] = normalizeSeparators(raw)
        s = NameText.collapse(s)
        s = stripTrackNumber(s)
        s = stripTrailingCounter(s)
        s = dropNoiseWords(s)
        s = replaceBrackets(s)
        s = dropProducerCredits(s)
        s = NameText.collapse(s)
        s = trimDashes(s)
        return s
    }

    private static func isDash(_ scalar: Unicode.Scalar) -> Bool {
        return (scalar.value >= 0x2010 && scalar.value <= 0x2015) || scalar.value == 0x2212
    }

    private static func isSpaceOrUnderscore(_ scalar: Unicode.Scalar) -> Bool {
        return scalar.value == 0x5F || NameText.isSpace(scalar)
    }

    /// `_` becomes a space; a typographic dash with spaces (or underscores) around it becomes " - ".
    private func normalizeSeparators(_ raw: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(raw.count)
        for index: Int in 0..<raw.count {
            let scalar: Unicode.Scalar = raw[index]
            if scalar.value == 0x5F {
                out.append(" ")
            } else if Self.isDash(scalar) && index > 0 && index + 1 < raw.count
                && Self.isSpaceOrUnderscore(raw[index - 1]) && Self.isSpaceOrUnderscore(raw[index + 1])
            {
                out.append("-")
            } else {
                out.append(scalar)
            }
        }
        return out
    }

    /// Drops a leading track number: 1-3 digits then ". ", ") " or " - " ("01 - ", "01. ", "1) "), or a zero-led
    /// number and a space ("01 "). A bare "12 Title" and four-digit numbers stay (titles and years). Nothing is
    /// dropped when nothing would be left.
    private func stripTrackNumber(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var digits: Int = 0
        while digits < s.count && digits < 4 && NameText.isASCIIDigit(s[digits]) { digits += 1 }
        if digits == 0 || digits > 3 { return s }
        var index: Int = digits
        if index >= s.count { return s }
        let zeroLed: Bool = digits >= 2 && s[0].value == 0x30
        // Optional spaces, then a separator, then at least one space.
        var probe: Int = index
        while probe < s.count && NameText.isSpace(s[probe]) { probe += 1 }
        if probe < s.count && probe + 1 < s.count {
            let sep: Unicode.Scalar = s[probe]
            let isSeparator: Bool = sep.value == 0x2E || sep.value == 0x2D || sep.value == 0x29
            if isSeparator && NameText.isSpace(s[probe + 1]) {
                index = probe + 1
                while index < s.count && NameText.isSpace(s[index]) { index += 1 }
                if index >= s.count { return s }
                return Array(s[index...])
            }
        }
        if zeroLed && NameText.isSpace(s[digits]) {
            index = digits
            while index < s.count && NameText.isSpace(s[index]) { index += 1 }
            if index >= s.count { return s }
            return Array(s[index...])
        }
        return s
    }

    /// Probe: removes a trailing "(n)" duplicate counter (once).
    private func stripTrailingCounter(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var end: Int = s.count
        while end > 0 && NameText.isSpace(s[end - 1]) { end -= 1 }
        if end == 0 || s[end - 1].value != 0x29 { return s }
        var index: Int = end - 2
        var digits: Int = 0
        while index >= 0 && NameText.isASCIIDigit(s[index]) {
            digits += 1
            index -= 1
        }
        if digits == 0 || index < 0 || s[index].value != 0x28 { return s }
        return Array(s[0..<index])
    }

    /// Removes URLs and bare bitrate words ("320kbps"), keeping the brackets around them.
    private func dropNoiseWords(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(s.count)
        var i: Int = 0
        while i < s.count {
            if NameText.isSpace(s[i]) {
                out.append(s[i])
                i += 1
                continue
            }
            var end: Int = i
            while end < s.count && !NameText.isSpace(s[end]) { end += 1 }
            let word: [Unicode.Scalar] = Array(s[i..<end])
            var a: Int = 0
            while a < word.count && Self.leadingWordPunctuation.contains(word[a]) { a += 1 }
            var b: Int = word.count
            while b > a && Self.trailingWordPunctuation.contains(word[b - 1]) { b -= 1 }
            let core: String = NameText.make(Array(word[a..<b]))
            if !core.isEmpty && (Self.isURL(core) || Self.isBitrateWord(core)) {
                out.append(contentsOf: word[0..<a])
                out.append(contentsOf: word[b..<word.count])
            } else {
                out.append(contentsOf: word)
            }
            i = end
        }
        return out
    }

    private static func isURL(_ core: String) -> Bool {
        let lower: String = core.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") { return true }
        var host: String = lower
        if let slash: String.Index = host.firstIndex(of: "/") { host = String(host[host.startIndex..<slash]) }
        var labels: [String] = []
        for piece: Substring in host.split(separator: ".", omittingEmptySubsequences: false) {
            labels.append(String(piece))
        }
        guard labels.count >= 2, let suffix: String = labels.last else { return false }
        for label: String in labels {
            if label.isEmpty { return false }
            for scalar: Unicode.Scalar in label.unicodeScalars {
                let isLower: Bool = scalar.value >= 0x61 && scalar.value <= 0x7A
                if !(isLower || NameText.isASCIIDigit(scalar) || scalar.value == 0x2D) { return false }
            }
        }
        return domainSuffixes.contains(suffix)
    }

    /// 2-4 digits glued to kbps / kbit / kbits ("320kbps"). A bare "kbps" is a noise token inside brackets only, so
    /// that "(320 kbps)" still sees its number.
    private static func isBitrateWord(_ core: String) -> Bool {
        let lower: String = core.lowercased()
        for unit: String in ["kbps", "kbits", "kbit"] where lower.hasSuffix(unit) {
            let digits: String = String(lower.dropLast(unit.count))
            return isDigits(digits) && digits.count >= 2 && digits.count <= 4
        }
        return false
    }

    private static func isDigits(_ text: String) -> Bool {
        if text.isEmpty { return false }
        for scalar: Unicode.Scalar in text.unicodeScalars where !NameText.isASCIIDigit(scalar) { return false }
        return true
    }

    private static func isYear(_ token: String) -> Bool {
        return token.count == 4 && isDigits(token) && (token.hasPrefix("19") || token.hasPrefix("20"))
    }

    /// Probe bracket evaluator: replaces each "(...)" / "[...]" group (first closing bracket of either kind).
    private func replaceBrackets(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(s.count)
        var i: Int = 0
        var noCloserLeft: Bool = false
        while i < s.count {
            let scalar: Unicode.Scalar = s[i]
            if !noCloserLeft && (scalar.value == 0x28 || scalar.value == 0x5B) {
                var j: Int = i + 1
                while j < s.count && s[j].value != 0x29 && s[j].value != 0x5D { j += 1 }
                if j < s.count {
                    out.append(contentsOf: bracketReplacement(Array(s[(i + 1)..<j])))
                    i = j + 1
                    continue
                }
                noCloserLeft = true
            }
            out.append(scalar)
            i += 1
        }
        return out
    }

    private func bracketReplacement(_ inner: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let text: String = NameText.trim(NameText.make(inner))
        let scalars: [Unicode.Scalar] = Array(text.unicodeScalars)
        let end: Int = NameText.wordEnd(scalars, from: 0)
        let lead: String = NameText.make(scalars[0..<end]).lowercased()
        if Self.featureWords.contains(lead) {
            var p: Int = end
            if p < scalars.count && scalars[p].value == 0x2E { p += 1 }
            let rest: String = NameText.trim(NameText.make(scalars[p...]))
            if rest.isEmpty { return [" "] }
            // The marker is kept (normalized) so the artist side can still be split; it is a noise token anyway.
            return Array((" feat. " + rest + " ").unicodeScalars)
        }
        if lead == "prod" { return [" "] }
        if isNoise(NameFold.tokens(text)) { return [" "] }
        return Array((" " + text + " ").unicodeScalars)
    }

    /// True when every token is noise, a year, a bitrate or a format word (an empty list counts: "()", "[...]").
    private func isNoise(_ tokens: [String]) -> Bool {
        var i: Int = 0
        while i < tokens.count {
            let token: String = tokens[i]
            if config.noiseTokens.contains(token) || Self.extraNoiseTokens.contains(token) || Self.isYear(token) {
                i += 1
                continue
            }
            if Self.isBitrateWord(token) {
                i += 1
                continue
            }
            if Self.isDigits(token) && i + 1 < tokens.count && ["kbps", "kbit", "kbits"].contains(tokens[i + 1]) {
                i += 1
                continue
            }
            return false
        }
        return true
    }

    /// Probe: unbracketed producer credit "prod. [by] ..." up to a feat marker, a " - " separator or the end.
    private func dropProducerCredits(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(s.count)
        var i: Int = 0
        while i < s.count {
            if isWord("prod", in: s, at: i) {
                var p: Int = i + 4
                if p < s.count && s[p].value == 0x2E { p += 1 }
                while p < s.count && NameText.isSpace(s[p]) { p += 1 }
                if isWord("by", in: s, at: p) {
                    let byEnd: Int = p + 2
                    if byEnd < s.count && NameText.isSpace(s[byEnd]) {
                        p = byEnd
                        while p < s.count && NameText.isSpace(s[p]) { p += 1 }
                    }
                }
                var q: Int = p
                while q < s.count && !producerCreditEnds(s, at: q) { q += 1 }
                out.append(" ")
                i = q
                continue
            }
            out.append(s[i])
            i += 1
        }
        return out
    }

    /// Case-insensitive whole-word test: the word run at `index` (preceded by a non-word scalar) equals `word`.
    private func isWord(_ word: String, in s: [Unicode.Scalar], at index: Int) -> Bool {
        if index < 0 || index >= s.count { return false }
        if index > 0 && NameText.isWordScalar(s[index - 1]) { return false }
        let end: Int = NameText.wordEnd(s, from: index)
        if end == index { return false }
        return NameText.make(s[index..<end]).lowercased() == word
    }

    /// The lookahead of the probe regex: end of text, or whitespace then a feat marker, or whitespace-dash-whitespace.
    private func producerCreditEnds(_ s: [Unicode.Scalar], at index: Int) -> Bool {
        if index >= s.count { return true }
        if !NameText.isSpace(s[index]) { return false }
        var p: Int = index
        while p < s.count && NameText.isSpace(s[p]) { p += 1 }
        if p >= s.count { return false }
        if s[p].value == 0x2D {
            return p + 1 < s.count && NameText.isSpace(s[p + 1])
        }
        let end: Int = NameText.wordEnd(s, from: p)
        if end == p { return false }
        return Self.titleFeatureWords.contains(NameText.make(s[p..<end]).lowercased())
    }

    /// Removes " - " separators left dangling at either end (after a URL or a producer credit went away).
    private func trimDashes(_ input: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var s: [Unicode.Scalar] = input
        while let first: Unicode.Scalar = s.first, first.value == 0x2D, s.count == 1 || NameText.isSpace(s[1]) {
            s.removeFirst(s.count == 1 ? 1 : 2)
        }
        while let last: Unicode.Scalar = s.last, last.value == 0x2D, s.count == 1 || NameText.isSpace(s[s.count - 2]) {
            s.removeLast(s.count == 1 ? 1 : 2)
        }
        return s
    }

    // MARK: Split candidates (probe Get-SplitCandidates)

    private func splitPairs(_ cleaned: String) -> [NameSplit] {
        let parts: [String] = splitOnSeparator(cleaned)
        var pairs: [NameSplit] = []
        if parts.count >= 2 {
            pairs.append(makePair(artist: parts[0], title: parts[1...].joined(separator: " ")))
        }
        if parts.count >= 3 {
            pairs.append(makePair(artist: parts[1], title: parts[2...].joined(separator: " ")))
        }
        return pairs
    }

    /// Splits the cleaned name (single spaces) on " - "; blank parts are dropped.
    private func splitOnSeparator(_ cleaned: String) -> [String] {
        let s: [Unicode.Scalar] = Array(cleaned.unicodeScalars)
        var parts: [String] = []
        var current: [Unicode.Scalar] = []
        var i: Int = 0
        while i < s.count {
            if s[i].value == 0x20 && i + 2 < s.count && s[i + 1].value == 0x2D && s[i + 2].value == 0x20 {
                parts.append(NameText.trim(NameText.make(current)))
                current = []
                i += 3
                continue
            }
            current.append(s[i])
            i += 1
        }
        parts.append(NameText.trim(NameText.make(current)))
        var kept: [String] = []
        for part: String in parts where !part.isEmpty { kept.append(part) }
        return kept
    }

    /// A featuring credit written after the title ("Title feat. Guest") moves to the artist side
    /// ("Artist feat. Guest" / "Title"); the guest list ends at the first version word, which stays with the title.
    private func makePair(artist: String, title: String) -> NameSplit {
        let words: [String] = Self.wordsOf(Array(title.unicodeScalars))
        var markerIndex: Int? = nil
        for (index, word) in words.enumerated() where index > 0 && index + 1 < words.count {
            var lowered: String = word.lowercased()
            if lowered.hasSuffix(".") { lowered.removeLast() }
            if Self.titleFeatureWords.contains(lowered) {
                markerIndex = index
                break
            }
        }
        guard let marker: Int = markerIndex else { return NameSplit(artist: artist, title: title) }
        var guests: [String] = []
        var tail: [String] = []
        var index: Int = marker + 1
        while index < words.count {
            if config.versionTokens.contains(NameFold.fold(words[index])) { break }
            guests.append(words[index])
            index += 1
        }
        while index < words.count {
            tail.append(words[index])
            index += 1
        }
        if guests.isEmpty { return NameSplit(artist: artist, title: title) }
        let newTitle: String = (Array(words[0..<marker]) + tail).joined(separator: " ")
        let newArtist: String = artist + " feat. " + guests.joined(separator: " ")
        return NameSplit(artist: newArtist, title: newTitle)
    }
}

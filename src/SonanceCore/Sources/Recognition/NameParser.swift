// File-name parser of the recognition pipeline (ADR 0031 #1, SPEC 9.2). Ports `Get-CleanName`, `Get-NameTokens` and
// `Get-SplitCandidates` of `tools/api-probe/Invoke-RecognitionProbe.ps1` and adds the SPEC 9.2 extras: leading track
// numbers, typographic separators, URLs and bitrate noise. Pure Swift on top of `NameFold`; works on Unicode scalars,
// every index is checked, the input is capped (hostile input never traps).
// Slice 4.5b adds six rules learnt from a real library (ADR 0031 amendment 2026-12-12): glued noise tokens, a tail of
// noise words, a version bracket reduced to its version word, a bare track number between two separators, a run of
// three or more spaces (a lost "&" or the artist/title separator) and a dash glued to the artist ("Artist- Title").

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

    /// Words kept from a bracket that holds a version word ("(Extended Mix)", "(Radio Edit)"): they qualify the version.
    private static let versionModifiers: Set<String> = ["extended", "radio", "club", "album", "single", "short", "long", "full"]

    /// Noise tokens that are never dropped from the end of a name: featuring markers (a trailing "feat." stays) and a
    /// word that is often a real title word.
    private static let keptAtTail: Set<String> = ["feat", "ft", "featuring", "original"]

    /// Shortest noise word that may be one part of a glued token ("testolyrics" = "testo" + "lyrics").
    private static let minGluedPart: Int = 4

    private static let leadingWordPunctuation: Set<Unicode.Scalar> = ["(", "[", "{", "<"]
    private static let trailingWordPunctuation: Set<Unicode.Scalar> = [")", "]", "}", ">", ".", ",", ";", ":", "!"]

    /// Which rules a cleaning applies. `current` is the display cleaning; `aliasPrimary` keeps the whole text of a
    /// version bracket (two remixers stay two names); `legacy` is the cleaning before slice 4.5b (aliases saved then
    /// were keyed with it).
    private struct Cleaning: Sendable {
        var reduceVersionBrackets: Bool
        var newRules: Bool

        static let current: Cleaning = Cleaning(reduceVersionBrackets: true, newRules: true)
        static let aliasPrimary: Cleaning = Cleaning(reduceVersionBrackets: false, newRules: true)
        static let legacy: Cleaning = Cleaning(reduceVersionBrackets: false, newRules: false)
    }

    /// Noise tokens added in slice 4.5b: the legacy cleaning does not know them.
    private static let addedNoiseTokens: Set<String> = ["vevo", "mv", "performance"]

    // MARK: Parse

    /// `baseName` is the file name without its extension.
    public func parse(_ baseName: String) -> ParsedName {
        var raw: [Unicode.Scalar] = []
        for scalar: Unicode.Scalar in baseName.unicodeScalars {
            if raw.count >= Self.maxScalars { break }
            raw.append(scalar)
        }
        let cleanedScalars: [Unicode.Scalar] = cleanScalars(raw, Cleaning.current)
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
            provisional: provisional,
            aliasKey: SearchKey.make(NameText.make(cleanScalars(raw, Cleaning.aliasPrimary))),
            legacyAliasKey: SearchKey.make(NameText.make(cleanScalars(raw, Cleaning.legacy)))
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

    private func cleanScalars(_ raw: [Unicode.Scalar], _ options: Cleaning) -> [Unicode.Scalar] {
        var s: [Unicode.Scalar] = normalizeSeparators(raw, options)
        if options.newRules {
            // Wide space runs are read after the track number is gone ("01   Artist - Title" has no lost "&").
            s = NameText.collapseEnds(s)
            s = stripTrackNumber(s)
            s = collapseWideRuns(s)
            s = NameText.collapse(s)
            s = stripLeadingMV(s)
        } else {
            s = NameText.collapse(s)
            s = stripTrackNumber(s)
        }
        s = stripTrailingCounter(s)
        s = dropNoiseWords(s)
        s = replaceBrackets(s, options)
        s = dropProducerCredits(s)
        s = NameText.collapse(s)
        if options.newRules {
            s = stripTrailingNoise(s)
            s = stripNumberParts(s)
        }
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
    private func normalizeSeparators(_ raw: [Unicode.Scalar], _ options: Cleaning) -> [Unicode.Scalar] {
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
        return options.newRules ? gluedDashSeparator(out) : out
    }

    /// Index of the dash of the first and of the last " - " (spaces both sides), nil when there is none.
    private static func spacedDashRange(_ s: [Unicode.Scalar]) -> (first: Int, last: Int)? {
        var first: Int? = nil
        var last: Int = 0
        var i: Int = 0
        while i + 2 < s.count {
            if NameText.isSpace(s[i]) && s[i + 1].value == 0x2D && NameText.isSpace(s[i + 2]) {
                if first == nil { first = i + 1 }
                last = i + 1
            }
            i += 1
        }
        guard let found: Int = first else { return nil }
        return (first: found, last: last)
    }

    /// Rule 6: "Artist- Title" (dash glued to the word before it, space after it) is the artist/title separator, but
    /// only when the name has no " - " and exactly one such dash ("Jay-Zeta" has no space after the dash).
    private func gluedDashSeparator(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        if Self.spacedDashRange(s) != nil { return s }
        var found: Int? = nil
        var count: Int = 0
        var i: Int = 1
        while i + 1 < s.count {
            if s[i].value == 0x2D && s[i - 1].value != 0x2D && !NameText.isSpace(s[i - 1]) && NameText.isSpace(s[i + 1]) {
                count += 1
                if found == nil { found = i }
            }
            i += 1
        }
        guard count == 1, let at: Int = found else { return s }
        var after: Int = at + 1
        while after < s.count && NameText.isSpace(s[after]) { after += 1 }
        if after >= s.count { return s }
        var out: [Unicode.Scalar] = Array(s[0..<at])
        out.append(" ")
        out.append("-")
        out.append(contentsOf: s[(at + 1)...])
        return out
    }

    /// Rule 5: a run of three or more whitespace scalars is a lost "&" between artists when a " - " follows it
    /// ("A   B - Title" -> "A & B - Title"); in a name without any " - " the first run becomes the artist/title
    /// separator and later runs one space. A run next to a dash, or at either end, is one space.
    private func collapseWideRuns(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let dashes: (first: Int, last: Int)? = Self.spacedDashRange(s)
        var separatorUsed: Bool = dashes != nil
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(s.count)
        var i: Int = 0
        while i < s.count {
            if !NameText.isSpace(s[i]) {
                out.append(s[i])
                i += 1
                continue
            }
            var end: Int = i
            while end < s.count && NameText.isSpace(s[end]) { end += 1 }
            if end - i < 3 {
                out.append(contentsOf: s[i..<end])
                i = end
                continue
            }
            let atEdge: Bool = i == 0 || end == s.count
            let nextToDash: Bool = (end < s.count && s[end].value == 0x2D) || (i > 0 && s[i - 1].value == 0x2D)
            if atEdge || nextToDash {
                out.append(" ")
            } else if let range: (first: Int, last: Int) = dashes {
                // A lost "&" sits between two artist names: before the first " - " and after a word character.
                if end <= range.first && i > 0 && NameText.isWordScalar(s[i - 1]) {
                    out.append(" ")
                    out.append("&")
                    out.append(" ")
                } else {
                    out.append(" ")
                }
            } else if !separatorUsed {
                separatorUsed = true
                out.append(" ")
                out.append("-")
                out.append(" ")
            } else {
                out.append(" ")
            }
            i = end
        }
        return out
    }

    /// Rule 2 (leading half): a leading "MV" followed by more text is a download tag ("MV Artist - Title").
    private func stripLeadingMV(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        if !config.noiseTokens.contains("mv") { return s }
        guard s.count > 3, s[0].value == 0x4D || s[0].value == 0x6D, s[1].value == 0x56 || s[1].value == 0x76,
            NameText.isSpace(s[2])
        else { return s }
        var index: Int = 2
        while index < s.count && NameText.isSpace(s[index]) { index += 1 }
        if index >= s.count { return s }
        return Array(s[index...])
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
    private func replaceBrackets(_ s: [Unicode.Scalar], _ options: Cleaning) -> [Unicode.Scalar] {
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
                    out.append(contentsOf: bracketReplacement(Array(s[(i + 1)..<j]), options))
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

    private func bracketReplacement(_ inner: [Unicode.Scalar], _ options: Cleaning) -> [Unicode.Scalar] {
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
        if isNoise(NameFold.tokens(text), legacy: !options.newRules) { return [" "] }
        if options.reduceVersionBrackets, let reduced: String = versionOnly(text) { return Array((" " + reduced + " ").unicodeScalars) }
        return Array((" " + text + " ").unicodeScalars)
    }

    /// Rule 3: a bracket with a version word keeps only the version words, a year and the words that qualify a version
    /// ("(Zeno Remix)" -> "Remix", "(Official Live Performance)" -> "Live", "(Live at Somewhere)" -> "Live"). nil when
    /// the bracket has no version word, nothing would be dropped, or it carries a featuring or producer credit.
    private func versionOnly(_ text: String) -> String? {
        let words: [String] = Self.wordsOf(Array(text.unicodeScalars))
        var kept: [String] = []
        var hasVersion: Bool = false
        var dropped: Bool = false
        for word: String in words {
            let tokens: [String] = NameFold.tokens(word)
            var keep: Bool = !tokens.isEmpty
            var versionInWord: Bool = false
            for token: String in tokens {
                if Self.titleFeatureWords.contains(token) || token == "prod" { return nil }
                if config.versionTokens.contains(token) {
                    versionInWord = true
                } else if !(Self.isYear(token) || Self.versionModifiers.contains(token)) {
                    keep = false
                }
            }
            if keep {
                kept.append(word)
                if versionInWord { hasVersion = true }
            } else {
                dropped = true
            }
        }
        if !hasVersion || !dropped { return nil }
        return kept.joined(separator: " ")
    }

    /// True when every token is noise, a year, a bitrate or a format word (an empty list counts: "()", "[...]").
    private func isNoise(_ tokens: [String], legacy: Bool) -> Bool {
        var i: Int = 0
        while i < tokens.count {
            let token: String = tokens[i]
            let knownNoise: Bool = config.noiseTokens.contains(token) && !(legacy && Self.addedNoiseTokens.contains(token))
            if knownNoise || Self.extraNoiseTokens.contains(token) || Self.isYear(token) {
                i += 1
                continue
            }
            if !legacy && isGluedNoise(token) {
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

    /// Rule 1: a token made of two or three noise words stuck together ("testolyrics", "lyricstesto") is noise. Each
    /// part is at least `minGluedPart` letters, so short words and markers never glue into a title word by accident.
    private func isGluedNoise(_ token: String) -> Bool {
        let chars: [Unicode.Scalar] = Array(token.unicodeScalars)
        if chars.count < 2 * Self.minGluedPart || chars.count > 48 { return false }
        var parts: [[Unicode.Scalar]] = []
        var seen: Set<String> = []
        for word: String in config.noiseTokens.union(Self.extraNoiseTokens) {
            if Self.titleFeatureWords.contains(word) || word.unicodeScalars.count < Self.minGluedPart { continue }
            if seen.insert(word).inserted { parts.append(Array(word.unicodeScalars)) }
        }
        return splitsIntoNoise(chars, from: 0, used: 0, parts: parts)
    }

    private func splitsIntoNoise(_ chars: [Unicode.Scalar], from start: Int, used: Int, parts: [[Unicode.Scalar]]) -> Bool {
        if start == chars.count { return used >= 2 }
        if used >= 3 { return false }
        for part: [Unicode.Scalar] in parts {
            let end: Int = start + part.count
            if end <= chars.count && Array(chars[start..<end]) == part {
                if splitsIntoNoise(chars, from: end, used: used + 1, parts: parts) { return true }
            }
        }
        return false
    }

    /// Rule 2 (trailing half): drops the noise words at the end of a name that has no brackets around them
    /// ("Title Official Video", "Title Videoclip Uffici"), plus a truncated last word that follows a noise word (at most
    /// two letters, or a prefix of at least four letters of a noise token). Nothing is dropped when it would leave the
    /// name empty or end it with a separator.
    private func stripTrailingNoise(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let words: [String] = Self.wordsOf(s)
        var end: Int = words.count
        if end >= 2 && isTruncatedFragment(words[end - 1]) && isTailNoiseWord(words[end - 2]) { end -= 1 }
        while end > 0 && isTailNoiseWord(words[end - 1]) { end -= 1 }
        if end == words.count || end == 0 { return s }
        if words[end - 1] == "-" { return s }
        return Array(words[0..<end].joined(separator: " ").unicodeScalars)
    }

    private func isTailNoiseWord(_ word: String) -> Bool {
        let tokens: [String] = NameFold.tokens(word)
        if tokens.isEmpty { return false }
        for token: String in tokens {
            if Self.keptAtTail.contains(token) { return false }
            if config.noiseTokens.contains(token) || isGluedNoise(token) { continue }
            return false
        }
        return true
    }

    private func isTruncatedFragment(_ word: String) -> Bool {
        let tokens: [String] = NameFold.tokens(word)
        guard tokens.count == 1, let token: String = tokens.first else { return false }
        for scalar: Unicode.Scalar in token.unicodeScalars where NameText.isASCIIDigit(scalar) { return false }
        let length: Int = token.unicodeScalars.count
        if length <= 2 { return true }
        if length < 4 { return false }
        for noise: String in config.noiseTokens
        where noise.unicodeScalars.count > length && noise.hasPrefix(token) && !Self.keptAtTail.contains(noise) {
            return true
        }
        return false
    }

    /// Rule 4: a part of 1-3 digits between two " - " is a track number in the middle of the name
    /// ("Artist - 02 - Title"): dropped. The first and the last part are never dropped.
    private func stripNumberParts(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var parts: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        var i: Int = 0
        while i < s.count {
            if s[i].value == 0x20 && i + 2 < s.count && s[i + 1].value == 0x2D && s[i + 2].value == 0x20 {
                parts.append(current)
                current = []
                i += 3
                continue
            }
            current.append(s[i])
            i += 1
        }
        parts.append(current)
        if parts.count < 3 { return s }
        var kept: [[Unicode.Scalar]] = []
        var dropped: Bool = false
        for (index, part) in parts.enumerated() {
            if index > 0 && index < parts.count - 1 && Self.isShortNumber(part) {
                dropped = true
            } else {
                kept.append(part)
            }
        }
        if !dropped { return s }
        var out: [Unicode.Scalar] = []
        for (index, part) in kept.enumerated() {
            if index > 0 {
                out.append(" ")
                out.append("-")
                out.append(" ")
            }
            out.append(contentsOf: part)
        }
        return out
    }

    private static func isShortNumber(_ part: [Unicode.Scalar]) -> Bool {
        if part.isEmpty || part.count > 3 { return false }
        for scalar: Unicode.Scalar in part where !NameText.isASCIIDigit(scalar) { return false }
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

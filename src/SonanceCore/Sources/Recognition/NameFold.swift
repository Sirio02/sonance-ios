// Text folding and name-token similarity for the recognition pipeline (ADR 0031 #1). A line-by-line port of the
// functions of `tools/api-probe/Invoke-RecognitionProbe.ps1` (`ConvertTo-Folded`, `Get-Tokens`, `Get-Lev`,
// `Test-TokenMatch`, `Get-Claim`, `Get-Coverage`, `Get-MainTitle`).
// Like `SearchKey`, this file needs Foundation (canonical decomposition); both APIs exist in swift-corelibs-foundation.
import Foundation

/// Small scalar-level text helpers shared by the recognition files. Internal: not part of the public API.
enum NameText {
    /// Letter or decimal digit (the probe's `[char]::IsLetterOrDigit`).
    static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber:
            return true
        default:
            return false
        }
    }

    /// Regex `\w` for the cases that matter here: letters, digits and the underscore.
    static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        return scalar.value == 0x5F || isLetterOrDigit(scalar)
    }

    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        return scalar.properties.isWhitespace
    }

    static func make(_ scalars: [Unicode.Scalar]) -> String {
        var view: String.UnicodeScalarView = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    static func make(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view: String.UnicodeScalarView = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// One past the last scalar of the word run that starts at `start` (`start` when it is not a word scalar).
    static func wordEnd(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
        var end: Int = start
        while end < scalars.count && isWordScalar(scalars[end]) { end += 1 }
        return end
    }

    /// Whitespace runs become one space; both ends are trimmed (regex `\s+` -> " " then Trim).
    static func collapse(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(scalars.count)
        var pendingSpace: Bool = false
        for scalar: Unicode.Scalar in scalars {
            if isSpace(scalar) {
                pendingSpace = !out.isEmpty
            } else {
                if pendingSpace {
                    out.append(" ")
                    pendingSpace = false
                }
                out.append(scalar)
            }
        }
        return out
    }

    static func trim(_ text: String) -> String {
        return make(collapseEnds(Array(text.unicodeScalars)))
    }

    /// Trims whitespace at both ends only (interior runs stay).
    static func collapseEnds(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var start: Int = 0
        var end: Int = scalars.count
        while start < end && isSpace(scalars[start]) { start += 1 }
        while end > start && isSpace(scalars[end - 1]) { end -= 1 }
        return Array(scalars[start..<end])
    }

    static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        return scalar.value >= 0x30 && scalar.value <= 0x39
    }
}

public enum NameFold {
    /// Probe `ConvertTo-Folded`: NFD, nonspacing marks dropped, letters and digits lowercased, everything else a
    /// space, runs of spaces collapsed, ends trimmed. Normalizes nothing else (no apostrophe or dash mapping: they
    /// become spaces like every other punctuation).
    public static func fold(_ text: String) -> String {
        if text.isEmpty { return "" }
        let decomposed: String = text.decomposedStringWithCanonicalMapping
        var out: String.UnicodeScalarView = String.UnicodeScalarView()
        var pendingSpace: Bool = false
        for scalar: Unicode.Scalar in decomposed.unicodeScalars {
            let category: Unicode.GeneralCategory = scalar.properties.generalCategory
            if category == .nonspacingMark { continue }
            if NameText.isLetterOrDigit(scalar) {
                for lowered: Unicode.Scalar in scalar.properties.lowercaseMapping.unicodeScalars {
                    if lowered.properties.generalCategory == .nonspacingMark { continue }
                    if pendingSpace && !out.isEmpty { out.append(" ") }
                    pendingSpace = false
                    out.append(lowered)
                }
            } else {
                pendingSpace = true
            }
        }
        return String(out)
    }

    /// Probe `Get-Tokens`: the folded text split on spaces; empty for an empty fold.
    public static func tokens(_ text: String) -> [String] {
        let folded: String = fold(text)
        if folded.isEmpty { return [] }
        var result: [String] = []
        for piece: Substring in folded.split(separator: " ", omittingEmptySubsequences: true) {
            result.append(String(piece))
        }
        return result
    }

    /// Probe `Get-Lev`: edit distance over Unicode scalars.
    public static func levenshtein(_ a: String, _ b: String) -> Int {
        let x: [Unicode.Scalar] = Array(a.unicodeScalars)
        let y: [Unicode.Scalar] = Array(b.unicodeScalars)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous: [Int] = Array(0...y.count)
        var current: [Int] = Array(repeating: 0, count: y.count + 1)
        for i: Int in 1...x.count {
            current[0] = i
            for j: Int in 1...y.count {
                let cost: Int = (x[i - 1] == y[j - 1]) ? 0 : 1
                current[j] = min(min(previous[j] + 1, current[j - 1] + 1), previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[y.count]
    }

    /// Longest token compared for typos: longer tokens only match when equal (bounds the cost on hostile input).
    private static let maxTypoLength: Int = 64

    /// Probe `Test-TokenMatch`: equal, or both at least 5 scalars long and one edit apart.
    public static func tokensMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let lengthA: Int = a.unicodeScalars.count
        let lengthB: Int = b.unicodeScalars.count
        if lengthA >= 5 && lengthB >= 5 && lengthA <= maxTypoLength && lengthB <= maxTypoLength {
            if abs(lengthA - lengthB) > 1 { return false }
            return levenshtein(a, b) <= 1
        }
        return false
    }

    /// Probe `Get-Coverage`: the share of `need` found in `have`, without keeping the claim.
    public static func coverage(need: [String], have: [String]) -> Double {
        var used: [Bool] = Array(repeating: false, count: have.count)
        return claim(need: need, have: have, used: &used)
    }

    /// Probe `Get-Claim`: the share of `need` tokens matched to still-unused `have` tokens; marks the ones it takes,
    /// so a name token explains at most one field. Typo-tolerant on long tokens. When tokens alone fall short, the
    /// joined `need` may equal a run of adjacent unused `have` tokens ("dark side" = "darkside"). `used` is grown to
    /// `have.count` when shorter.
    public static func claim(need: [String], have: [String], used: inout [Bool]) -> Double {
        if need.isEmpty { return 0.0 }
        while used.count < have.count { used.append(false) }
        var taken: [Int] = []
        for token: String in need {
            for k: Int in 0..<have.count {
                if !used[k] && tokensMatch(token, have[k]) {
                    used[k] = true
                    taken.append(k)
                    break
                }
            }
        }
        if taken.count == need.count { return 1.0 }
        let joined: String = need.joined()
        let joinedLength: Int = joined.unicodeScalars.count
        if joinedLength >= 4 {
            for k: Int in taken { used[k] = false }
            for i: Int in 0..<have.count {
                var run: String = ""
                var j: Int = i
                while j < have.count && !used[j] {
                    run += have[j]
                    if run == joined {
                        for x: Int in i...j { used[x] = true }
                        return 1.0
                    }
                    if run.unicodeScalars.count >= joinedLength { break }
                    j += 1
                }
            }
            for k: Int in taken { used[k] = true }
        }
        return Double(taken.count) / Double(need.count)
    }

    /// Probe `Get-MainTitle`: every "(...)" or "[...]" group (up to the first closing bracket of either kind) replaced
    /// by a space, ends trimmed. Interior spaces are not collapsed.
    public static func mainTitle(_ title: String) -> String {
        let scalars: [Unicode.Scalar] = Array(title.unicodeScalars)
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(scalars.count)
        var i: Int = 0
        var noCloserLeft: Bool = false  // once a search ran off the end, no later opener can find a closer either
        while i < scalars.count {
            let scalar: Unicode.Scalar = scalars[i]
            if !noCloserLeft && (scalar.value == 0x28 || scalar.value == 0x5B) {
                var j: Int = i + 1
                while j < scalars.count && scalars[j].value != 0x29 && scalars[j].value != 0x5D { j += 1 }
                if j < scalars.count {
                    out.append(" ")
                    i = j + 1
                    continue
                }
                noCloserLeft = true
            }
            out.append(scalar)
            i += 1
        }
        return NameText.make(NameText.collapseEnds(out))
    }
}

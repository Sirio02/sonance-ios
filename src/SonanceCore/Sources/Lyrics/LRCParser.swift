// Synced lyrics in the LRC text form (slice 6.3). Pure and total: the text comes from the network, so anything that
// is not understood is left out and nothing traps.

/// One timed line of synced lyrics.
public struct LyricLine: Sendable, Equatable {
    /// When the line starts, from the start of the track.
    public var startMs: Int
    /// Empty for an instrumental pause.
    public var text: String

    public init(startMs: Int, text: String) {
        self.startMs = startMs
        self.text = text
    }
}

public enum LRCParser {
    /// A song has a few hundred lines at most: this bounds hostile input.
    public static let maxLines: Int = 2000
    /// Longest content of a bracket read as a stamp or an offset, so the search for its end stays short.
    static let maxTagLength: Int = 32
    /// Keeps the arithmetic far from overflow and still allows tracks of many hours.
    static let maxMinuteDigits: Int = 4
    static let maxOffsetDigits: Int = 7

    /// The lines of `text` in time order (equal times keep the file order), with its `[offset:]` applied. Lines
    /// without a valid stamp (ID tags, free text) are left out.
    public static func parse(_ text: String) -> [LyricLine] {
        let scalars: [Unicode.Scalar] = Array(text.unicodeScalars)
        // Scalars, not characters: "\r\n" is one Character.
        let rows: [ArraySlice<Unicode.Scalar>] = scalars.split(whereSeparator: { (scalar: Unicode.Scalar) -> Bool in
            scalar == "\n" || scalar == "\r"
        })
        var timed: [LyricLine] = []
        var offsetMs: Int = 0
        for row: ArraySlice<Unicode.Scalar> in rows {
            let line: [Unicode.Scalar] = Array(row)
            var index: Int = skipBlank(line, from: 0)
            var starts: [Int] = []
            while index < line.count && line[index] == "[" {
                guard let close: Int = closing("]", in: line, after: index) else { break }
                let content: [Unicode.Scalar] = NameText.collapseEnds(Array(line[(index + 1)..<close]))
                if !isStampShaped(content) {
                    // After a stamp this is part of the words ("[Coro]"); before one it is an ID tag.
                    if starts.isEmpty, let value: Int = offset(content) { offsetMs = value }
                    break
                }
                // A stamp-shaped bracket with impossible numbers is dropped, never shown as words.
                if let start: Int = milliseconds(content), starts.count < maxLines { starts.append(start) }
                index = skipBlank(line, from: close + 1)
            }
            if starts.isEmpty || timed.count >= maxLines { continue }
            let words: String = cleaned(Array(line[index...]))
            for start: Int in starts where timed.count < maxLines {
                timed.append(LyricLine(startMs: start, text: words))
            }
        }
        // Sorted before the offset: the clamp at 0 must not mix up lines that are out of order in the file.
        let sorted: [LyricLine] = timed.enumerated().sorted { (a, b) -> Bool in
            (a.element.startMs, a.offset) < (b.element.startMs, b.offset)
        }.map { (item) -> LyricLine in item.element }
        // LRC convention: a positive offset shows the lyrics sooner.
        return sorted.map { (line: LyricLine) -> LyricLine in
            LyricLine(startMs: max(0, line.startMs - offsetMs), text: line.text)
        }
    }

    // MARK: - Private

    private static func skipBlank(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
        var index: Int = start
        while index < scalars.count && (NameText.isSpace(scalars[index]) || scalars[index] == "\u{FEFF}") {
            index += 1
        }
        return index
    }

    /// Where the bracket opened at `open` ends, looking no further than a tag can be long.
    private static func closing(_ end: Unicode.Scalar, in scalars: [Unicode.Scalar], after open: Int) -> Int? {
        let limit: Int = min(scalars.count, open + 2 + maxTagLength)
        var index: Int = open + 1
        while index < limit {
            if scalars[index] == end { return index }
            index += 1
        }
        return nil
    }

    /// Digits, ':' and '.', starting with a digit and holding a ':': meant as a time, valid or not.
    private static func isStampShaped(_ content: [Unicode.Scalar]) -> Bool {
        guard let first: Unicode.Scalar = content.first, NameText.isASCIIDigit(first), content.contains(":") else {
            return false
        }
        return content.allSatisfy { (scalar: Unicode.Scalar) -> Bool in
            NameText.isASCIIDigit(scalar) || scalar == ":" || scalar == "."
        }
    }

    /// "mm:ss", "mm:ss.x" to "mm:ss.xxx" (':' also before the fraction). Nil when it is none of these.
    private static func milliseconds(_ content: [Unicode.Scalar]) -> Int? {
        var index: Int = 0
        guard let minutes = number(content, at: &index, atMost: maxMinuteDigits),
            index < content.count, content[index] == ":"
        else { return nil }
        index += 1
        guard let seconds = number(content, at: &index, atMost: 2), seconds.value < 60 else { return nil }
        var fractionMs: Int = 0
        if index < content.count {
            guard content[index] == "." || content[index] == ":" else { return nil }
            index += 1
            guard let fraction = number(content, at: &index, atMost: 3), index == content.count else { return nil }
            let scale: Int = fraction.digits == 1 ? 100 : (fraction.digits == 2 ? 10 : 1)
            fractionMs = fraction.value * scale
        }
        return minutes.value * 60_000 + seconds.value * 1000 + fractionMs
    }

    /// The run of ASCII digits at `index`: nil when there is none or it is longer than `atMost`.
    private static func number(
        _ scalars: [Unicode.Scalar], at index: inout Int, atMost: Int
    ) -> (value: Int, digits: Int)? {
        var value: Int = 0
        var digits: Int = 0
        while index < scalars.count && NameText.isASCIIDigit(scalars[index]) {
            if digits == atMost { return nil }
            value = value * 10 + Int(scalars[index].value - 0x30)
            digits += 1
            index += 1
        }
        return digits == 0 ? nil : (value: value, digits: digits)
    }

    /// The value of "offset:+/-ms", nil for any other tag or a number that makes no sense.
    private static func offset(_ content: [Unicode.Scalar]) -> Int? {
        let key: [Unicode.Scalar] = Array("offset:".unicodeScalars)
        if content.count <= key.count { return nil }
        if NameText.make(content[0..<key.count]).lowercased() != "offset:" { return nil }
        let rest: [Unicode.Scalar] = NameText.collapseEnds(Array(content[key.count...]))
        var index: Int = 0
        var sign: Int = 1
        if let first: Unicode.Scalar = rest.first, first == "+" || first == "-" {
            sign = first == "-" ? -1 : 1
            index = 1
        }
        guard let read = number(rest, at: &index, atMost: maxOffsetDigits), index == rest.count else { return nil }
        return sign * read.value
    }

    /// The words of a line: per-word stamps ("<00:12.34>") out, ends trimmed.
    private static func cleaned(_ scalars: [Unicode.Scalar]) -> String {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(scalars.count)
        var index: Int = 0
        while index < scalars.count {
            if scalars[index] == "<", let close: Int = closing(">", in: scalars, after: index),
                isStampShaped(NameText.collapseEnds(Array(scalars[(index + 1)..<close])))
            {
                index = close + 1
                // The spaces around a removed stamp must not add up.
                if out.isEmpty || NameText.isSpace(out[out.count - 1]) { index = skipBlank(scalars, from: index) }
                continue
            }
            out.append(scalars[index])
            index += 1
        }
        return NameText.make(NameText.collapseEnds(out))
    }
}

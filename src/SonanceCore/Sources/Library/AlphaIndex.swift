// A-Z index of the library lists (ADR 0032 #3): pure grouping logic, tested on Linux.

/// A run of consecutive rows whose sort keys start with the same index letter.
public struct AlphaSection: Sendable, Equatable {
    /// "A"..."Z", or "#" for any other first character (digits, symbols, other scripts, empty key).
    public let letter: String
    /// Index of the first row of the run.
    public let start: Int
    /// One past the last row of the run.
    public let end: Int

    public init(letter: String, start: Int, end: Int) {
        self.letter = letter
        self.start = start
        self.end = end
    }

    public var range: Range<Int> { start..<end }
}

public enum AlphaIndex {
    /// The index letter of a sort key (`SearchKey` form: folded, so "e" for "È"): its first character upper-cased
    /// when it is an ASCII letter, "#" otherwise.
    public static func letter(forKey key: String) -> String {
        guard let first: Unicode.Scalar = key.unicodeScalars.first else { return "#" }
        let value: UInt32 = first.value
        if value >= 0x41 && value <= 0x5A, let scalar: Unicode.Scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        if value >= 0x61 && value <= 0x7A, let scalar: Unicode.Scalar = Unicode.Scalar(value - 0x20) {
            return String(Character(scalar))
        }
        return "#"
    }

    /// Groups already sorted keys into runs of equal letters, in order. Two runs can share "#" (digits sort before
    /// letters and other scripts after them): each run is its own section.
    public static func sections(forKeys keys: [String]) -> [AlphaSection] {
        var result: [AlphaSection] = []
        var currentLetter: String = ""
        var start: Int = 0
        for (index, key): (Int, String) in keys.enumerated() {
            let letter: String = Self.letter(forKey: key)
            if index == 0 {
                currentLetter = letter
                start = 0
            } else if letter != currentLetter {
                result.append(AlphaSection(letter: currentLetter, start: start, end: index))
                currentLetter = letter
                start = index
            }
        }
        if !keys.isEmpty {
            result.append(AlphaSection(letter: currentLetter, start: start, end: keys.count))
        }
        return result
    }

    /// The letters of the index strip: each letter once, in order of first appearance.
    public static func stripLetters(_ sections: [AlphaSection]) -> [String] {
        var seen: Set<String> = []
        var letters: [String] = []
        for section: AlphaSection in sections where seen.insert(section.letter).inserted {
            letters.append(section.letter)
        }
        return letters
    }

    /// Maps a vertical position in the strip (0 = top, 1 = bottom, clamped) to a letter index of `count` letters.
    public static func stripIndex(fraction: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let clamped: Double = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        return min(Int(clamped * Double(count)), count - 1)
    }
}

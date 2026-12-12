// Catalog identifiers carried by tags (ADR 0034 #3): MusicBrainz IDs and ISRC. Pure, no Foundation.

public enum MusicIdentifiers {
    /// A MusicBrainz ID (a UUID, 8-4-4-4-12 hex digits) in lower case, or nil. Surrounding spaces are ignored; a
    /// tag holding several values ("id1; id2" or "id1/id2") gives its first valid one.
    public static func mbid(_ text: String?) -> String? {
        guard let text: String = text else { return nil }
        for part: Substring in text.split(whereSeparator: { (c: Character) -> Bool in c == ";" || c == "/" || c == "," }) {
            if let value: String = singleMBID(part) { return value }
        }
        return nil
    }

    /// An ISRC (2 letters, 3 letters or digits, 7 digits) in upper case without separators, or nil. Spaces and
    /// hyphens inside are removed; several values ("A; B") give the first valid one.
    public static func isrc(_ text: String?) -> String? {
        guard let text: String = text else { return nil }
        for part: Substring in text.split(whereSeparator: { (c: Character) -> Bool in c == ";" || c == "/" || c == "," }) {
            if let value: String = singleISRC(part) { return value }
        }
        return nil
    }

    private static func singleMBID(_ part: Substring) -> String? {
        let scalars: [Unicode.Scalar] = TagText.trimmed(Array(part.unicodeScalars))
        guard scalars.count == 36 else { return nil }
        var result: String = ""
        for (index, scalar) in scalars.enumerated() {
            if index == 8 || index == 13 || index == 18 || index == 23 {
                guard scalar == "-" else { return nil }
                result.unicodeScalars.append(scalar)
                continue
            }
            guard let lowered: Unicode.Scalar = hexLowered(scalar) else { return nil }
            result.unicodeScalars.append(lowered)
        }
        return result
    }

    private static func singleISRC(_ part: Substring) -> String? {
        var kept: [Unicode.Scalar] = []
        for scalar: Unicode.Scalar in part.unicodeScalars where scalar != "-" && !TagText.isSpace(scalar) {
            kept.append(scalar)
        }
        guard kept.count == 12 else { return nil }
        var result: String = ""
        for (index, scalar) in kept.enumerated() {
            let upper: Unicode.Scalar = upperASCII(scalar)
            let isLetter: Bool = upper.value >= 65 && upper.value <= 90
            let isDigit: Bool = upper.value >= 48 && upper.value <= 57
            switch index {
            case 0, 1: guard isLetter else { return nil }
            case 2, 3, 4: guard isLetter || isDigit else { return nil }
            default: guard isDigit else { return nil }
            }
            result.unicodeScalars.append(upper)
        }
        return result
    }

    private static func hexLowered(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        switch scalar.value {
        case 48...57, 97...102: return scalar
        case 65...70: return Unicode.Scalar(scalar.value + 32)
        default: return nil
        }
    }

    private static func upperASCII(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        if scalar.value >= 97 && scalar.value <= 122, let upper: Unicode.Scalar = Unicode.Scalar(scalar.value - 32) {
            return upper
        }
        return scalar
    }
}

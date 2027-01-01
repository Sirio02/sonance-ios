// ReplayGain and iTunNORM string parsing (import pipeline, ADR 0019 and 0030; SPEC 8; origin: spike S0.5). Pure, no Foundation.

public enum ReplayGain {
    /// "-6.54 dB", "+1.20 dB", "-6.54", "\u{2212}6.54 dB" (U+2212 minus), "1.2dB". Nil when malformed.
    public static func parseGain(_ text: String) -> Double? {
        var scalars = TagText.trimmed(Array(text.unicodeScalars))
        // Optional "dB" suffix, any case, optional space before it.
        if scalars.count >= 2 {
            let last = scalars[scalars.count - 1].value
            let beforeLast = scalars[scalars.count - 2].value
            if (last == 0x42 || last == 0x62) && (beforeLast == 0x44 || beforeLast == 0x64) {
                scalars.removeLast(2)
                scalars = TagText.trimmed(scalars)
            }
        }
        return parseSignedDecimal(scalars)
    }

    /// "0.988", "0.988000", "1". Nil when malformed or negative.
    public static func parsePeak(_ text: String) -> Double? {
        let scalars = TagText.trimmed(Array(text.unicodeScalars))
        guard let value = parseSignedDecimal(scalars), value >= 0 else { return nil }
        return value
    }

    /// Gain in dB derived from an iTunNORM (Sound Check) value: ten space-separated 8-digit hex fields,
    /// a leading space allowed. Fields 0 and 1 are the left and right volume adjustment in units of
    /// 1/1000 W/kg; the gain is `-10 * log10(max(f0, f1) / 1000)`.
    ///
    /// Source caveat: iTunes does not document the format. The conversion is the community
    /// reverse-engineered one (same constants as common ReplayGain converters) and the result may
    /// differ from what iTunes plays by a fraction of a dB. Accepts two or more hex fields; iTunes
    /// writes ten. Nil for non-hex fields or when both adjustments are zero.
    public static func parseITunNorm(_ text: String) -> Double? {
        var fields: [UInt32] = []
        var current: UInt64 = 0
        var digits = 0
        var inField = false
        for scalar in text.unicodeScalars {
            if TagText.isSpace(scalar) {
                if inField {
                    fields.append(UInt32(truncatingIfNeeded: current))
                    current = 0
                    digits = 0
                    inField = false
                }
                continue
            }
            guard let nibble = hexValue(scalar) else { return nil }
            inField = true
            digits += 1
            if digits > 8 { return nil }
            current = (current << 4) | UInt64(nibble)
        }
        if inField { fields.append(UInt32(truncatingIfNeeded: current)) }
        guard fields.count >= 2 else { return nil }
        let loudest = max(fields[0], fields[1])
        guard loudest > 0 else { return nil }
        let gain = -10.0 * CoreMath.decimalLogarithm(Double(loudest) / 1000.0)
        return gain.isFinite ? gain : nil
    }

    // MARK: Internals

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt32? {
        let value = scalar.value
        if value >= 0x30 && value <= 0x39 { return value - 0x30 }
        if value >= 0x41 && value <= 0x46 { return value - 0x41 + 10 }
        if value >= 0x61 && value <= 0x66 { return value - 0x61 + 10 }
        return nil
    }

    /// `[+-]digits[.digits]` (also U+2212). Nothing else, at most 30 digits.
    private static func parseSignedDecimal(_ input: [Unicode.Scalar]) -> Double? {
        var index = 0
        var negative = false
        if index < input.count {
            let first = input[index].value
            if first == 0x2D || first == 0x2212 {
                negative = true
                index += 1
            } else if first == 0x2B {
                index += 1
            }
        }
        var whole = ""
        var fraction = ""
        while index < input.count, let digit = asciiDigit(input[index]) {
            whole.append(digit)
            index += 1
        }
        if index < input.count, input[index].value == 0x2E {
            index += 1
            while index < input.count, let digit = asciiDigit(input[index]) {
                fraction.append(digit)
                index += 1
            }
        }
        guard index == input.count, !(whole.isEmpty && fraction.isEmpty), whole.count + fraction.count <= 30 else {
            return nil
        }
        let canonical = (whole.isEmpty ? "0" : whole) + "." + (fraction.isEmpty ? "0" : fraction)
        guard let magnitude = Double(canonical), magnitude.isFinite else { return nil }
        return negative ? -magnitude : magnitude
    }

    private static func asciiDigit(_ scalar: Unicode.Scalar) -> Character? {
        let value = scalar.value
        guard value >= 0x30, value <= 0x39 else { return nil }
        return Character(scalar)
    }
}

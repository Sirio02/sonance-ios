// Compact, versioned text form of a `PressingPalette` for the `album.palette` column (ADR 0012 PressingPalette,
// ADR 0029). Pure Swift, no Foundation: numbers are written as scaled integers, so there is no locale or
// float-formatting dependence.

/// Format `v1`: `v1;<kind>;<dominant>;<disc>;<accent>|<accent>|...`
///
/// - `kind`: `p` (pressing) or `k` (classic black).
/// - a colour: `L,C,H` as integers in units of 1e-4 (hue in radians); `-` for an absent dominant.
/// - at most `maximumAccents` accents; zero accents is an empty last field.
/// Decoding is strict: an unknown version, an unknown kind, a wrong field count or a number that is not a plain
/// integer in range gives nil, never a trap.
public enum PaletteCodec {
    public static let version: String = "v1"
    public static let maximumAccents: Int = 8
    /// Numbers are stored in units of 1 / `scale`.
    static let scale: Double = 10_000
    /// Largest accepted stored magnitude (value 100.0): rejects junk without limiting any real colour.
    static let limit: Int = 1_000_000

    public static func encode(_ palette: PressingPalette) -> String {
        let kind: String = (palette.kind == .pressing) ? "p" : "k"
        let dominant: String = palette.dominant.map { PaletteCodec.encode(color: $0) } ?? "-"
        let accents: [String] = palette.accents.prefix(maximumAccents).map { PaletteCodec.encode(color: $0) }
        return [version, kind, dominant, encode(color: palette.disc), accents.joined(separator: "|")]
            .joined(separator: ";")
    }

    public static func decode(_ text: String) -> PressingPalette? {
        let fields: [Substring] = text.split(separator: ";", maxSplits: 8, omittingEmptySubsequences: false)
        guard fields.count == 5, fields[0] == Substring(version) else { return nil }
        let kind: PressingPalette.Kind
        switch fields[1] {
        case "p": kind = .pressing
        case "k": kind = .classicBlack
        default: return nil
        }
        var dominant: OKLCH? = nil
        if fields[2] != "-" {
            guard let parsed: OKLCH = decode(color: fields[2]) else { return nil }
            dominant = parsed
        }
        guard let disc: OKLCH = decode(color: fields[3]) else { return nil }
        var accents: [OKLCH] = []
        if !fields[4].isEmpty {
            let parts: [Substring] = fields[4].split(separator: "|", maxSplits: maximumAccents, omittingEmptySubsequences: false)
            if parts.count > maximumAccents { return nil }
            for part: Substring in parts {
                guard let parsed: OKLCH = decode(color: part) else { return nil }
                accents.append(parsed)
            }
        }
        return PressingPalette(kind: kind, dominant: dominant, disc: disc, accents: accents)
    }

    // MARK: Colour

    private static func encode(color: OKLCH) -> String {
        return "\(scaled(color.l)),\(scaled(color.c)),\(scaled(color.h))"
    }

    /// Rounds to the grid; non-finite values become 0 and large ones are clamped to the accepted range.
    private static func scaled(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        let clamped: Double = min(max(value * scale, -Double(limit)), Double(limit))
        return Int(clamped.rounded())
    }

    private static func decode(color text: Substring) -> OKLCH? {
        let numbers: [Substring] = text.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false)
        guard numbers.count == 3,
              let l: Int = integer(numbers[0]),
              let c: Int = integer(numbers[1]),
              let h: Int = integer(numbers[2])
        else { return nil }
        return OKLCH(l: Double(l) / scale, c: Double(c) / scale, h: Double(h) / scale)
    }

    /// A plain decimal integer (optional leading minus), at most 8 characters, within `limit`.
    private static func integer(_ text: Substring) -> Int? {
        if text.isEmpty || text.count > 8 { return nil }
        guard let value: Int = Int(text), abs(value) <= limit else { return nil }
        return value
    }
}

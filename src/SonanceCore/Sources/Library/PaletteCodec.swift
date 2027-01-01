// Compact, versioned text form of a `PressingPalette` for the `album.palette` column (ADR 0012 PressingPalette,
// ADR 0029). Pure Swift, no Foundation: numbers are written as scaled integers, so there is no locale or
// float-formatting dependence.

/// Format `v2`: `v2;<kind>;<dominant>;<accent>|<accent>|...`
///
/// - `kind`: `c` (coloured record), `l` (white) or `k` (black). The record itself is not stored: it is pressed again from
///   the dominant colour, so a change of the house press needs no new reading of the covers.
/// - a colour: `L,C,H` as integers in units of 1e-4 (hue in radians); `-` for an absent dominant.
/// - at most `maximumAccents` accents; zero accents is an empty last field.
///
/// `v1` (builds up to 67) was `v1;<p|k>;<dominant>;<disc>;<accents>`, with other rules for white covers: it is still read, as
/// an outdated palette (`PressingPalette.isOutdated`), and never written.
/// Decoding is strict: an unknown version, an unknown kind, a wrong field count or a number that is not a plain
/// integer in range gives nil, never a trap.
public enum PaletteCodec {
    public static let version: String = "v2"
    static let oldVersion: String = "v1"
    public static let maximumAccents: Int = 8
    /// Numbers are stored in units of 1 / `scale`.
    static let scale: Double = 10_000
    /// Largest accepted stored magnitude (value 100.0): rejects junk without limiting any real colour.
    static let limit: Int = 1_000_000

    public static func encode(_ palette: PressingPalette) -> String {
        let kind: String
        var dominant: OKLCH? = palette.dominant
        switch palette.record.kind {
        case .colour:
            kind = "c"
            // Pressed again, a body of the house gives itself.
            if dominant == nil { dominant = palette.record.body }
        case .latte: kind = "l"
        case .black: kind = "k"
        }
        let colour: String = dominant.map { (value: OKLCH) -> String in PaletteCodec.encode(color: value) } ?? "-"
        let accents: [String] = palette.accents.prefix(maximumAccents).map { PaletteCodec.encode(color: $0) }
        return [version, kind, colour, accents.joined(separator: "|")].joined(separator: ";")
    }

    public static func decode(_ text: String) -> PressingPalette? {
        let fields: [Substring] = text.split(separator: ";", maxSplits: 8, omittingEmptySubsequences: false)
        guard let first: Substring = fields.first else { return nil }
        if first == Substring(oldVersion) { return decodeOld(fields) }
        guard first == Substring(version), fields.count == 4, let stored: Dominant = dominant(fields[2]),
              let accents: [OKLCH] = colors(fields[3])
        else { return nil }
        let record: RecordPress
        switch fields[1] {
        case "c":
            guard let cover: OKLCH = stored.color else { return nil }
            record = HousePress.press(cover: cover)
        case "l": record = HousePress.latte
        case "k": record = stored.color == nil ? HousePress.press(cover: nil) : HousePress.black
        default: return nil
        }
        return PressingPalette(record: record, dominant: stored.color, accents: accents)
    }

    /// The disc colour of `v1` is dropped (darker than the house presses now), its dominant is pressed.
    private static func decodeOld(_ fields: [Substring]) -> PressingPalette? {
        guard fields.count == 5, fields[1] == "p" || fields[1] == "k", let stored: Dominant = dominant(fields[2]),
              let disc: OKLCH = decode(color: fields[3]), let accents: [OKLCH] = colors(fields[4])
        else { return nil }
        var cover: OKLCH? = stored.color
        if cover == nil && fields[1] == "p" { cover = disc }
        let record: RecordPress = HousePress.press(cover: cover)
        return PressingPalette(
            record: record, dominant: stored.color, accents: record.kind == .colour ? accents : [], isOutdated: true)
    }

    // MARK: Fields

    /// A valid dominant field; `color` nil = absent (`-`).
    private struct Dominant {
        let color: OKLCH?
    }

    private static func dominant(_ text: Substring) -> Dominant? {
        if text == "-" { return Dominant(color: nil) }
        guard let color: OKLCH = decode(color: text) else { return nil }
        return Dominant(color: color)
    }

    private static func colors(_ text: Substring) -> [OKLCH]? {
        if text.isEmpty { return [] }
        let parts: [Substring] = text.split(separator: "|", maxSplits: maximumAccents, omittingEmptySubsequences: false)
        if parts.count > maximumAccents { return nil }
        var result: [OKLCH] = []
        for part: Substring in parts {
            guard let color: OKLCH = decode(color: part) else { return nil }
            result.append(color)
        }
        return result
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

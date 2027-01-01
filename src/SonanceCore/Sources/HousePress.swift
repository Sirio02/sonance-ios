// The house press (ADR 0061 #6-#7, docs/DESIGN.md "Colour"): the cover gives the hue, the house gives lightness and
// chroma, so every record sits beside cream and ink. White and black covers stay white and black. Pure.

/// The record pressed for a cover: its body and the accent the app takes while it is on the disc.
public struct RecordPress: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case colour, latte, black
    }

    public var kind: Kind
    public var body: OKLCH
    /// AA (4.5:1) on Notte's background and surface.
    public var accent: OKLCH
    /// Grooves, patina and run-out are drawn darker than the body instead of lighter.
    public var isLight: Bool

    public init(kind: Kind, body: OKLCH, accent: OKLCH, isLight: Bool) {
        self.kind = kind
        self.body = body
        self.accent = accent
        self.isLight = isLight
    }
}

public enum HousePress {
    /// A cover lighter than this with less chroma than this is white.
    public static let whiteLightness: Double = 0.86
    public static let whiteChroma: Double = 0.05
    /// A cover darker than this, or with less chroma than this, is black.
    public static let blackLightness: Double = 0.22
    public static let blackChroma: Double = 0.015

    public static let bodyLightness: ClosedRange<Double> = 0.40...0.54
    public static let bodyChroma: ClosedRange<Double> = 0.035...0.085
    public static let accentLightness: Double = 0.79
    public static let accentMaximumChroma: Double = 0.058

    public static let latteBody = OKLCH(l: 0.909, c: 0.025, degrees: 83)
    public static let latteAccent = OKLCH(l: 0.93, c: 0.020, degrees: 80)
    public static let blackBody = OKLCH(l: 0.214, c: 0.010, degrees: 53)
    public static let blackAccent = OKLCH(l: 0.853, c: 0.030, degrees: 81)

    /// The "now" circle on a light record, where the accent would not show.
    public static let nowOnLight = OKLCH(l: 0.42, c: 0.029, degrees: 59)

    /// The record of a white cover.
    public static let latte = RecordPress(kind: .latte, body: latteBody, accent: latteAccent, isLight: true)
    /// The record of a black cover, or of one without colour.
    public static let black = RecordPress(kind: .black, body: blackBody, accent: blackAccent, isLight: false)

    /// The record for a cover of dominant colour `cover`; nil (no cover, nothing playing): black, accent at rest.
    public static func press(cover: OKLCH?) -> RecordPress {
        guard let cover else {
            return RecordPress(kind: .black, body: blackBody, accent: Themes.notte.accent, isLight: false)
        }
        if cover.l > whiteLightness && cover.c < whiteChroma {
            return RecordPress(kind: .latte, body: latteBody, accent: latteAccent, isLight: true)
        }
        if cover.l < blackLightness || cover.c < blackChroma {
            return RecordPress(kind: .black, body: blackBody, accent: blackAccent, isLight: false)
        }
        let lightness: Double = CoreMath.clamp(cover.l, bodyLightness.lowerBound, bodyLightness.upperBound)
        let chroma: Double = CoreMath.clamp(cover.c, bodyChroma.lowerBound, bodyChroma.upperBound)
        let body: OKLCH = ColorSpaces.gamutMapped(OKLCH(l: lightness, c: chroma, h: cover.h))
        let tint: OKLCH = ColorSpaces.gamutMapped(
            OKLCH(l: accentLightness, c: min(chroma, accentMaximumChroma), h: cover.h))
        let accent: OKLCH = Contrast.lifted(
            tint, against: [Themes.notte.background, Themes.notte.surface], minimum: Contrast.textMinimum)
        return RecordPress(kind: .colour, body: body, accent: accent, isLight: false)
    }
}

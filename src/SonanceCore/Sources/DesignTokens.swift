// Design tokens of the brand and the theme (SPEC 4.2, ADR 0024, 0061, docs/DESIGN.md). Pure, no
// Foundation: colours are OKLCH, converted to sRGB here, so Linux tests check every contrast (WCAG 2).

extension OKLCH {
    /// OKLCH with the hue in degrees, as `docs/DESIGN.md` writes it.
    public init(l: Double, c: Double, degrees: Double) {
        self.init(l: l, c: c, h: CoreMath.wrapPositive(degrees * Double.pi / 180))
    }

    /// Gamma-encoded sRGB, gamut-mapped first (same lightness and hue, chroma reduced).
    public var srgb: SRGBColor { ColorSpaces.srgb(ColorSpaces.lab(ColorSpaces.gamutMapped(self))) }
}

extension SRGBColor {
    /// `#RRGGBB`, upper case, for SVG sources and docs.
    public var hex: String {
        let digits = Array("0123456789ABCDEF")
        var out = "#"
        for value in [red, green, blue] {
            let byte = Int((CoreMath.clamp(value, 0, 1) * 255).rounded())
            out.append(digits[byte / 16])
            out.append(digits[byte % 16])
        }
        return out
    }
}

/// The brand palette (ADR 0024: contemporary living room).
public enum BrandColor {
    public static let espresso = OKLCH(l: 0.26, c: 0.016, degrees: 50)
    public static let ink = OKLCH(l: 0.19, c: 0.012, degrees: 50)
    public static let cream = OKLCH(l: 0.93, c: 0.020, degrees: 80)
    public static let terracotta = OKLCH(l: 0.60, c: 0.13, degrees: 42)
}

/// Colour roles of one theme. Every text role meets WCAG AA (4.5:1) on `background` and `surface`.
public struct ThemePalette: Sendable, Equatable {
    public var background: OKLCH
    public var surface: OKLCH
    public var textPrimary: OKLCH
    public var textSecondary: OKLCH
    /// Buttons, progress, selection, links. Text-safe on `background`.
    public var accent: OKLCH
    /// Text and glyphs on an `accent` fill.
    public var onAccent: OKLCH
    public var separator: OKLCH
    public var isDark: Bool

    public init(background: OKLCH, surface: OKLCH, textPrimary: OKLCH, textSecondary: OKLCH, accent: OKLCH,
                onAccent: OKLCH, separator: OKLCH, isDark: Bool) {
        self.background = background
        self.surface = surface
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.onAccent = onAccent
        self.separator = separator
        self.isDark = isDark
    }
}

public enum Themes {
    /// The app's one theme: warm dark, with the accent at rest.
    public static let notte = ThemePalette(
        background: BrandColor.ink,
        surface: OKLCH(l: 0.24, c: 0.014, degrees: 50),
        textPrimary: OKLCH(l: 0.93, c: 0.020, degrees: 80),
        textSecondary: OKLCH(l: 0.75, c: 0.022, degrees: 70),
        accent: OKLCH(l: 0.70, c: 0.12, degrees: 45),
        onAccent: BrandColor.ink,
        separator: OKLCH(l: 0.32, c: 0.014, degrees: 50),
        isDark: true)

    /// Notte with the accent of the record on the disc (ADR 0061 #6), lifted to AA on background and surface.
    /// `onAccent` stays ink. An accent darker than the surface is first brought just above it.
    public static func record(accent: OKLCH) -> ThemePalette {
        var palette: ThemePalette = notte
        let start: OKLCH = ColorSpaces.gamutMapped(
            OKLCH(l: max(accent.l, palette.surface.l + 0.01), c: accent.c, h: accent.h))
        palette.accent = Contrast.lifted(
            start, against: [palette.background, palette.surface], minimum: Contrast.textMinimum)
        return palette
    }
}

/// WCAG 2 contrast on gamma-encoded sRGB.
public enum Contrast {
    /// AA for body text.
    public static let textMinimum = 4.5

    public static func relativeLuminance(_ color: SRGBColor) -> Double {
        0.2126 * ColorSpaces.linear(fromSRGB: color.red)
            + 0.7152 * ColorSpaces.linear(fromSRGB: color.green)
            + 0.0722 * ColorSpaces.linear(fromSRGB: color.blue)
    }

    public static func ratio(_ first: OKLCH, _ second: OKLCH) -> Double {
        let a = relativeLuminance(first.srgb)
        let b = relativeLuminance(second.srgb)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `color` made lighter in steps of 0.01 (hue and original chroma kept, then gamut-mapped) until it reaches
    /// `minimum` against every background. Dark themes only: every background must be darker than `color`.
    /// Stops at lightness 0.98; the caller's tests prove the minimum is reached (sweep of the accents).
    public static func lifted(_ color: OKLCH, against backgrounds: [OKLCH], minimum: Double) -> OKLCH {
        assert(backgrounds.allSatisfy { $0.l < color.l }, "lifted() only works on dark backgrounds")
        var lightness = color.l
        var result = color
        while lightness < 0.98, backgrounds.contains(where: { ratio(result, $0) < minimum }) {
            lightness = min(lightness + 0.01, 0.98)
            result = ColorSpaces.gamutMapped(OKLCH(l: lightness, c: color.c, h: color.h))
        }
        return result
    }
}

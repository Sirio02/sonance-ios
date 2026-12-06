// Design tokens of the brand and the four themes (SPEC 4.2, ADR 0024-0026, docs/DESIGN.md). Pure, no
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
    public static let cream = OKLCH(l: 0.945, c: 0.018, degrees: 80)
    public static let terracotta = OKLCH(l: 0.60, c: 0.13, degrees: 42)
    public static let amber = OKLCH(l: 0.76, c: 0.11, degrees: 70)
}

/// The four themes. Display names are UI strings and live in the app's localizations.
public enum ThemeName: String, CaseIterable, Sendable {
    case notte, crema, aura, carbone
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
    /// Warm dark, the default.
    public static let notte = ThemePalette(
        background: BrandColor.ink,
        surface: OKLCH(l: 0.24, c: 0.014, degrees: 50),
        textPrimary: OKLCH(l: 0.93, c: 0.020, degrees: 80),
        textSecondary: OKLCH(l: 0.75, c: 0.022, degrees: 70),
        accent: OKLCH(l: 0.70, c: 0.12, degrees: 45),
        onAccent: BrandColor.ink,
        separator: OKLCH(l: 0.32, c: 0.014, degrees: 50),
        isDark: true)

    /// Warm light.
    public static let crema = ThemePalette(
        background: BrandColor.cream,
        surface: OKLCH(l: 0.975, c: 0.010, degrees: 80),
        textPrimary: BrandColor.espresso,
        textSecondary: OKLCH(l: 0.46, c: 0.022, degrees: 50),
        accent: OKLCH(l: 0.53, c: 0.13, degrees: 40),
        onAccent: OKLCH(l: 0.975, c: 0.010, degrees: 80),
        separator: OKLCH(l: 0.87, c: 0.018, degrees: 75),
        isDark: false)

    /// Neutral true black (OLED), terracotta accent.
    public static let carbone = ThemePalette(
        background: OKLCH(l: 0, c: 0, h: 0),
        surface: OKLCH(l: 0.18, c: 0, h: 0),
        textPrimary: OKLCH(l: 0.95, c: 0, h: 0),
        textSecondary: OKLCH(l: 0.74, c: 0, h: 0),
        accent: OKLCH(l: 0.70, c: 0.12, degrees: 45),
        onAccent: OKLCH(l: 0, c: 0, h: 0),
        separator: OKLCH(l: 0.28, c: 0, h: 0),
        isDark: true)

    /// The palette of `name`; Aura needs the pressing of the track on the disc.
    public static func palette(_ name: ThemeName, pressing: PressingPalette?) -> ThemePalette {
        switch name {
        case .notte: return notte
        case .crema: return crema
        case .carbone: return carbone
        case .aura: return pressing.map(aura) ?? notte
        }
    }

    /// Aura: a dark theme tinted with the cover's hue (SPEC 4.2). A cover without colour gives Notte.
    /// Lightness is fixed per role and chroma capped, so contrast does not depend on the cover; the accent
    /// and the secondary text are then lifted until they reach AA.
    public static func aura(_ pressing: PressingPalette) -> ThemePalette {
        guard pressing.kind == .pressing, let dominant = pressing.dominant else { return notte }
        let hue = dominant.h
        let tint = min(dominant.c, 0.05)
        let background = ColorSpaces.gamutMapped(OKLCH(l: 0.21, c: tint, h: hue))
        let surface = ColorSpaces.gamutMapped(OKLCH(l: 0.26, c: min(dominant.c, 0.055), h: hue))
        let source = pressing.accents.max { $0.c < $1.c } ?? BrandColor.terracotta
        let accent = Contrast.lifted(
            ColorSpaces.gamutMapped(OKLCH(l: CoreMath.clamp(source.l, 0.72, 0.86), c: min(source.c, 0.12),
                                          h: source.h)),
            against: [background, surface], minimum: Contrast.textMinimum)
        return ThemePalette(
            background: background,
            surface: surface,
            textPrimary: ColorSpaces.gamutMapped(OKLCH(l: 0.94, c: 0.02, h: hue)),
            textSecondary: Contrast.lifted(ColorSpaces.gamutMapped(OKLCH(l: 0.78, c: 0.03, h: hue)),
                                           against: [background, surface], minimum: Contrast.textMinimum),
            accent: accent,
            onAccent: background,
            separator: ColorSpaces.gamutMapped(OKLCH(l: 0.34, c: tint, h: hue)),
            isDark: true)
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
    /// Stops at lightness 0.98; the caller's tests prove the minimum is reached (Aura sweep).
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

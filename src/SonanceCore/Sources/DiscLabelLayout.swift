// The typographic disc label (I-09, ADR 0024): geometry of text set on a circle and the label colours
// harmonised with the pressing. Pure: the app measures glyphs with Core Text and draws them where this file
// says (`DiscSkin`). Coordinates are y-down (the bitmap context of the disc texture), relative to the centre.

/// Where one glyph goes on the label ring.
public struct ArcGlyphPlacement: Equatable, Sendable {
    /// Glyph origin (left end of its baseline), relative to the disc centre, y-down.
    public var originX: Double
    public var originY: Double
    /// Clockwise rotation of the glyph about its origin, radians (0 = upright).
    public var rotation: Double

    public init(originX: Double, originY: Double, rotation: Double) {
        self.originX = originX
        self.originY = originY
        self.rotation = rotation
    }
}

public enum ArcText {
    /// Which half of the ring a line runs on. Both read left to right with glyphs upright to a viewer
    /// holding the disc label at the top: `.top` runs clockwise with ascenders outward, `.bottom` runs
    /// counter-clockwise with ascenders toward the centre (as on a printed record label).
    public enum Side: Sendable {
        case top, bottom
    }

    /// One glyph of a laid-out line: its x offset in the line and its advance (points or pixels, the same
    /// unit as the radius). Kerning and tracking are already in the offsets.
    public struct Glyph: Equatable, Sendable {
        public var x: Double
        public var advance: Double

        public init(x: Double, advance: Double) {
            self.x = x
            self.advance = advance
        }
    }

    /// Angle covered by a line `width` long on a circle of `radius` (radians; 0 for a degenerate radius).
    public static func sweep(width: Double, radius: Double) -> Double {
        guard radius > 0, width.isFinite, width > 0 else { return 0 }
        return width / radius
    }

    /// Arc length available for a line that may cover at most `maximumSweep` radians at `radius`: the width
    /// to which the app truncates the line before placing it.
    public static func availableWidth(radius: Double, maximumSweep: Double) -> Double {
        guard radius > 0, maximumSweep > 0 else { return 0 }
        return radius * min(maximumSweep, 2 * Double.pi)
    }

    /// Places the glyphs of a line `lineWidth` wide, centred on the top (12 o'clock) or bottom (6 o'clock)
    /// of the circle turned clockwise by `centerAngle` radians, with each glyph's baseline centre on the circle
    /// of `baselineRadius` and the baseline tangent to it. Non-finite input gives no glyphs.
    public static func place(_ glyphs: [Glyph], lineWidth: Double, baselineRadius: Double,
                             side: Side, centerAngle: Double = 0) -> [ArcGlyphPlacement] {
        guard baselineRadius > 0, baselineRadius.isFinite, lineWidth.isFinite, centerAngle.isFinite else { return [] }
        var placements: [ArcGlyphPlacement] = []
        placements.reserveCapacity(glyphs.count)
        for glyph in glyphs {
            guard glyph.x.isFinite, glyph.advance.isFinite else { return [] }
            // Signed arc distance of the glyph centre from the middle of the line.
            let s = glyph.x + glyph.advance / 2 - lineWidth / 2
            // Angle of the glyph centre, clockwise from 12 o'clock.
            let theta = centerAngle + (side == .top ? s / baselineRadius : Double.pi - s / baselineRadius)
            // Point on the circle (y-down): direction (sin, -cos).
            let px = baselineRadius * CoreMath.sine(theta)
            let py = -baselineRadius * CoreMath.cosine(theta)
            // Upright rotation and the reading direction along the baseline.
            let rotation = side == .top ? theta : theta - Double.pi  // includes `centerAngle`
            let tx = CoreMath.cosine(rotation)
            let ty = CoreMath.sine(rotation)
            placements.append(ArcGlyphPlacement(
                originX: px - glyph.advance / 2 * tx, originY: py - glyph.advance / 2 * ty, rotation: rotation))
        }
        return placements
    }
}

/// Colours of the label ring (I-09): a light band harmonised with the pressing and dark text on it.
/// Decorative (hidden from VoiceOver), but still held to AA so it reads as print, not as noise.
public struct DiscLabelColors: Equatable, Sendable {
    /// The band behind the curved text.
    public var ring: OKLCH
    /// Title, artist and the "Lato A" line.
    public var text: OKLCH
    /// Thin rule between the cover and the band, and around the band.
    public var rule: OKLCH

    public init(ring: OKLCH, text: OKLCH, rule: OKLCH) {
        self.ring = ring
        self.text = text
        self.rule = rule
    }

    /// Text on the ring reaches at least this contrast (WCAG AA).
    public static let minimumContrast = Contrast.textMinimum

    /// The label of `pressing`: the hue of its most coloured accent, light band, dark text. Classic black
    /// (no cover or no colour) gets the brand label: cream band, espresso text.
    public static func make(for pressing: PressingPalette) -> DiscLabelColors {
        guard pressing.kind == .pressing,
              let source = pressing.accents.max(by: { $0.c < $1.c }) ?? pressing.dominant,
              source.c >= 0.02
        else { return brand }
        let hue = source.h
        let ring = ColorSpaces.gamutMapped(OKLCH(l: 0.89, c: min(source.c, 0.06), h: hue))
        var text = ColorSpaces.gamutMapped(OKLCH(l: 0.30, c: min(source.c, 0.06), h: hue))
        // Darken until AA (a strongly coloured band can lose contrast); stops at near black.
        var lightness = text.l
        while Contrast.ratio(text, ring) < minimumContrast, lightness > 0.05 {
            lightness -= 0.02
            text = ColorSpaces.gamutMapped(OKLCH(l: lightness, c: text.c, h: hue))
        }
        let rule = ColorSpaces.gamutMapped(OKLCH(l: 0.62, c: min(source.c, 0.10), h: hue))
        return DiscLabelColors(ring: ring, text: text, rule: rule)
    }

    /// The brand label: cream band, espresso text, terracotta rule.
    public static let brand = DiscLabelColors(
        ring: BrandColor.cream, text: BrandColor.espresso, rule: BrandColor.terracotta)
}

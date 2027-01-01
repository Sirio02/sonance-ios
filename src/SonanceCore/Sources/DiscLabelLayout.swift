// The typographic disc label (I-09, ADR 0024, 0061 #8): geometry of text set on a circle, the label's proportions and
// its colours, harmonised with the pressing. Pure: the app measures glyphs with Core Text and draws them where this file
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

    /// The scale a line `width` long is set at to fit `available`: 1 when it fits; a little under `available / width`
    /// when a shrink down to `minimum` is enough; 1 again when not even that (truncated at full size).
    public static func fitScale(width: Double, available: Double, minimum: Double) -> Double {
        guard width > available, available > 0, width.isFinite else { return 1 }
        let scale = available / width * 0.995  // rounding in the font's metrics must not bring the ellipsis back
        return scale >= minimum ? scale : 1
    }

    /// Places the glyphs of a line `lineWidth` wide, centred on the top (12 o'clock) or bottom (6 o'clock)
    /// of the circle, with each glyph's baseline centre on the circle of `baselineRadius` and the baseline tangent to it. Non-finite input gives no glyphs.
    public static func place(_ glyphs: [Glyph], lineWidth: Double, baselineRadius: Double,
                             side: Side) -> [ArcGlyphPlacement] {
        guard baselineRadius > 0, baselineRadius.isFinite, lineWidth.isFinite else { return [] }
        var placements: [ArcGlyphPlacement] = []
        placements.reserveCapacity(glyphs.count)
        for glyph in glyphs {
            guard glyph.x.isFinite, glyph.advance.isFinite else { return [] }
            // Signed arc distance of the glyph centre from the middle of the line.
            let s = glyph.x + glyph.advance / 2 - lineWidth / 2
            // Angle of the glyph centre, clockwise from 12 o'clock.
            let theta = side == .top ? s / baselineRadius : Double.pi - s / baselineRadius
            // Point on the circle (y-down): direction (sin, -cos).
            let px = baselineRadius * CoreMath.sine(theta)
            let py = -baselineRadius * CoreMath.cosine(theta)
            // Upright rotation and the reading direction along the baseline.
            let rotation = side == .top ? theta : theta - Double.pi
            let tx = CoreMath.cosine(rotation)
            let ty = CoreMath.sine(rotation)
            placements.append(ArcGlyphPlacement(
                originX: px - glyph.advance / 2 * tx, originY: py - glyph.advance / 2 * ty, rotation: rotation))
        }
        return placements
    }
}

/// Proportions of the label (ADR 0061 #8, docs/DESIGN.md "The disc"): fractions of its radius unless said otherwise.
public enum DiscLabelLayout {
    /// The cover, or the mark, at the centre.
    public static let coverRadius: Double = 0.42
    public static let titleSize: Double = 0.21
    public static let artistSize: Double = 0.15
    /// Between the capitals of the artist, fraction of their size.
    public static let artistTracking: Double = 0.18
    /// Baselines: the title's letters point outward from here, the artist's inward.
    public static let titleBaseline: Double = 0.64
    public static let artistBaseline: Double = 0.812
    /// Neither line covers more than this, radians.
    public static let maximumSweep: Double = 150 * Double.pi / 180
    /// The motto of the brand label, on a straight line under the mark: a joined script breaks on an arc. Size of the script,
    /// and its baseline under the centre.
    public static let mottoSize: Double = 0.32
    public static let mottoBaseline: Double = 0.71
    /// The edge, cut by hand (`HandLine.blob`).
    public static let edgePhase: Double = 0.4
    public static let edgeRough: Double = 0.5

    /// The edge of a label of `radius` around the origin.
    public static func edge(radius: Double) -> [HandPoint] {
        HandLine.blob(center: HandPoint(x: 0, y: 0), radius: radius, phase: edgePhase, rough: edgeRough)
    }
}

/// Colours of the label (I-09): a light one harmonised with the pressing and dark text on it; a terracotta one with cream
/// text on a light record. Decorative (hidden from VoiceOver), but still held to AA so it reads as print, not as noise.
public struct DiscLabelColors: Equatable, Sendable {
    /// The paper of the label, behind the curved text.
    public var ring: OKLCH
    /// Title and artist.
    public var text: OKLCH

    public init(ring: OKLCH, text: OKLCH) {
        self.ring = ring
        self.text = text
    }

    /// Text on the label reaches at least this contrast (WCAG AA).
    public static let minimumContrast = Contrast.textMinimum

    /// The label of `pressing`. A white record: `light`. A coloured one: the hue of its most coloured accent. A black
    /// one (or no usable colour): `brand`.
    public static func make(for pressing: PressingPalette) -> DiscLabelColors {
        if pressing.record.isLight { return light }
        guard pressing.kind == .pressing,
              let source = pressing.accents.max(by: { $0.c < $1.c }) ?? pressing.dominant,
              source.c >= 0.02
        else { return brand }
        let hue = source.h
        let ring = ColorSpaces.gamutMapped(OKLCH(l: 0.89, c: min(source.c, 0.06), h: hue))
        let text = darkened(OKLCH(l: 0.30, c: min(source.c, 0.06), h: hue), against: ring)
        return DiscLabelColors(ring: ring, text: text)
    }

    /// The brand label: cream paper, espresso text.
    public static let brand = DiscLabelColors(ring: BrandColor.cream, text: BrandColor.espresso)

    /// The label of a white record: the brand's terracotta, as dark as cream text needs it.
    public static let light = DiscLabelColors(
        ring: darkened(BrandColor.terracotta, against: BrandColor.cream), text: BrandColor.cream)

    // MARK: The mark at the centre of a label without a cover (ADR 0061 #2)

    private var isDark: Bool { ring.l < text.l }

    public var markGroove: OKLCH { isDark ? BrandColor.cream : BrandColor.ink }
    /// Ring and dot: terracotta on paper; on a terracotta label it would not show.
    public var markRing: OKLCH { isDark ? BrandColor.cream : DiscLabelColors.light.ring }

    /// `color` in steps of 0.01 of lightness until it reads on, or under, `other`; stops near black.
    private static func darkened(_ color: OKLCH, against other: OKLCH) -> OKLCH {
        var result: OKLCH = ColorSpaces.gamutMapped(color)
        var lightness: Double = color.l
        while Contrast.ratio(result, other) < minimumContrast, lightness > 0.05 {
            lightness -= 0.01
            result = ColorSpaces.gamutMapped(OKLCH(l: lightness, c: color.c, h: color.h))
        }
        return result
    }
}

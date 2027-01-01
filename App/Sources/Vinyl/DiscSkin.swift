import CoreGraphics
import CoreText
import Foundation
import SonanceCore

/// What a disc label says (I-09, ADR 0061 #8): title and artist, nothing else. Decorative: the readable title and
/// VoiceOver stay in the player.
struct DiscLabelText: Equatable, Sendable {
    var title: String
    var artist: String
    /// The second line is the motto, not a name: in Sacramento, straight under the mark.
    var isMotto: Bool = false

    /// The brand label (no track): wordmark and motto, the same in every language (user decision 12-16, ADR 0037).
    static let brand = DiscLabelText(title: "Sonance", artist: "Let it spin.", isMotto: true)
}

/// One texture request (ADR 0012 `DiscSkin`): everything a skin needs, computed on the main actor and
/// read off it.
///
/// `@unchecked Sendable`: `cover` is a `CGImage`, immutable once created and safe to share between threads,
/// but whether the iOS 26 SDK marks it `Sendable` is not verified (same reasoning as `RenderedArtwork`).
struct DiscSkinRequest: @unchecked Sendable {
    var pixels: Int
    var palette: PressingPalette
    /// The cover (drawn aspect-fill in the centre circle); `nil` = brand mark at the centre.
    var cover: CGImage?
    var label: DiscLabelText
    var seed: UInt64
    /// The marks of the listens (I-05), under the label; nil = a clean disc.
    var patina: DiscPatina? = nil
    /// The volume of the track wound on the disc (I-01); nil = the same grooves for every track.
    var groove: GrooveShape? = nil
}

/// Texture provider for `DiscModel` (ADR 0012): draws the whole disc ONCE per pressing and size; the GPU only
/// rotates it. Implementations are pure Core Graphics / Core Text and run off the main thread. Later skins
/// (waveform grooves, Era) conform to the same protocol.
protocol DiscSkin: Sendable {
    /// Part of the texture cache key.
    var identifier: String { get }
    func render(_ request: DiscSkinRequest) -> CGImage?
}

/// The skin of the app: procedural pressing (`DiscArtwork`) + typographic label (I-09).
struct StandardDiscSkin: DiscSkin {
    let identifier = "standard-v3"

    func render(_ request: DiscSkinRequest) -> CGImage? {
        DiscArtwork.discImage(
            pixels: request.pixels, palette: request.palette, seed: request.seed, patina: request.patina,
            groove: request.groove
        ) { cg, center, labelRadius in
            DiscLabelRenderer.draw(in: cg, center: center, radius: labelRadius, cover: request.cover,
                                   colors: DiscLabelColors.make(for: request.palette), text: request.label)
        }
    }
}

/// The I-09 label, version 2 (ADR 0061 #8): the cover (or the mark) at the centre of a label whose edge is cut by hand, the
/// title on the top arc and the artist on the bottom one, in Fraunces; the brand label has the motto in place of the artist,
/// straight and in Sacramento. Proportions: `DiscLabelLayout`, fractions of the label radius, so the same drawing works at
/// every texture size. Context: y-down (see `DiscArtwork.discImage`).
enum DiscLabelRenderer {
    /// Cover radius, fraction of the label radius.
    static let coverFraction: CGFloat = CGFloat(DiscLabelLayout.coverRadius)
    /// Sizes the two lines are seen at on the player's disc, points: Fraunces' optical sizes (the texture is in pixels, about
    /// three times as large).
    private static let seenTitleSize: CGFloat = 12
    private static let seenArtistSize: CGFloat = 9
    /// A title or artist a little too long is set smaller, down to this, before being cut with an ellipsis.
    private static let minimumTextScale: Double = 0.9
    /// Half the width of the mark on its own grid, the first turn of the groove included.
    private static let markReach: CGFloat = 460

    static func draw(in cg: CGContext, center: CGPoint, radius: CGFloat, cover: CGImage?,
                     colors: DiscLabelColors, text: DiscLabelText) {
        let coverRadius: CGFloat = radius * coverFraction
        cg.setFillColor(.token(colors.ring))
        cg.addPath(CGPath.handOutline([DiscLabelLayout.edge(radius: Double(radius))], scale: 1, offset: center))
        cg.fillPath()
        if let cover {
            cg.saveGState()
            cg.addEllipse(in: circle(center, coverRadius))
            cg.clip()
            // Aspect fill: a cover that is not square is cropped by the circle, never stretched.
            let side = 2 * coverRadius
            let width = CGFloat(max(cover.width, 1))
            let height = CGFloat(max(cover.height, 1))
            let scale = max(side / width, side / height)
            let rect = CGRect(x: center.x - width * scale / 2, y: center.y - height * scale / 2,
                              width: width * scale, height: height * scale)
            // The context is y-down: flip locally so the image is drawn upright.
            cg.translateBy(x: 0, y: rect.minY + rect.maxY)
            cg.scaleBy(x: 1, y: -1)
            cg.interpolationQuality = .high
            cg.draw(cover, in: rect)
            cg.restoreGState()
            // A hairline: the cover may have the colour of the label.
            cg.setStrokeColor(.token(BrandColor.ink, alpha: 0.25))
            cg.setLineWidth(max(0.5, radius * 0.018))
            cg.strokeEllipse(in: circle(center, coverRadius))
        } else {
            drawBrandMark(in: cg, center: center, radius: coverRadius,
                          groove: CGColor.token(colors.markGroove), ring: CGColor.token(colors.markRing))
        }

        // Ascenders outward on top, inward at the bottom.
        let ink: CGColor = CGColor.token(colors.text)
        drawLine(text.title, size: radius * CGFloat(DiscLabelLayout.titleSize), tracking: 0, seenSize: seenTitleSize,
                 baselineRadius: radius * CGFloat(DiscLabelLayout.titleBaseline), side: .top, in: cg, center: center,
                 color: ink)
        if text.isMotto {
            drawMotto(text.artist, in: cg, center: center, radius: radius, color: ink)
        } else {
            drawLine(text.artist.uppercased(), size: radius * CGFloat(DiscLabelLayout.artistSize),
                     tracking: CGFloat(DiscLabelLayout.artistTracking), seenSize: seenArtistSize,
                     baselineRadius: radius * CGFloat(DiscLabelLayout.artistBaseline), side: .bottom, in: cg, center: center,
                     color: ink)
        }
    }

    /// The motto on a straight line under the mark, centred. Without tracking: the letters of the script are joined.
    private static func drawMotto(_ text: String, in cg: CGContext, center: CGPoint, radius: CGFloat, color: CGColor) {
        let font: CTFont = BrandFont.scriptFont(size: radius * CGFloat(DiscLabelLayout.mottoSize))
        let laid: CTLine = line(text, font: font, color: color, tracking: 0)
        let width: CGFloat = CGFloat(CTLineGetTypographicBounds(laid, nil, nil, nil))
        cg.saveGState()
        cg.translateBy(x: center.x - width / 2, y: center.y + radius * CGFloat(DiscLabelLayout.mottoBaseline))
        // Glyphs are drawn y-up: flip in the y-down context; the origin is the start of the baseline.
        cg.scaleBy(x: 1, y: -1)
        cg.textMatrix = .identity
        cg.textPosition = .zero
        CTLineDraw(laid, cg)
        cg.restoreGState()
    }

    /// The mark "Solco e anello" (ADR 0061 #2), its groove as wide as `radius`; without `ring` the groove alone. The spindle
    /// hole goes through its dot. The context is y-down.
    static func drawBrandMark(in cg: CGContext, center: CGPoint, radius: CGFloat, groove: CGColor, ring: CGColor?) {
        let scale: CGFloat = radius / markReach
        cg.saveGState()
        cg.translateBy(x: center.x - CGFloat(BrandMarkGeometry.center.x) * scale,
                       y: center.y - CGFloat(BrandMarkGeometry.center.y) * scale)
        cg.setFillColor(groove)
        cg.addPath(CGPath.handOutline(BrandMarkGeometry.grooveOutline(), scale: scale))
        cg.fillPath()
        if let ring {
            cg.setFillColor(ring)
            cg.addPath(CGPath.handOutline(BrandMarkGeometry.ringOutline() + [BrandMarkGeometry.dot], scale: scale))
            cg.fillPath()
        }
        cg.restoreGState()
    }

    /// One line of the label on its arc, set a little smaller when that is all it takes to show it whole. `tracking`: fraction
    /// of the size.
    private static func drawLine(_ text: String, size: CGFloat, tracking: CGFloat, seenSize: CGFloat,
                                 baselineRadius: CGFloat, side: ArcText.Side, in cg: CGContext, center: CGPoint,
                                 color: CGColor) {
        guard !text.isEmpty else { return }
        var font: CTFont = BrandFont.ctFont(size: size, weight: 600, opticalSize: seenSize)
        var spacing: CGFloat = size * tracking
        var laid: CTLine = line(text, font: font, color: color, tracking: spacing)
        let width: Double = CTLineGetTypographicBounds(laid, nil, nil, nil) - Double(spacing)
        let available: Double = ArcText.availableWidth(
            radius: Double(baselineRadius), maximumSweep: DiscLabelLayout.maximumSweep)
        let scale: CGFloat = CGFloat(ArcText.fitScale(width: width, available: available, minimum: minimumTextScale))
        if scale < 1 {
            font = BrandFont.ctFont(size: size * scale, weight: 600, opticalSize: seenSize)
            spacing *= scale
            laid = line(text, font: font, color: color, tracking: spacing)
        }
        drawArc(laid, in: cg, center: center, baselineRadius: baselineRadius, side: side, token: color, font: font,
                tracking: spacing, available: available)
    }

    private static func line(_ text: String, font: CTFont, color: CGColor, tracking: CGFloat) -> CTLine {
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color,
        ]
        // Not given, the font's own kerning is used; zero would switch it off.
        if tracking > 0 {
            attributes[NSAttributedString.Key(rawValue: kCTKernAttributeName as String)] = NSNumber(value: Double(tracking))
        }
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
    }

    /// Cuts `line` to `available` (ellipsis at the end) and draws each glyph where `ArcText` places it.
    private static func drawArc(_ line: CTLine, in cg: CGContext, center: CGPoint, baselineRadius: CGFloat,
                                side: ArcText.Side, token: CGColor, font: CTFont, tracking: CGFloat,
                                available: Double) {
        var fitted = line
        // Tracking (kern) follows every glyph, the last one too: not part of the visible width.
        var trailing = Double(tracking)
        if CTLineGetTypographicBounds(line, nil, nil, nil) - trailing > available {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
                NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): token,
            ]) as CFAttributedString)
            guard let truncated = CTLineCreateTruncatedLine(line, available, .end, ellipsis) else { return }
            fitted = truncated
            trailing = 0  // ends with the ellipsis, which carries no kern
        }
        let width = CTLineGetTypographicBounds(fitted, nil, nil, nil) - trailing
        guard width > 0, let runs = CTLineGetGlyphRuns(fitted) as? [CTRun] else { return }
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            let all = CFRange(location: 0, length: 0)
            CTRunGetGlyphs(run, all, &glyphs)
            CTRunGetPositions(run, all, &positions)
            CTRunGetAdvances(run, all, &advances)
            // The run's own font: Core Text substitutes another face for glyphs Fraunces lacks.
            var runFont = font
            let attributes = CTRunGetAttributes(run) as NSDictionary
            if let value = attributes[kCTFontAttributeName as String],
               CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() {
                runFont = value as! CTFont  // swiftlint:disable:this force_cast (type ID checked)
            }
            let placed = ArcText.place(
                zip(positions, advances).map { ArcText.Glyph(x: Double($0.0.x), advance: Double($0.1.width)) },
                lineWidth: width, baselineRadius: Double(baselineRadius), side: side)
            guard placed.count == count else { continue }
            cg.setFillColor(token)
            for index in 0..<count {
                let p = placed[index]
                cg.saveGState()
                cg.translateBy(x: center.x + CGFloat(p.originX), y: center.y + CGFloat(p.originY))
                cg.rotate(by: CGFloat(p.rotation))
                // Glyphs are drawn y-up: flip in the y-down context; the origin is on the baseline.
                cg.scaleBy(x: 1, y: -1)
                var glyph = glyphs[index]
                var origin = CGPoint.zero
                CTFontDrawGlyphs(runFont, &glyph, &origin, 1, cg)
                cg.restoreGState()
            }
        }
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }
}

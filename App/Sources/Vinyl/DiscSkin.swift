import CoreGraphics
import CoreText
import Foundation
import SonanceCore

/// What a disc label says (I-09). Decorative: the readable title and VoiceOver stay in the player.
struct DiscLabelText: Equatable, Sendable {
    var title: String
    var artist: String
    /// The small side line ("Lato A · 33⅓"), localized by the caller on the main actor; drawn split at " · "
    /// on the left and right edges of the ring.
    var side: String

    /// The brand label (no track): wordmark and motto.
    static func brand(side: String) -> DiscLabelText {
        // The fixed English motto in every language (user decision 12-16, ADR 0037).
        DiscLabelText(title: "Sonance", artist: "Let it spin.", side: side)
    }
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
}

/// Texture provider for `DiscModel` (ADR 0012): draws the whole disc ONCE per pressing and size; the GPU only
/// rotates it. Implementations are pure Core Graphics / Core Text and run off the main thread. Later skins
/// (waveform grooves, Era) conform to the same protocol.
protocol DiscSkin: Sendable {
    /// Part of the texture cache key.
    var identifier: String { get }
    func render(_ request: DiscSkinRequest) -> CGImage?
}

/// The v1 skin: procedural pressing (`DiscArtwork`) + typographic label (I-09).
struct StandardDiscSkin: DiscSkin {
    let identifier = "standard-v1"

    func render(_ request: DiscSkinRequest) -> CGImage? {
        DiscArtwork.discImage(
            pixels: request.pixels, palette: request.palette, seed: request.seed, patina: request.patina
        ) { cg, center, labelRadius in
            DiscLabelRenderer.draw(in: cg, center: center, radius: labelRadius, cover: request.cover,
                                   colors: DiscLabelColors.make(for: request.palette), text: request.label)
        }
    }
}

/// The I-09 label: cover (or brand mark) at the centre, a band harmonised with the pressing, title on the top
/// arc and artist + side line on the bottom arc in Fraunces. Proportions are fractions of the label radius,
/// so the same drawing works at every texture size. Context: y-down (see `DiscArtwork.discImage`).
enum DiscLabelRenderer {
    /// Cover radius, fraction of the label radius.
    static let coverFraction: CGFloat = 0.60
    /// Text size (title, artist), fraction of the label radius: ~10 pt on the player disc (DESIGN.md: 9.5-11).
    static let textFraction: CGFloat = 0.19
    /// Side line size, fraction of the text size.
    static let sideScale: CGFloat = 0.78
    /// Tracking, fraction of the text size (+0.6 at 10 pt).
    static let trackingFraction: CGFloat = 0.06
    /// Size the label text is seen at on the player disc, points: Fraunces' optical size (the texture is
    /// in pixels, ~3x larger). DESIGN.md: 9.5-11 pt.
    static let seenTextSize: CGFloat = 10
    /// Largest arc of the title and artist lines (120 degrees): the sides keep room for the side line.
    static let maximumSweep = 120.0 * Double.pi / 180
    /// Largest arc of each half of the side line, at 9 and 3 o'clock.
    static let sideSweep = 56.0 * Double.pi / 180  // 62-118 degrees: never meets a full title

    static func draw(in cg: CGContext, center: CGPoint, radius: CGFloat, cover: CGImage?,
                     colors: DiscLabelColors, text: DiscLabelText) {
        let coverRadius = radius * coverFraction
        // Band.
        cg.setFillColor(.token(colors.ring))
        cg.fillEllipse(in: circle(center, radius))
        // Centre: the cover cut in a circle, or the brand mark.
        cg.saveGState()
        cg.addEllipse(in: circle(center, coverRadius))
        cg.clip()
        if let cover {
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
        } else {
            drawBrandMark(in: cg, center: center, radius: coverRadius)
        }
        cg.restoreGState()
        // Rules: around the cover and just inside the outer edge.
        cg.setStrokeColor(.token(colors.rule, alpha: 0.9))
        cg.setLineWidth(max(1, radius * 0.018))
        cg.strokeEllipse(in: circle(center, coverRadius + radius * 0.009))
        cg.setLineWidth(max(0.5, radius * 0.010))
        cg.strokeEllipse(in: circle(center, radius * 0.965))

        // Text: middle of the band; ascenders outward on top, inward at the bottom.
        let size = radius * textFraction
        let middle = (coverRadius + radius * 0.965) / 2
        let capHalf = size * 0.35
        let titleFont = BrandFont.ctFont(size: size, weight: 600, opticalSize: seenTextSize)
        let sideFont = BrandFont.ctFont(size: size * sideScale, weight: 400, opticalSize: seenTextSize * sideScale)
        let color = CGColor.token(colors.text)
        let tracking = size * trackingFraction
        let top = line([(text.title, titleFont)], color: color, tracking: tracking)
        let bottom = line([(text.artist, titleFont)], color: color, tracking: tracking)
        drawArc(top, in: cg, center: center, baselineRadius: middle - capHalf, side: .top, token: color,
                font: titleFont, tracking: tracking, maximumSweep: maximumSweep)
        drawArc(bottom, in: cg, center: center, baselineRadius: middle + capHalf, side: .bottom, token: color,
                font: titleFont, tracking: tracking, maximumSweep: maximumSweep)
        // Side line split as on a printed label: "Lato A" up the left edge, "33⅓" down the right one.
        let halves = text.side.components(separatedBy: " · ")
        let sideBaseline = middle - size * sideScale * 0.35
        if let first = halves.first, !first.isEmpty {
            drawArc(line([(first, sideFont)], color: color, tracking: tracking), in: cg, center: center,
                    baselineRadius: sideBaseline, side: .top, token: color, font: sideFont, tracking: tracking,
                    maximumSweep: sideSweep, centerAngle: -Double.pi / 2)
        }
        if halves.count > 1 {
            let rest = halves.dropFirst().joined(separator: " · ")
            drawArc(line([(rest, sideFont)], color: color, tracking: tracking), in: cg, center: center,
                    baselineRadius: sideBaseline, side: .top, token: color, font: sideFont, tracking: tracking,
                    maximumSweep: sideSweep, centerAngle: Double.pi / 2)
        }
    }

    /// The Risonanza mark as a label centre: terracotta field, cream rings (as `assets/brand/vinyl-label.svg`).
    private static func drawBrandMark(in cg: CGContext, center: CGPoint, radius: CGFloat) {
        cg.setFillColor(.token(BrandColor.terracotta))
        cg.fillEllipse(in: circle(center, radius))
        for (fraction, width, alpha) in [(0.59, 0.031, 0.9), (0.78, 0.023, 0.6), (0.95, 0.016, 0.35)] as [(CGFloat, CGFloat, CGFloat)] {
            cg.setStrokeColor(.token(BrandColor.cream, alpha: alpha))
            cg.setLineWidth(radius * width)
            cg.strokeEllipse(in: circle(center, radius * fraction))
        }
        cg.setFillColor(.token(BrandColor.cream, alpha: 0.14))
        cg.fillEllipse(in: circle(center, radius * 0.27))
    }

    private static func line(_ parts: [(String, CTFont)], color: CGColor, tracking: CGFloat) -> CTLine {
        let string = NSMutableAttributedString()
        for (text, font) in parts where !text.isEmpty {
            string.append(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
                NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(rawValue: kCTKernAttributeName as String): NSNumber(value: Double(tracking)),
            ]))
        }
        return CTLineCreateWithAttributedString(string as CFAttributedString)
    }

    /// Truncates `line` to the arc available at `baselineRadius` (ellipsis at the end) and draws each glyph
    /// where `ArcText` places it.
    private static func drawArc(_ line: CTLine, in cg: CGContext, center: CGPoint, baselineRadius: CGFloat,
                                side: ArcText.Side, token: CGColor, font: CTFont, tracking: CGFloat,
                                maximumSweep: Double, centerAngle: Double = 0) {
        let available = ArcText.availableWidth(radius: Double(baselineRadius), maximumSweep: maximumSweep)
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
                lineWidth: width, baselineRadius: Double(baselineRadius), side: side, centerAngle: centerAngle)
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

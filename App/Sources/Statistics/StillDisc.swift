import CoreGraphics
import CoreText
import Foundation
import SonanceCore

/// A finished picture handed from a background render to the main actor.
///
/// `@unchecked Sendable`: a `CGImage` is immutable once created (same reasoning as `RenderedArtwork`).
struct StillImage: @unchecked Sendable {
    let image: CGImage
}

/// Pictures of a disc that does not turn: the record of the year and the postcard (ADR 0049).
///
/// Same drawing as the player's disc, not an imitation: the vinyl is `DiscArtwork.discImage`, the label
/// `DiscLabelRenderer`, the highlight has the stops of `DiscLayers`. The record of the year draws that vinyl once per
/// colour with the same seed and joins the arcs: grooves, dust and scratches run on unbroken over the joints, only
/// the colour changes, as on a real multicoloured pressing.
///
/// Nonisolated, pure Core Graphics / Core Text: call it off the main actor.
enum StillDisc {
    /// Texture side of the record of the year (~340 pt at 3x).
    static let yearPixels = 1_024
    /// Width of the joint where two colours melt into each other: 3 degrees.
    static let meltSweep = 3 * Double.pi / 180
    private static let meltSteps = 12
    /// Neighbours closer than this (OKLab) would read as one arc: a hairline is cut between them.
    private static let similarColours = 0.06

    // MARK: Record of the year

    /// The whole picture, highlight included.
    @concurrent
    static func yearPicture(_ record: YearRecord, pixels: Int = StillDisc.yearPixels) async -> StillImage? {
        guard let texture: CGImage = yearTexture(record, pixels: pixels),
            let picture: CGImage = highlighted(texture)
        else { return nil }
        return StillImage(image: picture)
    }

    /// The disc without the highlight.
    static func yearTexture(_ record: YearRecord, pixels: Int) -> CGImage? {
        let arcs: [YearRecordArc] = record.arcs
        let palettes: [PressingPalette] = arcs.map { (arc: YearRecordArc) -> PressingPalette in record.palette(of: arc) }
        guard pixels > 0, let main: PressingPalette = palettes.first else { return nil }
        let colors: DiscLabelColors = DiscLabelColors.make(for: main)
        let seal: CGImage? = yearSeal(
            record.year, colors: colors, pixels: DiscArtwork.coverPixelSize(discPixels: pixels))
        let text: DiscLabelText = YearRecordText.label(record)
        return DiscArtwork.discImage(pixels: pixels, palette: main, seed: DiscArtwork.seed) {
            (cg: CGContext, center: CGPoint, labelRadius: CGFloat) in
            if arcs.count > 1 { drawArcs(arcs, palettes: palettes, in: cg, pixels: pixels) }
            DiscLabelRenderer.draw(
                in: cg, center: center, radius: labelRadius, cover: seal, colors: colors, text: text)
        }
    }

    /// `cg` is the y-down context of `DiscArtwork.discImage`.
    private static func drawArcs(
        _ arcs: [YearRecordArc], palettes: [PressingPalette], in cg: CGContext, pixels: Int
    ) {
        guard let first: CGImage = vinyl(palettes[0], pixels: pixels) else { return }
        let side: CGFloat = CGFloat(pixels)
        let frame: CGRect = CGRect(x: 0, y: 0, width: side, height: side)
        let center: CGPoint = CGPoint(x: side / 2, y: side / 2)
        cg.saveGState()
        defer { cg.restoreGState() }
        // Images are drawn upright in y-up coordinates.
        cg.translateBy(x: 0, y: side)
        cg.scaleBy(x: 1, y: -1)

        // Source atop: the soft outer edge of the disc keeps its transparency, however many layers go over it.
        cg.saveGState()
        cg.setBlendMode(.sourceAtop)
        cg.draw(first, in: frame)
        // Each colour over the previous one, then the first again to close the turn at 12 o'clock.
        for index: Int in Array(1..<arcs.count) + [0] {
            let closing: Bool = index == 0
            guard let image: CGImage = closing ? first : vinyl(palettes[index], pixels: pixels) else { continue }
            let seam: Double = closing ? YearRecordLayout.fullTurn : arcs[index].start
            let end: Double = closing ? seam + meltSweep : arcs[index].end + meltSweep / 2
            for step: Int in 0..<meltSteps {
                // Layers of growing strength: after layer k the new colour is (k + 1) / steps of the mix.
                let start: Double = seam - meltSweep / 2 + meltSweep * Double(step) / Double(meltSteps)
                let isLast: Bool = step == meltSteps - 1
                cg.saveGState()
                cg.addPath(wedge(center: center, radius: side, from: start, to: isLast ? end : seam + meltSweep))
                cg.clip()
                cg.setAlpha(1 / CGFloat(meltSteps - step))
                cg.draw(image, in: frame)
                cg.restoreGState()
            }
        }
        cg.restoreGState()

        let radius: CGFloat = side / 2 - 1
        cg.setStrokeColor(CGColor(gray: 1, alpha: 0.22))
        cg.setLineWidth(max(1, side * 1.6 / 900))
        for index: Int in arcs.indices {
            let previous: PressingPalette = palettes[(index + arcs.count - 1) % arcs.count]
            let distance: Double = ColorSpaces.lab(palettes[index].disc).distance(to: ColorSpaces.lab(previous.disc))
            guard distance < similarColours else { continue }
            cg.move(to: point(center, radius * 0.35, arcs[index].start))
            cg.addLine(to: point(center, radius * 0.98, arcs[index].start))
            cg.strokePath()
        }
    }

    private static func vinyl(_ palette: PressingPalette, pixels: Int) -> CGImage? {
        DiscArtwork.discImage(pixels: pixels, palette: palette, seed: DiscArtwork.seed) {
            (_: CGContext, _: CGPoint, _: CGFloat) in
        }
    }

    /// The centre of the label: the year, two digits on each side of the spindle hole, in the label's own colours
    /// swapped (light on dark, so the contrast is the one `DiscLabelColors` guarantees).
    private static func yearSeal(_ year: Int, colors: DiscLabelColors, pixels: Int) -> CGImage? {
        guard let cg: CGContext = context(width: pixels, height: pixels, opaque: true) else { return nil }
        let side: CGFloat = CGFloat(pixels)
        let radius: CGFloat = side / 2
        let center: CGPoint = CGPoint(x: radius, y: radius)
        cg.setFillColor(.token(colors.text))
        cg.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // The rings of the brand mark, barely there.
        cg.setStrokeColor(.token(colors.ring, alpha: 0.12))
        for (fraction, width) in [(0.59, 0.031), (0.78, 0.023), (0.95, 0.016)] as [(CGFloat, CGFloat)] {
            cg.setLineWidth(radius * width)
            let r: CGFloat = radius * fraction
            cg.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        }

        let digits: String = String(year)
        let middle: String.Index = digits.index(digits.startIndex, offsetBy: digits.count / 2)
        let halves: [String] = [String(digits[..<middle]), String(digits[middle...])]
        let gap: CGFloat = radius * 0.21  // the hole is 0.14 of this radius
        let available: CGFloat = radius * 0.68
        let ink: CGColor = CGColor.token(colors.ring)
        var size: CGFloat = radius * 0.64
        let widest: CGFloat = halves.map { (half: String) -> CGFloat in
            pathBounds(digitLine(half, size: size, color: ink)).width
        }.max() ?? 0
        if widest > available { size *= available / widest }
        // One baseline for both halves, centred on the hole.
        let baseline: CGFloat = center.y - pathBounds(digitLine(digits, size: size, color: ink)).midY
        for (index, half) in halves.enumerated() where !half.isEmpty {
            let line: CTLine = digitLine(half, size: size, color: ink)
            let bounds: CGRect = pathBounds(line)
            let x: CGFloat = index == 0 ? center.x - gap - bounds.maxX : center.x + gap - bounds.minX
            cg.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(line, cg)
        }
        return cg.makeImage()
    }

    private static func digitLine(_ text: String, size: CGFloat, color: CGColor) -> CTLine {
        let font: CTFont = BrandFont.ctFont(size: size, weight: 600, opticalSize: 20)
        let string: NSAttributedString = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color,
        ])
        return CTLineCreateWithAttributedString(string as CFAttributedString)
    }

    /// Bounds of the drawn shapes; zero for an empty line.
    private static func pathBounds(_ line: CTLine) -> CGRect {
        let bounds: CGRect = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return bounds.isNull || bounds.isInfinite ? .zero : bounds
    }

    // MARK: Highlight

    /// The stops of the conic highlight of `DiscLayers`, clockwise from 12 o'clock.
    private static let highlightStops: [(location: Double, alpha: Double)] = [
        (0, 0), (0.09, 0.11), (0.2, 0), (0.5, 0), (0.6, 0.07), (0.71, 0), (1, 0),
    ]

    /// Alpha of the white highlight at `turn` (0...1, clockwise from 12 o'clock).
    static func highlightAlpha(turn: Double) -> Double {
        for index: Int in 1..<highlightStops.count where turn <= highlightStops[index].location {
            let low: (location: Double, alpha: Double) = highlightStops[index - 1]
            let high: (location: Double, alpha: Double) = highlightStops[index]
            let mix: Double = (turn - low.location) / (high.location - low.location)
            return low.alpha + (high.alpha - low.alpha) * min(max(mix, 0), 1)
        }
        return 0
    }

    /// Draws the highlight of a disc of `radius` around `center`. `cg` is y-up.
    static func drawHighlight(in cg: CGContext, center: CGPoint, radius: CGFloat) {
        cg.saveGState()
        cg.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        cg.clip()
        cg.setShouldAntialias(false)  // neighbouring wedges share an edge: no seam, no double line
        let step: Double = YearRecordLayout.fullTurn / 360
        for degree: Int in 0..<360 {
            let alpha: Double = highlightAlpha(turn: (Double(degree) + 0.5) / 360)
            guard alpha > 0.002 else { continue }
            let start: Double = Double(degree) * step
            cg.setFillColor(CGColor(gray: 1, alpha: CGFloat(alpha)))
            cg.addPath(wedge(center: center, radius: radius * 1.05, from: start, to: start + step))
            cg.fillPath()
        }
        cg.restoreGState()
    }

    private static func highlighted(_ texture: CGImage) -> CGImage? {
        guard let cg: CGContext = context(width: texture.width, height: texture.height, opaque: false) else { return nil }
        let side: CGFloat = CGFloat(texture.width)
        cg.draw(texture, in: CGRect(x: 0, y: 0, width: side, height: side))
        drawHighlight(in: cg, center: CGPoint(x: side / 2, y: side / 2), radius: side / 2 - 1)
        return cg.makeImage()
    }

    // MARK: Geometry

    /// An sRGB bitmap, y-up.
    static func context(width: Int, height: Int, opaque: Bool) -> CGContext? {
        guard width > 0, height > 0, let space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        let cg: CGContext? = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        cg?.interpolationQuality = .high
        return cg
    }

    /// `angle` clockwise from 12 o'clock, y-up coordinates.
    private static func point(_ center: CGPoint, _ radius: CGFloat, _ angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y + radius * CGFloat(cos(angle)))
    }

    /// A pie slice as a polygon (a vertex every 2 degrees at most), y-up coordinates. Its outer edge is made of chords:
    /// give it a radius larger than the disc.
    private static func wedge(center: CGPoint, radius: CGFloat, from start: Double, to end: Double) -> CGPath {
        let path: CGMutablePath = CGMutablePath()
        path.move(to: center)
        let steps: Int = max(1, Int(((end - start) / (2 * Double.pi / 180)).rounded(.up)))
        for step: Int in 0...steps {
            path.addLine(to: point(center, radius, start + (end - start) * Double(step) / Double(steps)))
        }
        path.closeSubpath()
        return path
    }
}

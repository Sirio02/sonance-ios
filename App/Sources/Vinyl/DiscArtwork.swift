import CoreGraphics
import CoreText
import Foundation
import QuartzCore
import SonanceCore

/// Deterministic pseudo-random numbers for the procedural texture (same disc on every launch).
struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in `[0, 1)`.
    mutating func unit() -> CGFloat {
        CGFloat(Double(next() >> 11) * 0x1.0p-53)
    }
}

/// A rendered pressing, handed from the background render to the main actor.
///
/// `@unchecked Sendable`: a `CGImage` is immutable once created and safe to share between
/// threads, but whether the iOS 26 SDK marks it `Sendable` is not verified, so the box asserts it.
/// Nothing in here is mutable.
struct RenderedArtwork: @unchecked Sendable {
    let image: CGImage?
    let palette: PressingPalette
    /// Background render time (palette + label + texture), milliseconds.
    let milliseconds: Double
}

/// The disc texture (SPEC 7.2), drawn ONCE per pressing and size, then only rotated by the GPU.
/// Concentric grooves alone are rotationally symmetric, so rotation is made readable by asymmetric
/// detail: grain, dust specks, micro-scratches, a faint sheen wedge and a label with an off-centre
/// mark.
///
/// Nonisolated and pure CoreGraphics / CoreText (no UIKit): it runs off the main thread
/// (SPEC 7.2: computed off main, applied on main).
enum DiscArtwork {
    /// Fixed seed: the same texture on every launch.
    static let seed: UInt64 = 0x50_4E_41_4E_43_45

    /// Palette, label and texture for `fixture` (`nil` = no cover, classic black). Call off main.
    static func render(fixture: PressingFixture?, pixels: Int) -> RenderedArtwork {
        let started = CACurrentMediaTime()
        let palette = fixture.map { PaletteExtractor().extract($0.image(size: 64)) } ?? PressingPalette.classicBlack()
        let label = fixture.flatMap { cgImage($0.image(size: 256)) }
        let image = discImage(pixels: pixels, palette: palette, label: label, seed: seed)
        return RenderedArtwork(image: image, palette: palette, milliseconds: (CACurrentMediaTime() - started) * 1_000)
    }

    /// `CGImage` of an RGBA fixture (straight alpha).
    static func cgImage(_ image: RGBAImage) -> CGImage? {
        guard image.width > 0, image.height > 0, image.pixels.count >= image.width * image.height * 4,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(image.pixels) as CFData)
        else { return nil }
        return CGImage(
            width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Square image `pixels` wide: disc in the pressing colour, label = `label` cut in a circle
    /// (or a plain label without cover), spindle hole. 8-bit sRGB, premultiplied BGRA (the layer's
    /// native format: no conversion when Core Animation uploads it).
    static func discImage(pixels: Int, palette: PressingPalette, label: CGImage?, seed: UInt64) -> CGImage? {
        guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: bitmapInfo)
        else { return nil }
        let side = CGFloat(pixels)
        // Top-left origin, y down (the same coordinates the UIKit renderer used before).
        cg.translateBy(x: 0, y: side)
        cg.scaleBy(x: 1, y: -1)
        cg.interpolationQuality = .high
        draw(in: cg, side: side, palette: palette, label: label, seed: seed)
        return cg.makeImage()
    }

    private static func color(_ c: SRGBColor, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: alpha)
    }

    private static func white(_ alpha: CGFloat) -> CGColor { CGColor(gray: 1, alpha: alpha) }
    private static func black(_ alpha: CGFloat) -> CGColor { CGColor(gray: 0, alpha: alpha) }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    private static func point(_ center: CGPoint, _ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private static func draw(
        in cg: CGContext, side: CGFloat, palette: PressingPalette, label: CGImage?, seed: UInt64
    ) {
        var rng = SplitMix64(state: seed)
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2 - 1
        let unit = side / 900  // 1 px of the 900 px reference design
        let twoPi = CGFloat.pi * 2
        let discRect = circle(center, radius)
        let labelRadius = radius * 0.32

        // Base: the harmonized pressing colour (or classic black).
        cg.setFillColor(color(palette.discColor))
        cg.fillEllipse(in: discRect)

        cg.saveGState()
        cg.addEllipse(in: discRect)
        cg.clip()

        // Translucency: lighter toward the label, darker toward the rim.
        let locations: [CGFloat] = [0, 0.45, 1]
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let gradient = CGGradient(
               colorsSpace: space, colors: [white(0.10), white(0), black(0.38)] as CFArray, locations: locations) {
            cg.drawRadialGradient(
                gradient, startCenter: center, startRadius: labelRadius, endCenter: center, endRadius: radius,
                options: [])
        }

        // Grooves: thin light/dark rings with random spacing and strength.
        var r = radius * 0.355
        cg.setLineWidth(max(0.6, 0.7 * unit))
        while r < radius * 0.975 {
            cg.setStrokeColor(rng.unit() < 0.5 ? white(0.02 + 0.05 * rng.unit()) : black(0.10 + 0.12 * rng.unit()))
            cg.strokeEllipse(in: circle(center, r))
            r += (1.3 + 0.9 * rng.unit()) * unit
        }
        // Gaps between tracks (wider, darker rings).
        cg.setLineWidth(2.4 * unit)
        cg.setStrokeColor(black(0.40))
        for fraction in [0.52, 0.66, 0.79, 0.90] as [CGFloat] {
            cg.strokeEllipse(in: circle(center, radius * fraction))
        }

        // Faint sheen wedge baked into the vinyl: rotates with it.
        let wedgeStart = CGFloat(0.7)
        cg.setFillColor(white(0.035))
        cg.move(to: point(center, radius * 0.36, wedgeStart))
        cg.addArc(center: center, radius: radius * 0.98, startAngle: wedgeStart, endAngle: wedgeStart + 0.42, clockwise: false)
        cg.addArc(center: center, radius: radius * 0.36, startAngle: wedgeStart + 0.42, endAngle: wedgeStart, clockwise: true)
        cg.closePath()
        cg.fillPath()

        // Grain.
        let grainCount = Int(5_000 * unit * unit)
        for _ in 0..<grainCount {
            let a = rng.unit() * twoPi
            let rr = radius * (0.34 + 0.64 * rng.unit().squareRoot())
            let p = point(center, rr, a)
            let size = (0.6 + rng.unit()) * unit
            cg.setFillColor(rng.unit() < 0.5 ? white(0.03 + 0.07 * rng.unit()) : black(0.05 + 0.10 * rng.unit()))
            cg.fill(CGRect(x: p.x, y: p.y, width: size, height: size))
        }

        // Dust: most specks in one sector, a few elsewhere.
        for k in 0..<56 {
            let clustered = k < 34
            let a = clustered ? 1.0 + rng.unit() * 1.1 : rng.unit() * twoPi
            let rr = radius * (0.38 + 0.58 * rng.unit())
            let size = (1.0 + 2.2 * rng.unit()) * unit
            cg.setFillColor(white(0.45 + 0.40 * rng.unit()))
            cg.fillEllipse(in: circle(point(center, rr, a), size / 2))
        }

        // Micro-scratches: short arcs along the grooves and a few straight hairlines.
        cg.setLineCap(.round)
        for _ in 0..<8 {
            let a = rng.unit() * twoPi
            let rr = radius * (0.40 + 0.55 * rng.unit())
            cg.setLineWidth((0.7 + 0.6 * rng.unit()) * unit)
            cg.setStrokeColor(white(0.16 + 0.18 * rng.unit()))
            cg.addArc(center: center, radius: rr, startAngle: a, endAngle: a + 0.04 + 0.16 * rng.unit(), clockwise: false)
            cg.strokePath()
        }
        for _ in 0..<3 {
            let start = point(center, radius * (0.45 + 0.45 * rng.unit()), rng.unit() * twoPi)
            let length = (40 + 70 * rng.unit()) * unit
            let direction = rng.unit() * twoPi
            cg.setLineWidth(0.8 * unit)
            cg.setStrokeColor(white(0.22))
            cg.move(to: start)
            cg.addLine(to: CGPoint(x: start.x + length * cos(direction), y: start.y + length * sin(direction)))
            cg.strokePath()
        }
        cg.restoreGState()

        // Label: the cover cut in a circle, or a plain label without cover.
        let labelRect = circle(center, labelRadius)
        cg.saveGState()
        cg.addEllipse(in: labelRect)
        cg.clip()
        if let label {
            // The context is y-down: flip locally so the image is drawn upright.
            cg.saveGState()
            cg.translateBy(x: 0, y: labelRect.minY + labelRect.maxY)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(label, in: labelRect)
            cg.restoreGState()
        } else {
            cg.setFillColor(CGColor(srgbRed: 0.91, green: 0.87, blue: 0.78, alpha: 1))
            cg.fill(labelRect)
            cg.setStrokeColor(black(0.25))
            cg.setLineWidth(1.5 * unit)
            cg.strokeEllipse(in: circle(center, labelRadius * 0.82))
        }
        // Off-centre mark: a bar, a dot and the name, so the label itself shows the rotation.
        let bar = CGRect(
            x: center.x + labelRadius * 0.22, y: center.y - labelRadius * 0.62,
            width: labelRadius * 0.46, height: labelRadius * 0.13)
        cg.setFillColor(white(0.85))
        cg.fill(bar)
        cg.setFillColor(black(0.65))
        cg.fillEllipse(in: circle(CGPoint(x: center.x - labelRadius * 0.55, y: center.y + labelRadius * 0.30), labelRadius * 0.08))
        drawName(in: cg, at: CGPoint(x: center.x - labelRadius * 0.45, y: center.y + labelRadius * 0.42), size: labelRadius * 0.16)
        cg.restoreGState()

        // Contrast ring between label and vinyl (first accent), spindle hole, rim.
        let accent = palette.accentColors.first ?? SRGBColor(red: 0.8, green: 0.8, blue: 0.8)
        cg.setStrokeColor(color(accent, alpha: 0.9))
        cg.setLineWidth(max(1, labelRadius * 0.035))
        cg.strokeEllipse(in: circle(center, labelRadius + labelRadius * 0.0175))
        cg.setFillColor(CGColor(gray: 0.02, alpha: 1))
        cg.fillEllipse(in: circle(center, radius * 0.028))
        cg.setStrokeColor(white(0.35))
        cg.setLineWidth(max(1, radius * 0.005))
        cg.strokeEllipse(in: circle(center, radius * 0.028))
        cg.setStrokeColor(black(0.6))
        cg.setLineWidth(max(1, radius * 0.01))
        cg.strokeEllipse(in: circle(center, radius - radius * 0.005))
    }

    /// "SONANCE" with Core Text (thread-safe), top-left of the text at `origin` in the y-down context.
    private static func drawName(in cg: CGContext, at origin: CGPoint, size: CGFloat) {
        let created: CTFont? = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
        guard let font = created else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): white(0.9),
            NSAttributedString.Key(rawValue: kCTStrokeColorAttributeName as String): black(0.6),
            // Negative = fill and stroke, in percent of the font size.
            NSAttributedString.Key(rawValue: kCTStrokeWidthAttributeName as String): NSNumber(value: -2.0),
        ]
        let text = NSAttributedString(string: "SONANCE", attributes: attributes)
        let line = CTLineCreateWithAttributedString(text as CFAttributedString)
        cg.saveGState()
        // Glyphs are drawn y-up: flip the text matrix in the y-down context; position = baseline.
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        cg.textPosition = CGPoint(x: origin.x, y: origin.y + CTFontGetAscent(font))
        CTLineDraw(line, cg)
        cg.restoreGState()
    }
}

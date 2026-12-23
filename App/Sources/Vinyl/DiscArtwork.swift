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
    /// Background render time (cover decode + palette + label + texture), milliseconds.
    let milliseconds: Double
    /// The request named a cover file that could not be decoded: the label shows the brand mark instead.
    let coverMissing: Bool
}

/// What one disc texture shows (slice 5.1), decided on the main actor (`DiscModel`, `PressingResolver`) and drawn
/// off it by `DiscArtwork.render`. With the same skin and size, equal requests give the same texture: it is the
/// texture cache key. Holds a cover FILE NAME, never pixels: the cover is decoded in the background render.
struct DiscRenderRequest: Equatable, Sendable {
    /// For the Diagnostics line.
    let source: PressingSource
    /// Vinyl and label colours; nil only for a laboratory fixture, whose palette is extracted off main.
    let palette: PressingPalette?
    /// The cover drawn at the centre of the label (`CoverImage` name); nil = the brand mark.
    let coverFile: String?
    /// Laboratory fixture (Strumenti di misura → Taratura): a code-generated cover and its palette.
    let labFixture: PressingFixture?
    let label: DiscLabelText
    /// The marks of the listens (I-05); nil = a clean disc. Part of the cache key: few levels, not one per listen.
    var patina: DiscPatina? = nil
}

/// The disc texture (SPEC 7.2), drawn ONCE per pressing and size, then only rotated by the GPU.
/// Concentric grooves alone are rotationally symmetric, so rotation is made readable by asymmetric
/// detail: grain, dust specks, micro-scratches, a faint sheen wedge and the label (drawn by the
/// `DiscSkin`: cover and curved text).
///
/// Nonisolated and pure CoreGraphics / CoreText (no UIKit): it runs off the main thread
/// (SPEC 7.2: computed off main, applied on main).
enum DiscArtwork {
    /// Fixed seed: the same texture on every launch.
    static let seed: UInt64 = 0x50_4E_41_4E_43_45

    /// The texture of `request` through `skin`, `pixels` wide. The cover is decoded here (`CoverImage`, ImageIO
    /// downsampling) at the label cover's pixel size; a laboratory fixture is generated at that size and gives its
    /// own palette. A cover file that cannot be decoded leaves the brand mark at the centre (`coverMissing`).
    /// Call off main.
    static func render(_ request: DiscRenderRequest, skin: any DiscSkin, pixels: Int) -> RenderedArtwork {
        let started: Double = CACurrentMediaTime()
        let coverPixels: Int = coverPixelSize(discPixels: pixels)
        var palette: PressingPalette = request.palette ?? PressingPalette.classicBlack()
        var cover: CGImage?
        if let fixture: PressingFixture = request.labFixture {
            if request.palette == nil { palette = PaletteExtractor().extract(fixture.image(size: 64)) }
            cover = cgImage(fixture.image(size: coverPixels))
        } else if let file: String = request.coverFile {
            cover = CoverImage.cgImage(file: file, pixels: coverPixels)
        }
        let coverMissing: Bool = request.coverFile != nil && cover == nil
        let skinRequest = DiscSkinRequest(
            pixels: pixels, palette: palette, cover: cover, label: request.label, seed: seed, patina: request.patina)
        let image: CGImage? = skin.render(skinRequest)
        return RenderedArtwork(
            image: image, palette: palette, milliseconds: (CACurrentMediaTime() - started) * 1_000,
            coverMissing: coverMissing)
    }

    /// Pixel side of the cover on a disc texture `discPixels` wide: the label's centre circle
    /// (`labelFraction` of the disc radius, `DiscLabelRenderer.coverFraction` of that), rounded up; at least 16.
    static func coverPixelSize(discPixels: Int) -> Int {
        let radius: CGFloat = CGFloat(discPixels) / 2 - 1
        let diameter: CGFloat = 2 * radius * labelFraction * DiscLabelRenderer.coverFraction
        return max(16, Int(diameter.rounded(.up)))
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

    /// Label radius, fraction of the disc radius (inside the first groove at 0.355).
    static let labelFraction: CGFloat = 0.335

    /// Square image `pixels` wide: disc in the pressing colour, the label drawn by `label` (context, centre,
    /// label radius; y-down), spindle hole and rim on top. 8-bit sRGB, premultiplied BGRA (the layer's native
    /// format: no conversion when Core Animation uploads it).
    static func discImage(pixels: Int, palette: PressingPalette, seed: UInt64, patina: DiscPatina? = nil,
                          label: (CGContext, CGPoint, CGFloat) -> Void) -> CGImage? {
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
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2 - 1
        drawVinyl(in: cg, side: side, palette: palette, seed: seed)
        if let patina { drawPatina(patina, in: cg, center: center, radius: radius) }
        cg.saveGState()
        label(cg, center, radius * labelFraction)
        cg.restoreGState()
        drawSpindleAndRim(in: cg, center: center, radius: radius)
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

    private static func drawVinyl(in cg: CGContext, side: CGFloat, palette: PressingPalette, seed: UInt64) {
        var rng = SplitMix64(state: seed)
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2 - 1
        let unit = side / 900  // 1 px of the 900 px reference design
        let twoPi = CGFloat.pi * 2
        let discRect = circle(center, radius)
        let labelRadius = radius * labelFraction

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
    }

    /// The marks of the listens (I-05), on the vinyl and under the label. Only light: they never darken the disc.
    private static func drawPatina(_ patina: DiscPatina, in cg: CGContext, center: CGPoint, radius: CGFloat) {
        cg.saveGState()
        cg.setLineCap(.butt)
        cg.setLineJoin(.round)
        for mark: PatinaMark in patina.marks {
            cg.setLineWidth(max(0.6, CGFloat(mark.width) * radius))
            // Shorter and shorter strokes over each other: the ends fade instead of being cut.
            let layers: Int = mark.kind == .wear ? 6 : 3
            cg.setStrokeColor(white(CGFloat(mark.strength) / CGFloat(layers)))
            for layer: Int in 0..<layers {
                let trim: Double = 0.42 * Double(layer) / Double(layers)
                cg.addPath(markPath(mark, from: trim, to: 1 - trim, center: center, radius: radius))
                cg.strokePath()
            }
        }
        cg.restoreGState()
    }

    /// The part `from`...`to` (fractions of its length) of a mark, a point every 3 degrees at most.
    private static func markPath(
        _ mark: PatinaMark, from: Double, to: Double, center: CGPoint, radius: CGFloat
    ) -> CGPath {
        let path: CGMutablePath = CGMutablePath()
        let steps: Int = max(2, Int((mark.sweep * (to - from) / 0.052).rounded(.up)))
        for step: Int in 0...steps {
            let part: Double = from + (to - from) * Double(step) / Double(steps)
            let place: CGPoint = point(
                center, radius * CGFloat(mark.radius + mark.drift * part), CGFloat(mark.angle + mark.sweep * part))
            if step == 0 { path.move(to: place) } else { path.addLine(to: place) }
        }
        return path
    }

    /// Spindle hole and rim, drawn over the label.
    private static func drawSpindleAndRim(in cg: CGContext, center: CGPoint, radius: CGFloat) {
        cg.setFillColor(CGColor(gray: 0.02, alpha: 1))
        cg.fillEllipse(in: circle(center, radius * 0.028))
        cg.setStrokeColor(white(0.35))
        cg.setLineWidth(max(1, radius * 0.005))
        cg.strokeEllipse(in: circle(center, radius * 0.028))
        cg.setStrokeColor(black(0.6))
        cg.setLineWidth(max(1, radius * 0.01))
        cg.strokeEllipse(in: circle(center, radius - radius * 0.005))
    }
}

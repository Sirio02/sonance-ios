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
    /// Vinyl and label colours.
    let palette: PressingPalette
    /// The cover drawn at the centre of the label (`CoverImage` name); nil = the brand mark.
    let coverFile: String?
    let label: DiscLabelText
    /// The marks of the listens (I-05); nil = a clean disc. Part of the cache key: few levels, not one per listen.
    var patina: DiscPatina? = nil
    /// The volume of the track wound on the disc (I-01, ADR 0058); nil = the grooves every disc has.
    var groove: GrooveShape? = nil
    /// Whose groove it is (nil without one): the circle on «now» follows that track only.
    var grooveTrackID: Int64? = nil
}

/// The disc texture (SPEC 7.2), drawn ONCE per pressing and size, then only rotated by the GPU.
/// Concentric grooves alone are rotationally symmetric, so rotation is made readable by asymmetric
/// detail: grain, dust specks, micro-scratches, a faint sheen wedge and the label (drawn by the
/// `DiscSkin`: cover and curved text).
///
/// The colours come from the `RecordPress` alone (ADR 0061 #7). A white record is drawn with ink where a dark one catches
/// the light (`Tones`); a black one keeps cream bands and a rim, to be seen on the app's ink background.
///
/// Nonisolated and pure CoreGraphics / CoreText (no UIKit): it runs off the main thread
/// (SPEC 7.2: computed off main, applied on main).
enum DiscArtwork {
    /// Fixed seed: the same texture on every launch.
    static let seed: UInt64 = 0x50_4E_41_4E_43_45

    /// The texture of `request` through `skin`, `pixels` wide. The cover is decoded here (`CoverImage`, ImageIO
    /// downsampling) at the label cover's pixel size. A cover file that cannot be decoded leaves
    /// the brand mark at the centre (`coverMissing`). Call off main.
    static func render(_ request: DiscRenderRequest, skin: any DiscSkin, pixels: Int) -> RenderedArtwork {
        let started: Double = CACurrentMediaTime()
        let coverPixels: Int = coverPixelSize(discPixels: pixels)
        var cover: CGImage?
        if let file: String = request.coverFile {
            cover = CoverImage.cgImage(file: file, pixels: coverPixels)
        }
        let coverMissing: Bool = request.coverFile != nil && cover == nil
        let skinRequest = DiscSkinRequest(
            pixels: pixels, palette: request.palette, cover: cover, label: request.label, seed: seed, patina: request.patina,
            groove: request.groove)
        let image: CGImage? = skin.render(skinRequest)
        return RenderedArtwork(
            image: image, palette: request.palette, milliseconds: (CACurrentMediaTime() - started) * 1_000,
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
                          groove: GrooveShape? = nil,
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
        let tones = Tones(record: palette.record)
        drawVinyl(in: cg, side: side, tones: tones, seed: seed, groove: groove)
        if let patina { drawPatina(patina, tones: tones, in: cg, center: center, radius: radius) }
        cg.saveGState()
        label(cg, center, radius * labelFraction)
        cg.restoreGState()
        drawSpindleAndRim(tones: tones, in: cg, center: center, radius: radius)
        return cg.makeImage()
    }

    fileprivate static func color(_ c: SRGBColor, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: alpha)
    }

    /// How strong the fixed highlight over a disc is, compared with the one on dark vinyl: white on white needs more to be
    /// seen, and still stays below white.
    static func sheenStrength(isLight: Bool) -> CGFloat { isLight ? 3.4 : 1 }

    /// The colours of everything drawn on the vinyl, worked out once per texture: thousands of marks are drawn with them.
    private struct Tones {
        /// One colour, at an opacity that suits a coloured record times `scale`.
        struct Tone {
            let color: SRGBColor
            let scale: CGFloat

            func callAsFunction(_ alpha: CGFloat) -> CGColor { DiscArtwork.color(color, alpha: min(alpha * scale, 1)) }
        }

        /// The groove of the track: the body times (`floor` + `slope` x volume), plus `glow` (0...255) of cream x volume².
        struct Groove {
            let floor: Double
            let slope: Double
            let glow: Double
        }

        let body: SRGBColor
        /// Fine grooves and grain that catch the light, and those in the shade.
        let raised: Tone
        let sunk: Tone
        /// Scratches and patina.
        let mark: Tone
        let dust: Tone
        /// Broad bands of a record without the groove of its track, light and dark in turn; on a white one all of ink.
        let lightBand: Tone
        let darkBand: Tone
        /// The body toward the label and toward the rim, and a wedge of gloss that turns with the disc.
        let nearLabel: Tone
        let nearRim: Tone
        let wedge: Tone
        let rim: Tone
        let groove: Groove

        init(record: RecordPress) {
            let white = SRGBColor(red: 1, green: 1, blue: 1)
            let black = SRGBColor(red: 0, green: 0, blue: 0)
            let cream: SRGBColor = BrandColor.cream.srgb
            let ink: SRGBColor = BrandColor.ink.srgb
            body = ColorSpaces.srgb(ColorSpaces.lab(record.body))
            switch record.kind {
            case .colour:
                raised = Tone(color: white, scale: 1)
                sunk = Tone(color: black, scale: 1)
                mark = Tone(color: white, scale: 1)
                dust = Tone(color: white, scale: 1)
                lightBand = Tone(color: cream, scale: 1)
                darkBand = Tone(color: ink, scale: 1)
                nearLabel = Tone(color: white, scale: 0.08)
                nearRim = Tone(color: black, scale: 0.22)
                wedge = Tone(color: white, scale: 0.035)
                rim = Tone(color: black, scale: 0.45)
                groove = Groove(floor: 0.62, slope: 0.50, glow: 10)
            case .latte:
                raised = Tone(color: ink, scale: 0.5)
                sunk = Tone(color: ink, scale: 0.55)
                mark = Tone(color: ink, scale: 0.6)
                dust = Tone(color: ink, scale: 0.3)
                lightBand = Tone(color: ink, scale: 1)
                darkBand = Tone(color: ink, scale: 1)
                nearLabel = Tone(color: white, scale: 0.30)
                nearRim = Tone(color: ink, scale: 0.10)
                wedge = Tone(color: white, scale: 0.22)
                rim = Tone(color: ink, scale: 0.30)
                // Never lighter than the body: quiet stretches are darker, loud ones are the vinyl itself.
                groove = Groove(floor: 0.77, slope: 0.23, glow: 0)
            case .black:
                raised = Tone(color: cream, scale: 1.5)
                sunk = Tone(color: black, scale: 1)
                mark = Tone(color: cream, scale: 1)
                dust = Tone(color: cream, scale: 1)
                lightBand = Tone(color: cream, scale: 1)
                darkBand = Tone(color: black, scale: 1)
                nearLabel = Tone(color: cream, scale: 0.05)
                nearRim = Tone(color: black, scale: 0.10)
                wedge = Tone(color: cream, scale: 0.03)
                rim = Tone(color: cream, scale: 0.24)
                groove = Groove(floor: 0.80, slope: 0.20, glow: 43)
            }
        }
    }

    /// The bands of a record without the groove of its track: radius and width in disc radii, opacity; dark, light, dark...
    private static let bands: [(radius: CGFloat, width: CGFloat, alpha: CGFloat)] = [
        (0.94, 0.03, 0.18), (0.88, 0.06, 0.10), (0.80, 0.04, 0.14), (0.73, 0.08, 0.09),
        (0.63, 0.05, 0.20), (0.56, 0.04, 0.11), (0.49, 0.05, 0.16), (0.43, 0.03, 0.08),
    ]

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    private static func point(_ center: CGPoint, _ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private static func drawVinyl(in cg: CGContext, side: CGFloat, tones: Tones, seed: UInt64,
                                  groove: GrooveShape?) {
        var rng = SplitMix64(state: seed)
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2 - 1
        let unit = side / 900  // 1 px of the 900 px reference design
        let twoPi = CGFloat.pi * 2
        let discRect = circle(center, radius)
        let labelRadius = radius * labelFraction

        // Base: the body of the house press.
        cg.setFillColor(color(tones.body))
        cg.fillEllipse(in: discRect)

        cg.saveGState()
        cg.addEllipse(in: discRect)
        cg.clip()

        // Translucency: lighter toward the label, darker toward the rim.
        let locations: [CGFloat] = [0, 0.45, 1]
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let gradient = CGGradient(
               colorsSpace: space, colors: [tones.nearLabel(1), tones.nearLabel(0), tones.nearRim(1)] as CFArray,
               locations: locations) {
            cg.drawRadialGradient(
                gradient, startCenter: center, startRadius: labelRadius, endCenter: center, endRadius: radius,
                options: [])
        }

        // Grooves: thin light/dark rings with random spacing and strength. The same random numbers for every record: the arcs
        // of the record of the year join (`StillDisc`).
        var r = radius * 0.355
        cg.setLineWidth(max(0.6, 0.7 * unit))
        while r < radius * 0.975 {
            let isRaised: Bool = rng.unit() < 0.5
            let strength: CGFloat = rng.unit()
            cg.setStrokeColor(isRaised ? tones.raised(0.02 + 0.05 * strength) : tones.sunk(0.10 + 0.12 * strength))
            cg.strokeEllipse(in: circle(center, r))
            r += (1.3 + 0.9 * rng.unit()) * unit
        }
        if let groove {
            drawGroove(groove, in: cg, radius: Double(radius), tones: tones)
        } else {
            for (index, band) in bands.enumerated() {
                cg.setLineWidth(band.width * radius)
                cg.setStrokeColor(index % 2 == 0 ? tones.darkBand(band.alpha) : tones.lightBand(band.alpha))
                cg.strokeEllipse(in: circle(center, radius * band.radius))
            }
        }

        // Faint sheen wedge baked into the vinyl: rotates with it.
        let wedgeStart = CGFloat(0.7)
        cg.setFillColor(tones.wedge(1))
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
            let isRaised: Bool = rng.unit() < 0.5
            let strength: CGFloat = rng.unit()
            cg.setFillColor(isRaised ? tones.raised(0.03 + 0.07 * strength) : tones.sunk(0.05 + 0.10 * strength))
            cg.fill(CGRect(x: p.x, y: p.y, width: size, height: size))
        }

        // Dust: most specks in one sector, a few elsewhere. Little of it where the grooves already show the turning.
        for k in 0..<(groove == nil ? 56 : 14) {
            let clustered = k < 34
            let a = clustered ? 1.0 + rng.unit() * 1.1 : rng.unit() * twoPi
            let rr = radius * (0.38 + 0.58 * rng.unit())
            let size = (1.0 + 2.2 * rng.unit()) * unit
            cg.setFillColor(tones.dust(0.45 + 0.40 * rng.unit()))
            cg.fillEllipse(in: circle(point(center, rr, a), size / 2))
        }

        // Micro-scratches: short arcs along the grooves and a few straight hairlines.
        cg.setLineCap(.round)
        for _ in 0..<8 {
            let a = rng.unit() * twoPi
            let rr = radius * (0.40 + 0.55 * rng.unit())
            cg.setLineWidth((0.7 + 0.6 * rng.unit()) * unit)
            cg.setStrokeColor(tones.mark(0.16 + 0.18 * rng.unit()))
            cg.addArc(center: center, radius: rr, startAngle: a, endAngle: a + 0.04 + 0.16 * rng.unit(), clockwise: false)
            cg.strokePath()
        }
        for _ in 0..<3 {
            let start = point(center, radius * (0.45 + 0.45 * rng.unit()), rng.unit() * twoPi)
            let length = (40 + 70 * rng.unit()) * unit
            let direction = rng.unit() * twoPi
            cg.setLineWidth(0.8 * unit)
            cg.setStrokeColor(tones.mark(0.22))
            cg.move(to: start)
            cg.addLine(to: CGPoint(x: start.x + length * cos(direction), y: start.y + length * sin(direction)))
            cg.strokePath()
        }
        cg.restoreGState()
    }

    /// The groove of the track (I-01), written over the vinyl pixel by pixel: light where the track is loud, dark where it
    /// is quiet. In the texture's own memory, so it takes none of its own.
    private static func drawGroove(_ groove: GrooveShape, in cg: CGContext, radius: Double, tones: Tones) {
        guard let data: UnsafeMutableRawPointer = cg.data else { return }
        let size: Int = cg.width
        let rowBytes: Int = cg.bytesPerRow
        let pixels: UnsafeMutablePointer<UInt8> = data.assumingMemoryBound(to: UInt8.self)
        let middle: Double = Double(size) / 2
        let body: SRGBColor = tones.body
        let base: (blue: Double, green: Double, red: Double) = (body.blue * 255, body.green * 255, body.red * 255)
        let shades: Tones.Groove = tones.groove
        let cream: SRGBColor = BrandColor.cream.srgb
        let glow: (blue: Double, green: Double, red: Double) = (
            cream.blue * shades.glow, cream.green * shades.glow, cream.red * shades.glow)
        for row: Int in 0..<size {
            let dy: Double = (Double(row) + 0.5 - middle) / radius
            for column: Int in 0..<size {
                let dx: Double = (Double(column) + 0.5 - middle) / radius
                let distance: Double = (dx * dx + dy * dy).squareRoot()
                guard let level: Double = groove.level(radius: distance, angle: atan2(dy, dx)) else { continue }
                // Multiplied, so that it keeps the colour of the pressing; the added cream is what a black disc shows.
                let gain: Double = shades.floor + shades.slope * level
                let light: Double = level * level
                let pixel: UnsafeMutablePointer<UInt8> = pixels + row * rowBytes + column * 4  // BGRA, opaque here
                pixel[0] = UInt8(min(base.blue * gain + glow.blue * light, 255))
                pixel[1] = UInt8(min(base.green * gain + glow.green * light, 255))
                pixel[2] = UInt8(min(base.red * gain + glow.red * light, 255))
            }
        }
    }

    /// The marks of the listens (I-05), on the vinyl and under the label: light on a dark record, ink on a white one.
    private static func drawPatina(_ patina: DiscPatina, tones: Tones, in cg: CGContext, center: CGPoint, radius: CGFloat) {
        cg.saveGState()
        cg.setLineCap(.butt)
        cg.setLineJoin(.round)
        for mark: PatinaMark in patina.marks {
            cg.setLineWidth(max(0.6, CGFloat(mark.width) * radius))
            // Shorter and shorter strokes over each other: the ends fade instead of being cut.
            let layers: Int = mark.kind == .wear ? 6 : 3
            cg.setStrokeColor(tones.mark(CGFloat(mark.strength) / CGFloat(layers)))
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
    private static func drawSpindleAndRim(tones: Tones, in cg: CGContext, center: CGPoint, radius: CGFloat) {
        cg.setFillColor(CGColor(gray: 0.02, alpha: 1))
        cg.fillEllipse(in: circle(center, radius * 0.026))
        cg.setStrokeColor(.token(BrandColor.cream, alpha: 0.25))  // seen on a dark cover
        cg.setLineWidth(max(1, radius * 0.004))
        cg.strokeEllipse(in: circle(center, radius * 0.026))
        cg.setStrokeColor(tones.rim(1))
        cg.setLineWidth(max(1, radius * 0.01))
        cg.strokeEllipse(in: circle(center, radius - radius * 0.005))
    }
}

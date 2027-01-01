// Pressing: the disc colour from the cover (SPEC 7.2, SPEC 19 #14). Pure, deterministic, no
// Foundation, no Accelerate. OKLab / OKLCH after Bjorn Ottosson (2020).

/// OKLab colour: `l` lightness 0...1, `a` green-red, `b` blue-yellow.
public struct OKLab: Sendable, Equatable {
    public var l: Double
    public var a: Double
    public var b: Double

    public init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    public func distance(to other: OKLab) -> Double {
        let dl = l - other.l
        let da = a - other.a
        let db = b - other.b
        return (dl * dl + da * da + db * db).squareRoot()
    }
}

/// OKLCH colour: lightness, chroma, hue in radians `[0, 2 pi)`.
public struct OKLCH: Sendable, Equatable {
    public var l: Double
    public var c: Double
    public var h: Double

    public init(l: Double, c: Double, h: Double) {
        self.l = l
        self.c = c
        self.h = h
    }

    public var hueDegrees: Double { h * 180 / Double.pi }
}

/// Gamma-encoded sRGB, components 0...1.
public struct SRGBColor: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// sRGB <-> OKLab <-> OKLCH conversions.
public enum ColorSpaces {
    public static func linear(fromSRGB value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : CoreMath.power((value + 0.055) / 1.055, 2.4)
    }

    public static func srgb(fromLinear value: Double) -> Double {
        value <= 0.0031308 ? 12.92 * value : 1.055 * CoreMath.power(value, 1 / 2.4) - 0.055
    }

    /// Linear value of each 8-bit sRGB code.
    static let linearTable: [Double] = (0..<256).map { ColorSpaces.linear(fromSRGB: Double($0) / 255) }

    public static func oklab(linearRed r: Double, green g: Double, blue b: Double) -> OKLab {
        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
        let l3 = CoreMath.cubeRoot(l)
        let m3 = CoreMath.cubeRoot(m)
        let s3 = CoreMath.cubeRoot(s)
        return OKLab(
            l: 0.2104542553 * l3 + 0.7936177850 * m3 - 0.0040720468 * s3,
            a: 1.9779984951 * l3 - 2.4285922050 * m3 + 0.4505937099 * s3,
            b: 0.0259040371 * l3 + 0.7827717662 * m3 - 0.8086757660 * s3)
    }

    public static func oklab(_ color: SRGBColor) -> OKLab {
        oklab(
            linearRed: linear(fromSRGB: color.red),
            green: linear(fromSRGB: color.green),
            blue: linear(fromSRGB: color.blue))
    }

    /// Linear sRGB components (may fall outside 0...1 for out-of-gamut colours).
    public static func linearRGB(_ lab: OKLab) -> (red: Double, green: Double, blue: Double) {
        let l3 = lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b
        let m3 = lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b
        let s3 = lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b
        let l = l3 * l3 * l3
        let m = m3 * m3 * m3
        let s = s3 * s3 * s3
        return (
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    public static func isInGamut(_ lab: OKLab, tolerance: Double = 1e-6) -> Bool {
        let rgb = linearRGB(lab)
        let low = -tolerance
        let high = 1 + tolerance
        return rgb.red >= low && rgb.red <= high && rgb.green >= low && rgb.green <= high
            && rgb.blue >= low && rgb.blue <= high
    }

    /// Gamma-encoded sRGB, each component clamped to 0...1.
    public static func srgb(_ lab: OKLab) -> SRGBColor {
        let rgb = linearRGB(lab)
        func encode(_ value: Double) -> Double {
            CoreMath.clamp(ColorSpaces.srgb(fromLinear: CoreMath.clamp(value, 0, 1)), 0, 1)
        }
        return SRGBColor(red: encode(rgb.red), green: encode(rgb.green), blue: encode(rgb.blue))
    }

    public static func lch(_ lab: OKLab) -> OKLCH {
        let c = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        let h = c > 1e-12 ? CoreMath.wrapPositive(CoreMath.angle(y: lab.b, x: lab.a)) : 0
        return OKLCH(l: lab.l, c: c, h: h)
    }

    public static func lab(_ lch: OKLCH) -> OKLab {
        OKLab(l: lch.l, a: lch.c * CoreMath.cosine(lch.h), b: lch.c * CoreMath.sine(lch.h))
    }

    /// Same lightness and hue, chroma reduced (bisection) until the colour fits sRGB.
    public static func gamutMapped(_ color: OKLCH) -> OKLCH {
        let l = CoreMath.clamp(color.l, 0, 1)
        let h = CoreMath.wrapPositive(color.h)
        let c = max(0, color.c)
        if isInGamut(lab(OKLCH(l: l, c: c, h: h))) { return OKLCH(l: l, c: c, h: h) }
        var low = 0.0
        var high = c
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if isInGamut(lab(OKLCH(l: l, c: middle, h: h))) { low = middle } else { high = middle }
        }
        return OKLCH(l: l, c: low, h: h)
    }
}

/// An 8-bit RGBA image, rows top to bottom, straight (non-premultiplied) alpha. For opaque images
/// straight and premultiplied are the same.
public struct RGBAImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.pixels = pixels
    }
}

/// What a cover gives: the record pressed for it (ADR 0061 #7), its raw dominant colour and two accents.
public struct PressingPalette: Sendable, Equatable {
    public enum Kind: String, Sendable {
        /// A coloured record or a white one.
        case pressing
        case classicBlack
    }

    /// The record: body, accent, light or dark. The only source of what the disc and the app are coloured with.
    public var record: RecordPress
    /// Raw dominant colour of the image (`nil` without usable pixels).
    public var dominant: OKLCH?
    /// Two harmonized accents of a coloured cover (the hue of the label); empty for a white or a black record.
    public var accents: [OKLCH]
    /// Read from a text that an earlier build stored: the record is pressed from that build's dominant colour, which is
    /// wrong for a white cover with a little colour. To be computed again from the cover (`needsComputing`).
    public var isOutdated: Bool

    public init(record: RecordPress, dominant: OKLCH?, accents: [OKLCH], isOutdated: Bool = false) {
        self.record = record
        self.dominant = dominant
        self.accents = accents
        self.isOutdated = isOutdated
    }

    public var kind: Kind { record.kind == .black ? .classicBlack : .pressing }
    /// Vinyl colour: the body of the house press.
    public var disc: OKLCH { record.body }

    public var discColor: SRGBColor { ColorSpaces.srgb(ColorSpaces.lab(disc)) }

    /// The black record: no cover at all (no `dominant`, the accent at rest), or a black or grey one.
    public static func classicBlack(dominant: OKLCH? = nil) -> PressingPalette {
        PressingPalette(
            record: dominant == nil ? HousePress.press(cover: nil) : HousePress.black, dominant: dominant, accents: [])
    }

    /// The white record.
    public static func latte(dominant: OKLCH) -> PressingPalette {
        PressingPalette(record: HousePress.latte, dominant: dominant, accents: [])
    }

    /// The palette of an album must be computed from its cover: there is none, or it comes from an earlier build.
    public static func needsComputing(_ palette: PressingPalette?) -> Bool { palette?.isOutdated ?? true }
}

/// How much of a cover is white and how much is black or colourless, fractions of its usable pixels.
public struct CoverShares: Sendable, Equatable {
    public var white: Double
    public var black: Double

    public init(white: Double, black: Double) {
        self.white = white
        self.black = black
    }

    public var coloured: Double { max(0, 1 - white - black) }
}

/// Cover -> palette. Deterministic: an OKLab histogram seeds a fixed number of k-means iterations
/// (no randomness), ties broken by index.
///
/// 1. Sample at most `maximumSide` x `maximumSide` pixels, skip transparent ones.
/// 2. Measure the shares of near-white and of near-black or colourless pixels (the limits of `HousePress`). A cover that is
///    mostly white gives the white record, mostly black or colourless the black one; a cover with hardly any colour,
///    the larger of the two.
/// 3. Otherwise cluster the coloured pixels; dominant = largest cluster weighted by chroma.
/// 4. The house presses the record from the dominant (`HousePress.press`); accents are lighter, chroma capped, inside sRGB.
public struct PaletteExtractor: Sendable {
    /// A cover with at least this share of near-white pixels is white.
    public static let whiteShare: Double = 0.60
    /// A cover with at least this share of near-black or colourless pixels is black.
    public static let blackShare: Double = 0.60
    /// Less coloured than this, a cover that is half white and half black is still a cover without colour.
    public static let minimumColouredShare: Double = 0.10

    public var maximumSide = 64
    public var accentLightness: ClosedRange<Double> = 0.50...0.82
    public var accentMaximumChroma = 0.14
    public var clusterCount = 5
    public var iterations = 8

    public init() {}

    /// The shares step 2 decides with; zero without usable pixels.
    public func shares(of image: RGBAImage) -> CoverShares { Self.shares(samples(of: image)) }

    public func extract(_ image: RGBAImage) -> PressingPalette {
        let points: [OKLab] = samples(of: image)
        guard !points.isEmpty else { return .classicBlack() }
        let shares: CoverShares = Self.shares(points)
        if shares.white >= Self.whiteShare { return .latte(dominant: Self.mean(of: .white, in: points)) }
        if shares.black >= Self.blackShare { return .classicBlack(dominant: Self.mean(of: .black, in: points)) }
        if shares.coloured < Self.minimumColouredShare {
            return shares.white >= shares.black
                ? .latte(dominant: Self.mean(of: .white, in: points))
                : .classicBlack(dominant: Self.mean(of: .black, in: points))
        }

        let clusters: [Cluster] = cluster(points.filter { (p: OKLab) -> Bool in Self.tone(p) == .coloured })
        guard let dominantCluster: Cluster = clusters.max(by: { (lhs: Cluster, rhs: Cluster) -> Bool in
            let left: Double = Self.score(lhs)
            let right: Double = Self.score(rhs)
            return left != right ? left < right : lhs.index > rhs.index
        }) else { return .classicBlack() }
        let dominant: OKLCH = ColorSpaces.lch(dominantCluster.center)
        let record: RecordPress = HousePress.press(cover: dominant)
        // Faint colours of every hue (a noisy grey photograph) average out to none.
        guard record.kind == .colour else { return PressingPalette(record: record, dominant: dominant, accents: []) }

        let total = clusters.reduce(0) { $0 + $1.weight }
        let candidates = clusters
            .filter { $0.index != dominantCluster.index && $0.weight >= 0.03 * total }
            .sorted { lhs, rhs in
                let left = Self.score(lhs)
                let right = Self.score(rhs)
                return left != right ? left > right : lhs.index < rhs.index
            }
        var picked: [OKLab] = []
        for candidate in candidates where picked.count < 2 {
            guard candidate.center.distance(to: dominantCluster.center) >= 0.08,
                  picked.allSatisfy({ candidate.center.distance(to: $0) >= 0.06 })
            else { continue }
            picked.append(candidate.center)
        }
        return PressingPalette(
            record: record, dominant: dominant,
            accents: harmonizedAccents(dominant: dominant, picked: picked.map { ColorSpaces.lch($0) }))
    }

    /// Two accents from up to two raw ones (synthesized from the dominant when fewer): lightness and chroma capped,
    /// mapped into sRGB.
    func harmonizedAccents(dominant: OKLCH, picked: [OKLCH]) -> [OKLCH] {
        var raw: [OKLCH] = Array(picked.prefix(2))
        let synthesized: [OKLCH] = [
            OKLCH(l: dominant.l + 0.25, c: dominant.c, h: dominant.h + 0.6),
            OKLCH(l: dominant.l + 0.12, c: dominant.c * 0.8, h: dominant.h - 0.6),
        ]
        var next = 0
        while raw.count < 2 {
            raw.append(synthesized[next])
            next += 1
        }
        return raw.map { (color: OKLCH) -> OKLCH in
            ColorSpaces.gamutMapped(OKLCH(
                l: CoreMath.clamp(color.l, accentLightness.lowerBound, accentLightness.upperBound),
                c: min(color.c, accentMaximumChroma),
                h: color.h))
        }
    }

    // MARK: Steps

    struct Cluster: Sendable {
        var index: Int
        var center: OKLab
        var weight: Double
    }

    enum Tone: Sendable {
        case white, black, coloured
    }

    static func tone(_ p: OKLab) -> Tone {
        let chroma: Double = (p.a * p.a + p.b * p.b).squareRoot()
        if p.l > HousePress.whiteLightness && chroma < HousePress.whiteChroma { return .white }
        if p.l < HousePress.blackLightness || chroma < HousePress.blackChroma { return .black }
        return .coloured
    }

    static func shares(_ points: [OKLab]) -> CoverShares {
        guard !points.isEmpty else { return CoverShares(white: 0, black: 0) }
        var white: Int = 0
        var black: Int = 0
        for p in points {
            switch tone(p) {
            case .white: white += 1
            case .black: black += 1
            case .coloured: break
            }
        }
        let count: Double = Double(points.count)
        return CoverShares(white: Double(white) / count, black: Double(black) / count)
    }

    /// Mean colour of the pixels of one tone (there must be some).
    static func mean(of wanted: Tone, in points: [OKLab]) -> OKLCH {
        var sum = OKLab(l: 0, a: 0, b: 0)
        var count: Double = 0
        for p in points where tone(p) == wanted {
            sum.l += p.l
            sum.a += p.a
            sum.b += p.b
            count += 1
        }
        guard count > 0 else { return OKLCH(l: 0, c: 0, h: 0) }
        return ColorSpaces.lch(OKLab(l: sum.l / count, a: sum.a / count, b: sum.b / count))
    }

    /// Population weighted by chroma: saturated colours count more, grey counts a third.
    static func score(_ cluster: Cluster) -> Double {
        let chroma = (cluster.center.a * cluster.center.a + cluster.center.b * cluster.center.b).squareRoot()
        return cluster.weight * (0.35 + 0.65 * min(chroma / 0.12, 1))
    }

    func samples(of image: RGBAImage) -> [OKLab] {
        guard image.width > 0, image.height > 0 else { return [] }
        let side = max(1, maximumSide)
        let stepX = max(1, (image.width + side - 1) / side)
        let stepY = max(1, (image.height + side - 1) / side)
        let table = ColorSpaces.linearTable
        var result: [OKLab] = []
        result.reserveCapacity((image.width / stepX + 1) * (image.height / stepY + 1))
        var y = 0
        while y < image.height {
            var x = 0
            while x < image.width {
                let index = (y * image.width + x) * 4
                if index + 3 < image.pixels.count && image.pixels[index + 3] >= 128 {
                    result.append(ColorSpaces.oklab(
                        linearRed: table[Int(image.pixels[index])],
                        green: table[Int(image.pixels[index + 1])],
                        blue: table[Int(image.pixels[index + 2])]))
                }
                x += stepX
            }
            y += stepY
        }
        return result
    }

    func cluster(_ points: [OKLab]) -> [Cluster] {
        // Histogram seeds: 6 lightness x 10 x 10 a/b bins over +-0.32.
        let lightnessBins = 6
        let abBins = 10
        let abRange = 0.32
        func bin(_ value: Double, low: Double, high: Double, count: Int) -> Int {
            let position = Int(((value - low) / (high - low) * Double(count)).rounded(.down))
            return min(max(position, 0), count - 1)
        }
        let binCount = lightnessBins * abBins * abBins
        var counts = [Int](repeating: 0, count: binCount)
        var sums = [OKLab](repeating: OKLab(l: 0, a: 0, b: 0), count: binCount)
        for p in points {
            let key = (bin(p.l, low: 0, high: 1, count: lightnessBins) * abBins
                + bin(p.a, low: -abRange, high: abRange, count: abBins)) * abBins
                + bin(p.b, low: -abRange, high: abRange, count: abBins)
            counts[key] += 1
            sums[key].l += p.l
            sums[key].a += p.a
            sums[key].b += p.b
        }
        let order = (0..<binCount).filter { counts[$0] > 0 }.sorted { lhs, rhs in
            counts[lhs] != counts[rhs] ? counts[lhs] > counts[rhs] : lhs < rhs
        }
        var centers: [OKLab] = []
        for key in order where centers.count < max(1, clusterCount) {
            let n = Double(counts[key])
            let mean = OKLab(l: sums[key].l / n, a: sums[key].a / n, b: sums[key].b / n)
            if centers.allSatisfy({ mean.distance(to: $0) >= 0.07 }) { centers.append(mean) }
        }
        guard !centers.isEmpty else { return [] }

        // k-means, fixed iteration count.
        var weights = [Double](repeating: 0, count: centers.count)
        for iteration in 0...max(0, iterations) {
            var accumulated = [OKLab](repeating: OKLab(l: 0, a: 0, b: 0), count: centers.count)
            weights = [Double](repeating: 0, count: centers.count)
            for p in points {
                var best = 0
                var bestDistance = Double.infinity
                for (j, center) in centers.enumerated() {
                    let d = p.distance(to: center)
                    if d < bestDistance {
                        bestDistance = d
                        best = j
                    }
                }
                accumulated[best].l += p.l
                accumulated[best].a += p.a
                accumulated[best].b += p.b
                weights[best] += 1
            }
            if iteration == iterations { break }  // last pass only measures the weights
            for j in centers.indices where weights[j] > 0 {
                centers[j] = OKLab(
                    l: accumulated[j].l / weights[j], a: accumulated[j].a / weights[j], b: accumulated[j].b / weights[j])
            }
        }
        return centers.indices
            .map { Cluster(index: $0, center: centers[$0], weight: weights[$0] / Double(points.count)) }
            .filter { $0.weight > 0 }
    }
}

/// Code-generated covers for tests and the S0.3a screen. Never real covers (SPEC 14). Each one has
/// an off-centre shape, so the label also shows the rotation.
public enum PressingFixture: String, Sendable, CaseIterable {
    case monochrome
    case white
    case black
    case vivid
    case gradient

    public func image(size: Int = 64) -> RGBAImage {
        let n = max(4, size)
        var pixels = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let u = (Double(x) + 0.5) / Double(n)
                let v = (Double(y) + 0.5) / Double(n)
                let color = rgb(u, v)
                let index = (y * n + x) * 4
                pixels[index] = color.0
                pixels[index + 1] = color.1
                pixels[index + 2] = color.2
                pixels[index + 3] = 255
            }
        }
        return RGBAImage(width: n, height: n, pixels: pixels)
    }

    private func rgb(_ u: Double, _ v: Double) -> (UInt8, UInt8, UInt8) {
        func inCircle(_ cx: Double, _ cy: Double, _ r: Double) -> Bool {
            (u - cx) * (u - cx) + (v - cy) * (v - cy) <= r * r
        }
        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> (UInt8, UInt8, UInt8) {
            let k = CoreMath.clamp(t, 0, 1)
            return (byte(a.0 + (b.0 - a.0) * k), byte(a.1 + (b.1 - a.1) * k), byte(a.2 + (b.2 - a.2) * k))
        }
        switch self {
        case .monochrome:
            // One blue hue in several lightnesses.
            if inCircle(0.68, 0.30, 0.18) { return (150, 180, 240) }
            return mix((20, 40, 110), (60, 95, 190), 0.8 * v + 0.2 * u)
        case .white:
            if u >= 0.15 && u <= 0.60 && v >= 0.70 && v <= 0.78 { return (222, 222, 220) }
            if u >= 0.15 && u <= 0.30 && v >= 0.82 && v <= 0.86 { return (190, 190, 188) }
            return (246, 246, 244)
        case .black:
            if inCircle(0.20, 0.80, 0.05) { return (235, 235, 235) }
            if u >= 0.55 && u <= 0.90 && v >= 0.15 && v <= 0.45 { return (42, 42, 44) }
            return (10, 10, 12)
        case .vivid:
            if v > 0.82 { return (250, 210, 0) }
            if inCircle(0.30, 0.35, 0.22) { return (0, 170, 160) }
            return (235, 70, 30)
        case .gradient:
            let shade = 1 - 0.25 * v
            let base = mix((90, 30, 160), (250, 140, 40), u)
            return (byte(Double(base.0) * shade), byte(Double(base.1) * shade), byte(Double(base.2) * shade))
        }
    }

    private func byte(_ value: Double) -> UInt8 {
        UInt8(CoreMath.clamp(value.rounded(), 0, 255))
    }
}

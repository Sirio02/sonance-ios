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

/// Dominant colour, two accents and the harmonized disc colour.
public struct PressingPalette: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case pressing
        case classicBlack
    }

    public var kind: Kind
    /// Raw dominant colour of the image (`nil` without usable pixels).
    public var dominant: OKLCH?
    /// Harmonized disc colour: dark and readable, no neon, inside sRGB.
    public var disc: OKLCH
    /// Two harmonized accents (label ring, progress, Aura).
    public var accents: [OKLCH]

    public init(kind: Kind, dominant: OKLCH?, disc: OKLCH, accents: [OKLCH]) {
        self.kind = kind
        self.dominant = dominant
        self.disc = disc
        self.accents = accents
    }

    public var discColor: SRGBColor { ColorSpaces.srgb(ColorSpaces.lab(disc)) }
    public var accentColors: [SRGBColor] { accents.map { ColorSpaces.srgb(ColorSpaces.lab($0)) } }

    /// "Nero classico": no cover, or a cover without usable colour.
    public static func classicBlack(dominant: OKLCH? = nil) -> PressingPalette {
        PressingPalette(
            kind: .classicBlack, dominant: dominant,
            disc: OKLCH(l: 0.17, c: 0, h: 0),
            accents: [OKLCH(l: 0.62, c: 0, h: 0), OKLCH(l: 0.80, c: 0, h: 0)])
    }
}

/// Cover -> palette. Deterministic: an OKLab histogram seeds a fixed number of k-means iterations
/// (no randomness), ties broken by index.
///
/// 1. Sample at most `maximumSide` x `maximumSide` pixels, skip transparent ones.
/// 2. Discard near-white and near-black pixels, unless almost nothing else is left (monochrome).
/// 3. Cluster; dominant = largest cluster weighted by chroma (a small saturated area can beat a
///    large grey one only when it is large enough).
/// 4. Low chroma -> classic black. Otherwise harmonize in OKLCH: cap the disc lightness (dark,
///    readable) and chroma (no neon), map into sRGB; accents lighter, capped too.
public struct PaletteExtractor: Sendable {
    public var maximumSide = 64
    public var discLightness: ClosedRange<Double> = 0.20...0.40
    public var discMaximumChroma = 0.11
    public var accentLightness: ClosedRange<Double> = 0.50...0.82
    public var accentMaximumChroma = 0.14
    /// Below this dominant chroma the disc is classic black.
    public var minimumChroma = 0.035
    public var clusterCount = 5
    public var iterations = 8

    public init() {}

    public func extract(_ image: RGBAImage) -> PressingPalette {
        let points = samples(of: image)
        guard !points.isEmpty else { return .classicBlack() }
        var kept = points.filter { !Self.isNearWhite($0) && !Self.isNearBlack($0) }
        if Double(kept.count) < max(8, 0.03 * Double(points.count)) { kept = points }

        let clusters = cluster(kept)
        guard let dominantCluster = clusters.max(by: { lhs, rhs in
            let left = Self.score(lhs)
            let right = Self.score(rhs)
            return left != right ? left < right : lhs.index > rhs.index
        }) else { return .classicBlack() }
        let dominant = ColorSpaces.lch(dominantCluster.center)
        guard dominant.c >= minimumChroma else { return .classicBlack(dominant: dominant) }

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
        return harmonized(dominant: dominant, accents: picked.map { ColorSpaces.lch($0) })
    }

    /// The pressing of a single colour (Impostazioni → Giradischi → Colore fisso, slice 5.1): harmonized exactly as
    /// a cover whose dominant is `seed` and that has no distinct accents.
    public func palette(seed: OKLCH) -> PressingPalette {
        harmonized(dominant: seed, accents: [])
    }

    /// Disc and accents from the dominant and up to two raw accents (synthesized from the dominant when fewer):
    /// lightness and chroma capped, mapped into sRGB.
    func harmonized(dominant: OKLCH, accents picked: [OKLCH]) -> PressingPalette {
        let disc = ColorSpaces.gamutMapped(OKLCH(
            l: CoreMath.clamp(dominant.l, discLightness.lowerBound, discLightness.upperBound),
            c: min(dominant.c, discMaximumChroma),
            h: dominant.h))
        var raw = Array(picked.prefix(2))
        let synthesized = [
            OKLCH(l: dominant.l + 0.25, c: dominant.c, h: dominant.h + 0.6),
            OKLCH(l: dominant.l + 0.12, c: dominant.c * 0.8, h: dominant.h - 0.6),
        ]
        var next = 0
        while raw.count < 2 {
            raw.append(synthesized[next])
            next += 1
        }
        let accents = raw.map { color in
            ColorSpaces.gamutMapped(OKLCH(
                l: CoreMath.clamp(color.l, accentLightness.lowerBound, accentLightness.upperBound),
                c: min(color.c, accentMaximumChroma),
                h: color.h))
        }
        return PressingPalette(kind: .pressing, dominant: dominant, disc: disc, accents: accents)
    }

    // MARK: Steps

    struct Cluster: Sendable {
        var index: Int
        var center: OKLab
        var weight: Double
    }

    static func isNearWhite(_ p: OKLab) -> Bool {
        p.l > 0.90 && (p.a * p.a + p.b * p.b).squareRoot() < 0.05
    }

    static func isNearBlack(_ p: OKLab) -> Bool { p.l < 0.16 }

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

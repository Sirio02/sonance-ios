// The patina of a record (I-05, ADR 0050 #8): tiny marks that grow with the listens of a track. Pure and
// deterministic: the same track with the same listens always has the same marks, more listens keep them and add some.

/// One mark on the vinyl: a line that runs from (`radius`, `angle`) to (`radius` + `drift`, `angle` + `sweep`), turning
/// around the centre. Lengths are fractions of the disc radius, angles radians.
public struct PatinaMark: Equatable, Sendable {
    public enum Kind: Sendable {
        /// A fine scratch along the grooves.
        case hairline
        /// A short one across them (the paper sleeve).
        case scuff
        /// A broad, very faint arc where the vinyl has lost some of its gloss.
        case wear
    }

    public var kind: Kind
    public var radius: Double
    public var angle: Double
    public var sweep: Double
    public var drift: Double
    public var width: Double
    /// Opacity of the mark, 0...1: light on a dark record, ink on a white one. Doubled in slice 10.6c: at the first values
    /// nobody had ever noticed the wear.
    public var strength: Double
}

/// The patina of one track. There is none below the first threshold.
public struct DiscPatina: Equatable, Sendable {
    /// Listens at which each level starts: visible from 10, complete at 200, evenly spaced on a logarithmic scale. Few
    /// levels, so the texture cache keeps working.
    public static let thresholds: [Int] = [10, 18, 33, 60, 110, 200]
    /// Marks on the disc at each level.
    static let markCounts: [Int] = [10, 17, 25, 35, 45, 56]

    /// The marks stay inside these radii: clear of the label (0.335) and of the rim.
    public static let innerRadius: Double = 0.37
    public static let outerRadius: Double = 0.965

    /// Which marks: the track.
    public let seed: UInt64
    /// How many: 1...`thresholds.count`.
    public let level: Int

    /// Nil at level 0: a clean disc.
    public init?(trackID: Int64, level: Int) {
        guard level > 0 else { return nil }
        seed = UInt64(bitPattern: trackID)
        self.level = min(level, Self.thresholds.count)
    }

    /// 0 = clean.
    public static func level(listens: Int) -> Int {
        thresholds.prefix(while: { (start: Int) -> Bool in listens >= start }).count
    }

    public var marks: [PatinaMark] {
        (0..<Self.markCounts[level - 1]).map { (index: Int) -> PatinaMark in Self.mark(index, seed: seed) }
    }

    /// Every mark has its own random numbers, so it does not depend on how many there are.
    private static func mark(_ index: Int, seed: UInt64) -> PatinaMark {
        var random = PatinaRandom(seed: seed, index: index)
        let angle: Double = random.unit() * CoreMath.twoPi
        let place: Double = random.unit().squareRoot()  // as dense near the rim as near the label
        let size: Double = random.unit()
        let slant: Double = random.unit() * 2 - 1
        let light: Double = random.unit()
        let kind: PatinaMark.Kind
        let sweep: Double
        let drift: Double
        let width: Double
        let strength: Double
        switch index % 8 {
        case 3:
            kind = .scuff
            sweep = 0.02 + 0.10 * size
            drift = (slant < 0 ? -1 : 1) * (0.02 + 0.06 * abs(slant))
            width = 0.0018 + 0.0008 * light
            strength = 0.20 + 0.16 * light
        case 7:
            kind = .wear
            sweep = 0.5 + 0.9 * size
            drift = 0
            width = 0.012 + 0.018 * light
            strength = 0.040 + 0.030 * (1 - light)
        default:
            kind = .hairline
            sweep = 0.06 + 0.55 * size * size  // mostly short
            drift = 0.004 * slant
            width = 0.0018 + 0.0014 * light
            strength = 0.30 + 0.30 * light
        }
        let margin: Double = width / 2 + abs(drift)
        let low: Double = innerRadius + margin
        let high: Double = outerRadius - margin
        return PatinaMark(
            kind: kind, radius: low + (high - low) * place, angle: angle, sweep: sweep, drift: drift, width: width,
            strength: strength)
    }
}

/// SplitMix64, started anew for each mark.
private struct PatinaRandom {
    private var state: UInt64

    init(seed: UInt64, index: Int) {
        var mixer = PatinaRandom(state: seed)
        state = mixer.next() &+ UInt64(truncatingIfNeeded: index) &* 0xD1B5_4A32_D192_ED03
    }

    private init(state: UInt64) { self.state = state }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in `[0, 1)`.
    mutating func unit() -> Double { Double(next() >> 11) * 0x1.0p-53 }
}

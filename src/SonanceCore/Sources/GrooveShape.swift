import Foundation

/// The volume of a track wound on its record (I-01, ADR 0058): what the disc's texture is drawn from, and where «now» is
/// on it. Pure. Lengths are fractions of the disc radius, angles radians, clockwise.
public struct GrooveShape: Equatable, Sendable {
    /// The groove runs from here (start of the track) to `innerRadius` (its end), clear of the rim and of the label.
    public static let outerRadius: Double = 0.955
    public static let innerRadius: Double = 0.40
    /// One turn at 33 1/3 rpm.
    static let secondsPerTurn: Double = 1.8
    /// Few turns look like stripes, many are thinner than a pixel of the texture: outside these the spiral is drawn wider or
    /// tighter than the real one.
    static let turnRange: ClosedRange<Double> = 40...140
    /// How far below its loud parts a track is still drawn: a track that hardly changes keeps some contrast and does not
    /// blow up its noise, one with long silences does not lose the rest.
    static let decibelRange: ClosedRange<Double> = 12...36

    /// Volume over the track, evenly spaced: 0 = quiet for this track, 255 = its loud parts. Never empty.
    public let levels: [UInt8]
    public let turns: Double

    /// Levels as they were stored; nil when there are none.
    public init?(levels: [UInt8], seconds: Double) {
        guard !levels.isEmpty, seconds > 0, seconds.isFinite else { return nil }
        self.levels = levels
        turns = min(max(seconds / Self.secondsPerTurn, Self.turnRange.lowerBound), Self.turnRange.upperBound)
    }

    /// From the RMS of each stretch of the track, 1 = full scale; nil for silence.
    public init?(rms: [Float], seconds: Double) {
        let decibels: [Double] = rms.map { (value: Float) -> Double in
            value.isFinite && value > 1e-5 ? 20 * log10(Double(value)) : -100
        }
        let audible: [Double] = decibels.filter { (value: Double) -> Bool in value > -70 }.sorted()
        guard !audible.isEmpty else { return nil }
        // Not the extremes: one drum hit or one fade must not decide for the whole track.
        let loud: Double = audible[Int(Double(audible.count - 1) * 0.97)]
        let quiet: Double = audible[Int(Double(audible.count - 1) * 0.05)]
        let range: Double = min(max(loud - quiet, Self.decibelRange.lowerBound), Self.decibelRange.upperBound)
        self.init(
            levels: decibels.map { (value: Double) -> UInt8 in
                UInt8((min(max((value - loud) / range + 1, 0), 1) * 255).rounded())
            },
            seconds: seconds)
    }

    /// The shape of what is left of a track of `fileMs` once cut (ADR 0064): this one is the whole file's. The volumes stay
    /// those of the whole track; only the length of the groove changes.
    public func part(_ trim: TrackTrim, fileMs: Int) -> GrooveShape {
        guard !trim.isWhole, fileMs > 0 else { return self }
        let played: Int = trim.playedMs(fileMs: fileMs)
        guard played < fileMs else { return self }
        let scale: Double = Double(levels.count) / Double(fileMs)
        let first: Int = min(Int(Double(trim.offsetMs) * scale), levels.count - 1)
        let count: Int = max(1, Int((Double(played) * scale).rounded()))
        let kept: [UInt8] = Array(levels[first..<min(first + count, levels.count)])
        return GrooveShape(levels: kept, seconds: Double(played) / 1_000) ?? self
    }

    /// The volume, 0...1, under the point at `radius` and `angle`: the nearest turn of the spiral. Nil outside the groove.
    /// The spiral winds against the rotation, as on a record: the needle stays still while the disc turns clockwise.
    public func level(radius: Double, angle: Double) -> Double? {
        guard radius <= Self.outerRadius, radius >= Self.innerRadius else { return nil }
        let turn: Double = angle / (2 * Double.pi)
        let phase: Double = turn.rounded(.up) - turn  // 0..<1
        let across: Double = (Self.outerRadius - radius) / (Self.outerRadius - Self.innerRadius) * turns
        let along: Double = (across - phase).rounded() + phase
        let place: Double = min(max(along / turns, 0), 1) * Double(levels.count - 1)
        let index: Int = Int(place)
        let next: Int = min(index + 1, levels.count - 1)
        let part: Double = place - Double(index)
        return (Double(levels[index]) * (1 - part) + Double(levels[next]) * part) / 255
    }

    /// The circle on «now» at `radius` around the origin, as a hand draws it (ADR 0061 #9): closed here, drawn up to
    /// `nowLength` of its length.
    public static func nowCircle(radius: Double) -> [HandPoint] {
        HandLine.blob(center: HandPoint(x: 0, y: 0), radius: radius, phase: 0.9, rough: 0.22, points: 18)
    }

    public static let nowLength: Double = 0.99

    /// Where the needle is after `fraction` of the track.
    public static func radius(at fraction: Double) -> Double {
        let part: Double = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return outerRadius - (outerRadius - innerRadius) * part
    }
}

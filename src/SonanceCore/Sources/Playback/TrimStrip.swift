// The two strips of the page "Taglia" (slice 10.6b, docs/DESIGN.md "Taglia"): the whole track on the width of the page, and
// the seconds around a cut under a needle that stays still. Points, y-down, the line around y = 0; file time in
// milliseconds. Pure, no Foundation. The rules of a cut are in `TrackTrim`.

/// One of the two cuts.
public enum TrimSide: String, Sendable, Hashable, CaseIterable {
    case start
    case end
}

/// Time to place and back, along a strip.
public struct TrimScale: Sendable, Equatable {
    public let pointsPerSecond: Double
    /// Where the first instant of the file stands.
    public let origin: Double

    /// The whole file between two margins of `inset`.
    public static func whole(width: Double, inset: Double, fileMs: Int) -> TrimScale {
        let room: Double = max(width - inset * 2, 0)
        return TrimScale(pointsPerSecond: fileMs > 0 ? room * 1_000 / Double(fileMs) : 0, origin: inset)
    }

    /// `ms` under a needle in the middle.
    public static func needle(width: Double, atMs ms: Int) -> TrimScale {
        let scale: Double = TrimStrip.closePointsPerSecond
        return TrimScale(pointsPerSecond: scale, origin: width / 2 - Double(ms) / 1_000 * scale)
    }

    public func x(ms: Int) -> Double { origin + Double(ms) / 1_000 * pointsPerSecond }

    public func ms(x: Double) -> Int {
        guard pointsPerSecond > 0, x.isFinite else { return 0 }
        return Int(CoreMath.clamp((x - origin) / pointsPerSecond * 1_000, -1e9, 1e9).rounded())
    }
}

/// A second marked above the close strip.
public struct TrimTick: Sendable, Equatable {
    public let second: Int
    /// From the start of its piece.
    public let x: Double
    /// Longer, with its time under it.
    public let isLabelled: Bool
}

public enum TrimStrip {
    /// A tenth of a second is 2.8 points: a place the eye can choose.
    public static let closePointsPerSecond: Double = 28
    /// The close strip is drawn in pieces of this length, only those in sight.
    public static let pieceSeconds: Int = 10
    /// How far from a handle a finger still takes it: more than half of a 44 pt target.
    public static let reach: Double = 30
    /// What "Ascolta l'inizio" and "Ascolta la fine" play.
    public static let trialMs: Int = 5_000

    // MARK: The cut

    /// Where a side stands, in file time.
    public static func place(of side: TrimSide, in trim: TrackTrim, fileMs: Int) -> Int {
        switch side {
        case .start: return trim.offsetMs
        case .end: return min(trim.endMs ?? fileMs, fileMs)
        }
    }

    /// The part of the file a trial plays: the first seconds after the start, or the last ones before the end.
    public static func trial(of side: TrimSide, in trim: TrackTrim, fileMs: Int) -> Range<Int> {
        let start: Int = place(of: .start, in: trim, fileMs: fileMs)
        let end: Int = max(place(of: .end, in: trim, fileMs: fileMs), start)
        switch side {
        case .start: return start..<min(start + trialMs, end)
        case .end: return max(end - trialMs, start)..<end
        }
    }

    // MARK: The finger

    /// The handle a finger at `x` takes; nil when it is far from both. Outside the two it is always the one on that side: on a
    /// long track they may almost touch.
    public static func side(at x: Double, start: Double, end: Double, chosen: TrimSide) -> TrimSide? {
        let toStart: Double = abs(x - start)
        let toEnd: Double = abs(x - end)
        guard min(toStart, toEnd) <= reach else { return nil }
        if x <= start { return .start }
        if x >= end { return .end }
        if toStart == toEnd { return chosen }
        return toStart < toEnd ? .start : .end
    }

    /// Whether a move reaches or passes a whole second; leaving one does not count.
    public static func meetsSecond(from old: Int, to new: Int) -> Bool {
        if new > old { return floorSecond(new) > floorSecond(old) }
        return floorSecond(-new) > floorSecond(-old)
    }

    private static func floorSecond(_ ms: Int) -> Int { ms >= 0 ? ms / 1_000 : -((999 - ms) / 1_000) }

    // MARK: Text

    /// "3:55,9", as the chips and the bubble say it.
    public static func clock(ms: Int) -> String {
        let tenths: Int = max(ms, 0) / 100
        let seconds: Int = tenths / 10 % 60
        return "\(tenths / 600):" + (seconds < 10 ? "0" : "") + "\(seconds),\(tenths % 10)"
    }

    /// "3:55", under a mark of the close strip.
    public static func minute(second: Int) -> String {
        let rest: Int = max(second, 0) % 60
        return "\(max(second, 0) / 60):" + (rest < 10 ? "0" : "") + "\(rest)"
    }

    // MARK: The pieces of the close strip

    /// The pieces to draw with `ms` under the needle: those in sight and what hangs out of them.
    public static func pieces(around ms: Int, width: Double, fileMs: Int) -> Range<Int> {
        guard fileMs > 0, width > 0, width.isFinite else { return 0..<0 }
        let half: Double = width / 2 / closePointsPerSecond + 1
        let at: Double = Double(ms) / 1_000
        let last: Int = fileMs / 1_000 / pieceSeconds
        func piece(_ second: Double) -> Int {
            let index: Double = (second / Double(pieceSeconds)).rounded(.down)
            return Int(CoreMath.clamp(index, 0, Double(last)))
        }
        return piece(at - half)..<(piece(at + half) + 1)
    }

    public static func ticks(inPiece piece: Int, fileMs: Int) -> [TrimTick] {
        let first: Int = piece * pieceSeconds
        var ticks: [TrimTick] = []
        for second in first..<(first + pieceSeconds) where second >= 0 && second * 1_000 <= fileMs {
            ticks.append(TrimTick(
                second: second, x: Double(second - first) * closePointsPerSecond, isLabelled: second % 5 == 0))
        }
        return ticks
    }
}

/// The track as one line that swings: wide where it is loud, straight where it is silent. The same line on both strips.
public struct TrimWave: Sendable, Equatable {
    /// Between two turns of the line on the whole strip.
    static let wholeStep: Double = 2.6
    /// How far the loud parts swing from the middle.
    public static let wholeHeight: Double = 52
    public static let closeHeight: Double = 38

    /// 0 = silence, 1 = the loud parts, evenly spaced over the file. Empty: not read, a straight line.
    public let levels: [Double]

    public static let flat: TrimWave = TrimWave(rms: [])

    /// `rms`: the volume of each stretch of the file, 1 = full scale.
    public init(rms: [Float]) {
        let heard: [Float] = rms.filter { (value: Float) -> Bool in value.isFinite && value > SilenceFinder.threshold }.sorted()
        guard !heard.isEmpty else {
            levels = [Double](repeating: 0, count: rms.count)
            return
        }
        // Not the loudest: one hit must not flatten the rest.
        let loud: Double = Double(heard[Int(Double(heard.count - 1) * 0.97)])
        levels = rms.map { (value: Float) -> Double in
            guard value.isFinite, value > SilenceFinder.threshold else { return 0 }
            // The ear hears a quiet part louder than its share of the wave.
            return CoreMath.power(min(Double(value) / loud, 1), 0.7)
        }
    }

    /// The turns of the line over the whole file, from x = 0 to `width`.
    public func whole(width: Double) -> [HandPoint] {
        guard width > 0, width.isFinite else { return [] }
        let count: Int = max(Int(width / TrimWave.wholeStep), 1)
        var points: [HandPoint] = []
        points.reserveCapacity(count + 1)
        for index in 0...count {
            let from: Double = (Double(index) - 0.5) / Double(count)
            let to: Double = (Double(index) + 0.5) / Double(count)
            points.append(HandPoint(
                x: width * Double(index) / Double(count),
                y: TrimWave.turn(index) * mean(from: from, to: to) * TrimWave.wholeHeight))
        }
        return points
    }

    /// The turns of one piece of the close strip, from the start of the piece. A piece begins on the point where the one before
    /// it ends, so the line has no gap.
    public func piece(_ piece: Int, fileMs: Int) -> [HandPoint] {
        let start: Double = Double(piece * TrimStrip.pieceSeconds)
        let seconds: Double = Double(fileMs) / 1_000
        guard piece >= 0, start < seconds else { return [] }
        let scale: Double = TrimStrip.closePointsPerSecond
        let stop: Double = start + Double(TrimStrip.pieceSeconds)
        guard !levels.isEmpty else {
            return [HandPoint(x: 0, y: 0), HandPoint(x: (min(stop, seconds) - start) * scale, y: 0)]
        }
        let stretch: Double = seconds / Double(levels.count)
        let first: Int = point(from: start, stretch: stretch)
        let last: Int = point(from: stop, stretch: stretch)
        guard last > first else { return [] }
        return (first...last).map { (index: Int) -> HandPoint in
            if index == 0 { return HandPoint(x: 0, y: 0) }
            if index > levels.count { return HandPoint(x: (seconds - start) * scale, y: 0) }
            return HandPoint(
                x: ((Double(index) - 0.5) * stretch - start) * scale,
                y: TrimWave.turn(index) * levels[index - 1] * TrimWave.closeHeight)
        }
    }

    /// The points of the close line: 0 is the start of the file, then the middle of every stretch, then the end. This is the
    /// first one at `second` or after it.
    private func point(from second: Double, stretch: Double) -> Int {
        guard second > 0 else { return 0 }
        return Int(min((second / stretch + 0.5).rounded(.up), Double(levels.count + 1)))
    }

    private static func turn(_ index: Int) -> Double { index % 2 == 0 ? 1 : -1 }

    /// The mean level between two fractions of the file, at least of one stretch.
    private func mean(from: Double, to: Double) -> Double {
        guard !levels.isEmpty else { return 0 }
        let count: Double = Double(levels.count)
        let first: Int = Int(CoreMath.clamp((from * count).rounded(.down), 0, count - 1))
        let end: Int = max(Int(CoreMath.clamp((to * count).rounded(.up), 0, count)), first + 1)
        var total: Double = 0
        for index in first..<end { total += levels[index] }
        return total / Double(end - first)
    }
}

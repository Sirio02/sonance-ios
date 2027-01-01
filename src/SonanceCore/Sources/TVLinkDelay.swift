// How much later than the phone the television sounds (docs/design/tv-link.md, "The delay"), and the small tools of the
// link's measures. Pure, no Foundation. Clocks are nanoseconds.

/// A frame of the stream and when the phone's own output reaches it.
public struct TVLinkAnchor: Sendable, Equatable {
    public var frame: UInt64
    /// The phone's clock.
    public var clock: UInt64

    public init(frame: UInt64, clock: UInt64) {
        self.frame = frame
        self.clock = clock
    }
}

public enum TVLinkDelay {
    /// The system's ticks as nanoseconds (`numerator / denominator` is the system's own ratio).
    public static func nanoseconds(ticks: UInt64, numerator: UInt32, denominator: UInt32) -> UInt64 {
        guard denominator > 0, numerator != denominator else { return ticks }
        let product: (high: UInt64, low: UInt64) = ticks.multipliedFullWidth(by: UInt64(numerator))
        guard product.high < UInt64(denominator) else { return UInt64.max }
        return UInt64(denominator).dividingFullWidth((product.high, product.low)).quotient
    }

    /// The television's clock minus the phone's, from one ping: the television answered half way between `sent` and
    /// `received`.
    public static func clockOffset(sent: UInt64, received: UInt64, television: UInt64) -> Int64 {
        let middle: UInt64 = sent &+ (received &- sent) / 2
        return Int64(bitPattern: television &- middle)
    }

    /// When the phone's own output reaches `frame`, on the phone's clock.
    public static func phoneTime(of frame: UInt64, anchor: TVLinkAnchor, sampleRate: Double) -> Int64 {
        let base: Int64 = Int64(bitPattern: anchor.clock)
        guard sampleRate > 0 else { return base }
        let frames: Int64 = Int64(bitPattern: frame &- anchor.frame)
        let distance: Double = Double(frames) / sampleRate * 1_000_000_000
        guard abs(distance) < 1e18 else { return base }
        return base &+ Int64(distance.rounded())
    }

    /// Milliseconds from the phone's own time of `playedFrame` to the television's.
    public static func milliseconds(
        playedFrame: UInt64, televisionClock: UInt64, clockOffset: Int64, anchor: TVLinkAnchor, sampleRate: Double
    ) -> Double {
        let heard: Int64 = Int64(bitPattern: televisionClock) &- clockOffset
        let own: Int64 = phoneTime(of: playedFrame, anchor: anchor, sampleRate: sampleRate)
        return Double(heard &- own) / 1_000_000
    }

    /// Between two reports of the television the sound went on without a stop: only then its clock and its frame tell the
    /// delay (in a pause the clock runs and the frame does not).
    public static func isSteady(from earlier: TVLinkStats, to later: TVLinkStats, sampleRate: Double) -> Bool {
        guard let first: UInt64 = earlier.playedFrame, let last: UInt64 = later.playedFrame, last > first,
            later.clock > earlier.clock, sampleRate > 0
        else { return false }
        let expected: Double = Double(later.clock - earlier.clock) / 1_000_000_000 * sampleRate
        let ratio: Double = Double(last - first) / expected
        return ratio > 0.9 && ratio < 1.1
    }

    /// An angle as the link carries it: 0 up to 360, never 360.
    public static func wrappedDegrees(_ degrees: Double) -> Float {
        guard degrees.isFinite else { return 0 }
        var value: Double = degrees.truncatingRemainder(dividingBy: 360)
        if value < 0 { value += 360 }
        let angle: Float = Float(value)
        return angle >= 360 ? 0 : angle
    }
}

/// The anchors of the last seconds: what the television plays now left the phone a moment ago, maybe before a pause, and
/// only the anchor of that moment tells when.
public struct TVLinkAnchorHistory: Sendable {
    private var anchors: [TVLinkAnchor] = []
    /// The newest one, also when it is too near to the last one kept: after a pause it is the only right one.
    public private(set) var latest: TVLinkAnchor?
    private let capacity: Int
    /// Frames between two anchors kept.
    private let spacing: UInt64

    public init(capacity: Int = 128, spacing: UInt64 = 2_400) {
        self.capacity = max(1, capacity)
        self.spacing = spacing
    }

    public mutating func add(_ anchor: TVLinkAnchor) {
        latest = anchor
        if let last: TVLinkAnchor = anchors.last {
            if anchor.frame < last.frame {
                anchors.removeAll(keepingCapacity: true)  // another stream
            } else if anchor.frame - last.frame < spacing {
                return
            }
        }
        if anchors.count == capacity { anchors.removeFirst() }
        anchors.append(anchor)
    }

    /// The newest anchor not after `frame`, else the oldest one.
    public func anchor(for frame: UInt64) -> TVLinkAnchor? {
        if let latest: TVLinkAnchor = latest, latest.frame <= frame { return latest }
        return anchors.last { (anchor: TVLinkAnchor) -> Bool in anchor.frame <= frame } ?? anchors.first
    }

    public mutating func reset() {
        latest = nil
        anchors.removeAll(keepingCapacity: true)
    }
}

/// The distance between the two clocks from the latest pings: the one with the shortest round trip is the most exact.
public struct TVLinkClock: Sendable {
    private struct Sample: Sendable {
        let roundTrip: UInt64
        let offset: Int64
    }

    private var samples: [Sample] = []
    private let capacity: Int

    public init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    public mutating func add(sent: UInt64, received: UInt64, television: UInt64) {
        guard received >= sent else { return }
        if samples.count == capacity { samples.removeFirst() }
        samples.append(
            Sample(
                roundTrip: received - sent,
                offset: TVLinkDelay.clockOffset(sent: sent, received: received, television: television)))
    }

    /// Of the last ping, milliseconds.
    public var roundTripMilliseconds: Double? {
        return samples.last.map { (sample: Sample) -> Double in Double(sample.roundTrip) / 1_000_000 }
    }

    /// The television's clock minus the phone's.
    public var offset: Int64? {
        return samples.min { (a: Sample, b: Sample) -> Bool in a.roundTrip < b.roundTrip }?.offset
    }
}

/// Least, mean and most of a measure.
public struct TVLinkSpread: Sendable, Equatable {
    public private(set) var count: Int = 0
    public private(set) var latest: Double = 0
    public private(set) var least: Double = 0
    public private(set) var most: Double = 0
    private var sum: Double = 0

    public init() {}

    public var mean: Double { count == 0 ? 0 : sum / Double(count) }

    public mutating func add(_ value: Double) {
        guard value.isFinite else { return }
        least = count == 0 ? value : min(least, value)
        most = count == 0 ? value : max(most, value)
        latest = value
        sum += value
        count += 1
    }
}

/// A counter of the television over a whole session: it may start again from 0 with a new stream.
public struct TVLinkCounter: Sendable, Equatable {
    public private(set) var total: UInt64 = 0
    private var last: UInt32 = 0

    public init() {}

    public mutating func read(_ value: UInt32) {
        total += UInt64(value >= last ? value - last : value)
        last = value
    }
}

/// What the user types when the television is not found by itself.
public struct TVLinkAddress: Sendable, Equatable {
    public let host: String
    public let port: UInt16

    /// "host" or "host:port"; nil when it cannot be either.
    public init?(_ typed: String) {
        let text: String = String(typed.filter { (c: Character) -> Bool in !c.isWhitespace })
        let parts: [Substring] = text.split(separator: ":", omittingEmptySubsequences: false)
        guard let first: Substring = parts.first, !first.isEmpty, parts.count <= 2 else { return nil }
        if parts.count == 2 {
            guard let port: UInt16 = UInt16(parts[1]), port > 0 else { return nil }
            self.port = port
        } else {
            self.port = TVLinkCodec.port
        }
        host = String(first)
    }
}

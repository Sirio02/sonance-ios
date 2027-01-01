// The touch-batch markers one `ScratchKernel.drain` consumed (ADR 0007 latency samples), in inline
// storage: no allocation, no reference, safe on the render thread. No Foundation.

/// Up to `capacity` marker timestamps in drain (ring) order, oldest first, plus the number of
/// markers drained beyond that. When a drain sees more markers than fit, the oldest ones are
/// kept: they have the largest latency, so the statistics stay conservative.
public struct TouchBatchTimestamps: Sendable {
    /// Markers stored per drain. A computed constant (no static storage to initialize).
    public static var capacity: Int { 8 }

    /// Timestamps stored, `0...capacity`.
    public private(set) var count: Int
    /// Finite markers drained after the storage was full (not stored).
    public private(set) var overflow: Int

    private var t0: Double, t1: Double, t2: Double, t3: Double
    private var t4: Double, t5: Double, t6: Double, t7: Double

    public init() {
        count = 0
        overflow = 0
        t0 = 0; t1 = 0; t2 = 0; t3 = 0
        t4 = 0; t5 = 0; t6 = 0; t7 = 0
    }

    /// Every marker the drain consumed: `count + overflow`.
    public var total: Int { count &+ overflow }

    /// The `index`-th stored timestamp (0 = oldest); NaN outside `0..<count`.
    public subscript(index: Int) -> Double {
        guard index >= 0, index < count else { return .nan }
        switch index {
        case 0: return t0
        case 1: return t1
        case 2: return t2
        case 3: return t3
        case 4: return t4
        case 5: return t5
        case 6: return t6
        default: return t7
        }
    }

    /// Stores `timestamp` if there is room, otherwise counts it in `overflow`.
    public mutating func append(_ timestamp: Double) {
        switch count {
        case 0: t0 = timestamp
        case 1: t1 = timestamp
        case 2: t2 = timestamp
        case 3: t3 = timestamp
        case 4: t4 = timestamp
        case 5: t5 = timestamp
        case 6: t6 = timestamp
        case 7: t7 = timestamp
        default:
            overflow &+= 1
            return
        }
        count += 1
    }

    /// Starts a new drain.
    public mutating func removeAll() {
        count = 0
        overflow = 0
    }
}

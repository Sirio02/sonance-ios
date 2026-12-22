// Which lyric line is sung at a given time (slice 6.3). Pure: the caller owns the clock. The
// user's per-track offset is positive when the text must come later (the opposite of the LRC `[offset:]` tag, which
// the parser has already applied).

public struct LyricsTimeline: Sendable, Equatable {
    /// In time order.
    public let lines: [LyricLine]

    public init(lines: [LyricLine]) {
        // The search needs time order; equal times keep the given order.
        self.lines = lines.enumerated().sorted { (a, b) -> Bool in
            (a.element.startMs, a.offset) < (b.element.startMs, b.offset)
        }.map { (item) -> LyricLine in item.element }
    }

    /// The line on screen at `atMs` of the track, the last one among equal stamps; nil before the first.
    public func activeIndex(atMs: Int, offsetMs: Int) -> Int? {
        let started: Int = count(startedBy: LyricsTimeline.minus(atMs, offsetMs))
        return started == 0 ? nil : started - 1
    }

    /// The track time at which line `index` starts, never below 0. Nil for an index out of range.
    public func seekMs(forLine index: Int, offsetMs: Int) -> Int? {
        guard lines.indices.contains(index) else { return nil }
        return max(0, LyricsTimeline.plus(lines[index].startMs, offsetMs))
    }

    /// The first track time after `afterMs` at which the active line changes, for a caller that sleeps instead of
    /// polling. Nil when the last line is already on screen.
    public func nextChangeMs(afterMs: Int, offsetMs: Int) -> Int? {
        let next: Int = count(startedBy: LyricsTimeline.minus(afterMs, offsetMs))
        guard next < lines.count else { return nil }
        return LyricsTimeline.plus(lines[next].startMs, offsetMs)
    }

    // MARK: - Private

    /// How many lines start at or before `timeMs` (binary search).
    private func count(startedBy timeMs: Int) -> Int {
        var low: Int = 0
        var high: Int = lines.count
        while low < high {
            let middle: Int = low + (high - low) / 2
            if lines[middle].startMs <= timeMs {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// Saturating: times and offsets come from stored or downloaded values.
    private static func plus(_ a: Int, _ b: Int) -> Int {
        let result: (partialValue: Int, overflow: Bool) = a.addingReportingOverflow(b)
        if result.overflow { return b > 0 ? Int.max : Int.min }
        return result.partialValue
    }

    private static func minus(_ a: Int, _ b: Int) -> Int {
        let result: (partialValue: Int, overflow: Bool) = a.subtractingReportingOverflow(b)
        if result.overflow { return b < 0 ? Int.max : Int.min }
        return result.partialValue
    }
}

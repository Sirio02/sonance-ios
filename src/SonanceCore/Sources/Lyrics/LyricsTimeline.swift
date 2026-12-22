// Which lyric line is sung at a given time, and how far into it (slice 6.3). Pure: the caller owns the clock. The
// user's per-track offset is positive when the text must come later (the opposite of the LRC `[offset:]` tag, which
// the parser has already applied).

public struct LyricsTimeline: Sendable, Equatable {
    /// Time per character of a line sung at a plausible speed.
    static let msPerCharacter: Int = 90
    static let minFillMs: Int = 1000
    /// Length of the last line when the track duration is unknown.
    static let lastLineMs: Int = 5000

    /// In time order.
    public let lines: [LyricLine]
    public let durationMs: Int?

    public init(lines: [LyricLine], durationMs: Int? = nil) {
        // The search needs time order; equal times keep the given order.
        self.lines = lines.enumerated().sorted { (a, b) -> Bool in
            (a.element.startMs, a.offset) < (b.element.startMs, b.offset)
        }.map { (item) -> LyricLine in item.element }
        self.durationMs = durationMs
    }

    /// The line on screen at `atMs` of the track, the last one among equal stamps; nil before the first.
    public func activeIndex(atMs: Int, offsetMs: Int) -> Int? {
        let started: Int = count(startedBy: LyricsTimeline.minus(atMs, offsetMs))
        return started == 0 ? nil : started - 1
    }

    /// When line `index` ends, in the lyrics' own time (no user offset): the next different stamp, else the end of the
    /// track, else a few seconds after its start. Nil for an index out of range.
    public func lineEndMs(_ index: Int) -> Int? {
        guard lines.indices.contains(index) else { return nil }
        let start: Int = lines[index].startMs
        let next: Int = count(startedBy: start)
        if next < lines.count { return lines[next].startMs }
        // A duration that ends before the line starts belongs to another edition: not usable.
        if let duration: Int = durationMs, duration > start { return duration }
        return LyricsTimeline.plus(start, LyricsTimeline.lastLineMs)
    }

    /// How much of the active line is sung, 0...1 (0 before the first line). The fill takes the time the words need,
    /// not the whole gap, so a long pause after a short line does not make it crawl.
    public func progress(atMs: Int, offsetMs: Int) -> Double {
        guard let index: Int = activeIndex(atMs: atMs, offsetMs: offsetMs), let end: Int = lineEndMs(index) else {
            return 0
        }
        let line: LyricLine = lines[index]
        let spoken: Int = max(LyricsTimeline.minFillMs, line.text.count * LyricsTimeline.msPerCharacter)
        let fill: Int = min(LyricsTimeline.minus(end, line.startMs), spoken)
        if fill <= 0 { return 1 }
        let elapsed: Int = LyricsTimeline.minus(LyricsTimeline.minus(atMs, offsetMs), line.startMs)
        return min(1, max(0, Double(elapsed) / Double(fill)))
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

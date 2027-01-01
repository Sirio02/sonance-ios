// The cut of a track (slice 10.6b, ADR 0064): where it begins and where it ends. A note about the file, never a change of
// it. Pure, no Foundation.

/// Two instants of the audio file, in milliseconds. A side that is not cut is nil: the file's own edge, whatever its exact
/// length turns out to be.
///
/// Two clocks: "file" time counts from the first sample of the file (the lyrics, the database), "track" time from the cut
/// (the engine, the time line, the lock screen).
public struct TrackTrim: Sendable, Equatable, Hashable {
    /// What must remain (the user's choice, 12-31).
    public static let minimumMs: Int = 10_000
    /// The page moves a side by a tenth of a second.
    public static let stepMs: Int = 100
    /// A cut edge fades over this time, against the click of a wave cut in the middle.
    public static let fadeSeconds: Double = 0.02

    /// The whole track.
    public static let whole: TrackTrim = TrackTrim(startMs: nil, endMs: nil)

    public let startMs: Int?
    public let endMs: Int?

    /// As stored. Values that make no sense together (a damaged row) give the whole track, never an empty one.
    public init(startMs: Int?, endMs: Int?) {
        let start: Int? = startMs.flatMap { (value: Int) -> Int? in value > 0 ? value : nil }
        let end: Int? = endMs.flatMap { (value: Int) -> Int? in value > 0 ? value : nil }
        if let end, end <= start ?? 0 {
            self.startMs = nil
            self.endMs = nil
        } else {
            self.startMs = start
            self.endMs = end
        }
    }

    public var isWhole: Bool { startMs == nil && endMs == nil }

    /// Where the track begins, in file time.
    public var offsetMs: Int { startMs ?? 0 }

    // MARK: Lengths and clocks

    /// How long the track plays. Never zero or less: a cut that leaves nothing of this file counts as no cut, as in `frames`.
    public func playedMs(fileMs: Int) -> Int {
        let part: TrackTrim = within(fileMs: fileMs)
        return min(part.endMs ?? fileMs, fileMs) - part.offsetMs
    }

    /// This cut for a file of `fileMs`: the whole track when nothing of it would be left.
    public func within(fileMs: Int) -> TrackTrim { min(endMs ?? fileMs, fileMs) > offsetMs ? self : .whole }

    /// The part of a file of `fileFrames` frames that plays. A cut beyond the file's real end stops there; a cut that
    /// leaves nothing gives the whole file.
    public func frames(fileFrames: Int, sampleRate: Double) -> Range<Int> {
        guard fileFrames > 0, sampleRate > 0, sampleRate.isFinite else { return 0..<max(fileFrames, 0) }
        func frame(_ ms: Int) -> Int {
            let exact: Double = (Double(ms) / 1_000 * sampleRate).rounded()
            return exact >= Double(fileFrames) ? fileFrames : Int(exact)
        }
        let start: Int = startMs.map(frame) ?? 0
        let end: Int = endMs.map(frame) ?? fileFrames
        return end > start ? start..<end : 0..<fileFrames
    }

    /// A position of the file in the track's own time; nil in a part that was cut.
    public func trackMs(atFileMs ms: Int, fileMs: Int) -> Int? {
        let part: TrackTrim = within(fileMs: fileMs)
        guard ms >= part.offsetMs, ms <= min(part.endMs ?? fileMs, fileMs) else { return nil }
        return ms - part.offsetMs
    }

    // MARK: Editing

    /// Whether a file of this length can be cut at all.
    public static func canCut(fileMs: Int) -> Bool { fileMs >= minimumMs + stepMs }

    /// The start moved to `ms`: on a tenth, never closer to the end than `minimumMs`.
    public func movingStart(to ms: Int, fileMs: Int) -> TrackTrim {
        guard TrackTrim.canCut(fileMs: fileMs) else { return self }
        let last: Int = (min(endMs ?? fileMs, fileMs) - TrackTrim.minimumMs) / TrackTrim.stepMs * TrackTrim.stepMs
        let start: Int = min(max(TrackTrim.onStep(ms), 0), max(last, 0))
        return TrackTrim(startMs: start, endMs: endMs)
    }

    /// The end moved to `ms`: on a tenth, never closer to the start than `minimumMs`; within a tenth of the file's end
    /// it is no cut.
    public func movingEnd(to ms: Int, fileMs: Int) -> TrackTrim {
        guard TrackTrim.canCut(fileMs: fileMs) else { return self }
        let end: Int = max(TrackTrim.onStep(ms), offsetMs + TrackTrim.minimumMs)
        return TrackTrim(startMs: startMs, endMs: end > fileMs - TrackTrim.stepMs ? nil : end)
    }

    private static func onStep(_ ms: Int) -> Int {
        // Far outside any file: no overflow below.
        let held: Int = min(max(ms, -1_000_000_000), 1_000_000_000)
        return Int((Double(held) / Double(stepMs)).rounded()) * stepMs
    }
}

/// The silence at the two ends of a track, which the page offers to take away: it is never done by itself.
public enum SilenceFinder {
    /// -60 dB under full scale: below it nothing is heard, above it there may be a quiet beginning.
    static let threshold: Float = 0.001
    /// Less than this is a breath, not a silence.
    public static let minimumMs: Int = 1_000
    /// Kept before the first sound and after the last one.
    static let marginMs: Int = TrackTrim.stepMs

    /// The cut that takes the silence away; nil when neither end has a second of it, when the track is all silence, or when too
    /// little would remain. `rms`: the volume of each stretch of the file, evenly spaced (`GrooveReading`), 1 = full scale.
    public static func cut(rms: [Float], fileMs: Int) -> TrackTrim? {
        guard TrackTrim.canCut(fileMs: fileMs), !rms.isEmpty,
            let first: Int = rms.firstIndex(where: { (value: Float) -> Bool in value > threshold }),
            let last: Int = rms.lastIndex(where: { (value: Float) -> Bool in value > threshold })
        else { return nil }
        let stretch: Double = Double(fileMs) / Double(rms.count)
        let step: Double = Double(TrackTrim.stepMs)
        let sound: Int = Int((Double(first) * stretch / step).rounded(.down)) * TrackTrim.stepMs
        let ending: Int = Int((Double(last + 1) * stretch / step).rounded(.up)) * TrackTrim.stepMs
        let start: Int = sound >= minimumMs ? sound - marginMs : 0
        let end: Int? = fileMs - ending >= minimumMs ? ending + marginMs : nil
        let cut: TrackTrim = TrackTrim(startMs: start, endMs: end)
        guard !cut.isWhole, cut.playedMs(fileMs: fileMs) >= TrackTrim.minimumMs else { return nil }
        return cut
    }
}

// Even volume (SPEC 4.1 #8, ADR 0050): which gain a track plays with. Pure rule over what the tags say and what was
// measured; the audio side only applies the result.

/// What is known about the loudness of a track. Values come straight from tags, so any of them can be nonsense.
public struct LoudnessFacts: Sendable, Equatable {
    /// `REPLAYGAIN_TRACK_GAIN`, dB.
    public var replayGainDB: Double?
    /// Linear peak, 1 = 0 dBFS.
    public var replayPeak: Double?
    /// Integrated loudness measured on the phone.
    public var measuredLUFS: Double?
    /// Linear sample peak measured on the phone, 1 = 0 dBFS.
    public var measuredPeak: Double?
    /// Gain derived from iTunNORM, dB (`ReplayGain.parseITunNorm`).
    public var itunnormDB: Double?

    public init(
        replayGainDB: Double? = nil, replayPeak: Double? = nil, measuredLUFS: Double? = nil,
        measuredPeak: Double? = nil, itunnormDB: Double? = nil
    ) {
        self.replayGainDB = replayGainDB
        self.replayPeak = replayPeak
        self.measuredLUFS = measuredLUFS
        self.measuredPeak = measuredPeak
        self.itunnormDB = itunnormDB
    }
}

public enum LoudnessRules {
    static let targetLUFS: Double = -14
    /// The loudness a ReplayGain 2 tag brings a track to.
    static let replayGainReferenceLUFS: Double = -18
    /// The same for iTunNORM: taken as this value, Apple does not document it.
    static let itunnormReferenceLUFS: Double = -16
    static let lowestGainDB: Double = -20
    static let highestGainDB: Double = 6
    static let peakCeilingDB: Double = -1

    /// Beyond this a tag is damaged, not a loud or a quiet track.
    static let largestTagGainDB: Double = 60
    /// The gate of BS.1770 lets nothing below -70 through; +20 is above what any signal at full scale can reach.
    static let plausibleLUFS: ClosedRange<Double> = -70...20
    /// About +18 dBFS. Lossy files do go over full scale, but not that far: old tools wrote the peak as a 16-bit
    /// sample value. Below it the peak limit is always above `lowestGainDB`, so the two limits never contradict.
    static let largestPeak: Double = 8

    /// The gain in dB, always finite: -20...+6, and never one that brings a known peak above -1 dBFS. Without a known
    /// peak it never raises the volume. Exactly 0 (samples not touched) when nothing usable is known.
    public static func gainDB(_ facts: LoudnessFacts) -> Double {
        guard let wanted: Double = wantedGainDB(facts) else { return 0 }
        let ceiling: Double
        if let peak: Double = knownPeak(facts) {
            ceiling = min(highestGainDB, peakCeilingDB - 20 * CoreMath.decimalLogarithm(peak))
        } else {
            ceiling = 0
        }
        return max(lowestGainDB, min(wanted, ceiling))
    }

    /// The gain to the target from the first usable source: tag, measured, iTunNORM.
    private static func wantedGainDB(_ facts: LoudnessFacts) -> Double? {
        if let gain: Double = usableTagGain(facts.replayGainDB) {
            return gain + (targetLUFS - replayGainReferenceLUFS)
        }
        if let loudness: Double = facts.measuredLUFS, loudness.isFinite, plausibleLUFS.contains(loudness) {
            return targetLUFS - loudness
        }
        if let gain: Double = usableTagGain(facts.itunnormDB) {
            return gain + (targetLUFS - itunnormReferenceLUFS)
        }
        return nil
    }

    private static func usableTagGain(_ value: Double?) -> Double? {
        guard let gain: Double = value, gain.isFinite, abs(gain) <= largestTagGainDB else { return nil }
        return gain
    }

    /// The higher of the known peaks, whatever the gain's source: the peak belongs to the file, and the higher one
    /// keeps the promise about the ceiling when the two disagree.
    private static func knownPeak(_ facts: LoudnessFacts) -> Double? {
        var highest: Double? = nil
        for value: Double? in [facts.replayPeak, facts.measuredPeak] {
            guard let peak: Double = value, peak.isFinite, peak > 0, peak <= largestPeak else { continue }
            highest = max(highest ?? peak, peak)
        }
        return highest
    }
}

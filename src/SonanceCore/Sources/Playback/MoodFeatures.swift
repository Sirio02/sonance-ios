// Mood measurement (slice 7.5, SPEC 10 "Per mood"): what is measured of a track. A trial: nothing in the app depends on
// it but the page "Misura del mood".

/// Three things a listener can tell of a track, as numbers. They do not say whether a song is happy or sad.
public struct MoodFeatures: Sendable, Equatable, Codable {
    /// Mean level of the moments that are not silent, dB below full scale (0 is the loudest a file can be).
    public let energyDB: Double
    /// How much the level moves: from the quiet moments (10%) to the loud ones (90%), dB.
    public let energyRangeDB: Double
    /// Where the middle of the sound is, Hz (spectral centroid, 60 Hz - 11 kHz): low is dark, high is bright.
    public let brightnessHz: Double
    /// Beats per minute; nil without a regular beat.
    public let tempo: Double?
    /// How regular the onsets are at that beat, 0...1. Kept without a tempo too: it says how far the track was from one.
    public let beatStrength: Double

    public init(
        energyDB: Double, energyRangeDB: Double, brightnessHz: Double, tempo: Double?, beatStrength: Double
    ) {
        self.energyDB = energyDB
        self.energyRangeDB = energyRangeDB
        self.brightnessHz = brightnessHz
        self.tempo = tempo
        self.beatStrength = beatStrength
    }

    /// False for a value that came damaged out of a file.
    public var isUsable: Bool {
        let hasTempo: Bool = tempo.map { (bpm: Double) -> Bool in bpm.isFinite && bpm > 0 } ?? true
        return energyDB.isFinite && energyRangeDB.isFinite && brightnessHz.isFinite && beatStrength.isFinite && hasTempo
    }
}

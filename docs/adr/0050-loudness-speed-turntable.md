# ADR 0050 — Even volume, speed, turntable controls

Status: Accepted (2026-12-23, Phase 7 plan approved by the user; idea I-04 and I-05). Slice 7.4.

## Decision
1. **The gain is applied by the decoder**, off the audio thread, in the one place that reads samples (`PCMFeeder.read`), guard
   frames included. The render path does not change. Gain 1: the samples are not touched, the output stays bit-identical.
2. **A gain belongs to a loaded track and never changes while it plays.** Turning the setting on or off reloads the current track
   at its position; a value measured meanwhile is used the next time the track is loaded.
3. **Target −14 LUFS.** Source, in order: `rg_track_gain` (reference −18 LUFS: tag + 4 dB), a measured value, `itunnorm_gain_db`
   (reference taken as −16 LUFS, NOT CONFIRMED by Apple: tag + 2 dB). None: 0 dB.
4. **Limits:** at least −20 dB, at most +6 dB, and never a peak above −1 dBFS: gain <= −1 − peak dB. Peak unknown: never above
   0 dB. So no limiter is needed for it (a crossfade already has its own, ADR 0040).
5. **Measuring:** ITU-R BS.1770-4 integrated loudness (K weighting, 400 ms blocks with 75% overlap, gates at −70 LUFS and −10 LU)
   and sample peak, pure Swift in `SonanceDSP`. Only while the setting is on, one track at a time, low priority, resumable. Off by
   default (SPEC 4.1 #8, honest sound).
6. **Speed** 0.5x-2x through the platter's pitch: the tone changes as on a turntable. No pitch-preserving mode (it does not go with
   the scratch: BACKLOG).
7. **Brake and start 0-3 s, slip mode:** the engine has them; settings and storage are added.
8. **Locked groove (I-04) and patina (I-05):** drawn and played by the app side, each with its switch; the plan of the UI step
   settles the details.

## Contract
```swift
// SonanceCore, Playback/LoudnessRules.swift
public struct LoudnessFacts: Sendable, Equatable {
    public var replayGainDB: Double?; public var replayPeak: Double?      // linear peak, 1 = 0 dBFS
    public var measuredLUFS: Double?; public var measuredPeak: Double?
    public var itunnormDB: Double?
}
public enum LoudnessRules { public static func gainDB(_ facts: LoudnessFacts) -> Double }

// SonanceDSP, LoudnessMeter.swift
public struct LoudnessMeter {
    public init(sampleRate: Double, channels: Int)                       // 1 or 2
    public mutating func add(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int)   // mono: the same pointer twice
    public func integratedLUFS() -> Double?                               // nil: silence or shorter than a block
    public private(set) var peak: Float
}

// SonanceAudio
public struct LoudnessReading: Sendable, Equatable { public let lufs: Double?; public let peak: Double }
public enum LoudnessProbe { public static func measure(url: URL) async throws -> LoudnessReading }   // cancellable, off the main actor
PlaybackEngine.load(_:startIndex:startSeconds:repeatAll:playing:gains:)       // gains: [Float] = [] (missing = 1)
PlaybackEngine.setUpcoming(after:urls:loopCurrent:gains:)                     // a track with another gain is not reused

// SonanceData, LibraryStore+Loudness.swift; migration 15 `track_loudness`
public struct LoudnessJob: Sendable, Equatable { public let trackID: Int64; public let contentHash: String; public let fileExtension: String }
func loudnessFacts(ids: [Int64]) throws -> [Int64: LoudnessFacts]
func loudnessJobs(limit: Int) throws -> [LoudnessJob]                         // no ReplayGain tag and never measured, newest import first
func pendingLoudnessCount() throws -> Int
func saveLoudness(trackID: Int64, lufs: Double?, peak: Double) throws         // nil lufs: measured, nothing to say (silence, unreadable)
```

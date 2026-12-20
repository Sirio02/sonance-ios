import ActivityKit
import AVFoundation
import Foundation
import Observation
import SonanceAudio
import SonanceDiagnostics
import UIKit
import WidgetKit

/// Generates a quiet test tone: the demo library's queue plays it (UI tests, screenshots), so no real file is needed.
enum ToneMaker {
    static func toneURL() throws -> URL {
        let url = URL.cachesDirectory.appending(path: "spike-tone.caf")
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        let rate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 8)),
              let samples = buffer.floatChannelData?[0]
        else { throw CocoaError(.featureUnsupported) }
        buffer.frameLength = buffer.frameCapacity
        let notes: [Float] = [220, 277.18, 329.63, 440]  // A minor-ish arpeggio, 2 s per note
        for i in 0..<Int(buffer.frameLength) {
            let t = Float(i) / Float(rate)
            let note = notes[min(Int(t / 2), notes.count - 1)]
            let envelope = min(1, (t.truncatingRemainder(dividingBy: 2)) * 8) * 0.12
            samples[i] = envelope * sinf(2 * .pi * note * t)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }
}

/// Spike probes that are still useful (moved out of the S0.1b/S0.2 `SpikePlayer` in slice 5.0): the Live Activity
/// test, the 10-minute soak, the widget / keychain sharing writes and the background heartbeat log. `PlayerModel` tells them about every playback change; Labs and Diagnostics read them.
@MainActor
@Observable
final class PlaybackProbes {
    private(set) var backgroundHeartbeats = 0
    private(set) var liveActivityResult = "non provata"
    /// Start of the S0.2 soak measurement (10 minutes, 0 underruns).
    private(set) var soakStartedAt: Date?
    /// Longest uninterrupted playback in the background (SPEC 19 #3), kept between launches.
    @ObservationIgnored private(set) var backgroundPlayback: BackgroundPlayback = PlaybackProbes.storedBackgroundPlayback()
    /// Render callbacks per second in the background (ADR 0043).
    @ObservationIgnored private(set) var backgroundLoad: BackgroundLoad = BackgroundLoad()
    private static let backgroundPlaybackKey = "diag.backgroundPlayback"

    @ObservationIgnored private weak var engine: PlaybackEngine?
    @ObservationIgnored private var isPlaying = false
    @ObservationIgnored private var activity: Activity<PlaybackActivityAttributes>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?

    /// Resets the engine counters and starts the 10-minute soak clock (needs an engine: play something first).
    func startSoak() {
        guard let engine else { return }
        engine.resetStatistics()
        soakStartedAt = .now
        DiagLog.log("soak: start")
    }

    /// One line for the soak readout and the Diagnostics report.
    var soakSummary: String {
        guard let engine else { return "motore non avviato" }
        let stats = engine.statistics
        var elapsed = "non avviato"
        if let start = soakStartedAt {
            let seconds = Int(Date.now.timeIntervalSince(start))
            elapsed = String(format: "%02d:%02d", seconds / 60, seconds % 60) + (seconds >= 600 ? " (10 min ok)" : " / 10:00")
        }
        let maximum = String(format: "%.2f", stats.maximumCallbackSeconds * 1_000)
        let buffer = String(format: "%.2f", stats.bufferSecondsAtMaximum * 1_000)
        return "soak \(elapsed) · frame affamati \(stats.starvedFrames) · callback \(stats.callbacks)"
            + " · max \(maximum) ms su buffer \(buffer) ms · in ritardo \(stats.lateCallbacks)"
    }

    /// Engine facts for the Diagnostics report.
    var engineSummary: String {
        guard let engine else { return "motore non avviato" }
        return "\(Int(engine.sampleRate)) Hz · EQ \(engine.isEQBypassed ? "bypass" : "attivo")"
            + " · config change \(engine.configurationChanges) · errori decoder \(engine.decodeFailures)"
            + (engine.lastError.map { " · ultimo errore \($0)" } ?? "")
    }

    // MARK: Playback in the background (SPEC 19 #3)

    private static func storedBackgroundPlayback() -> BackgroundPlayback {
        guard let data: Data = UserDefaults.standard.data(forKey: backgroundPlaybackKey) else {
            return BackgroundPlayback()
        }
        return (try? JSONDecoder().decode(BackgroundPlayback.self, from: data)) ?? BackgroundPlayback()
    }

    /// Every play, pause, heartbeat and change between foreground and background.
    func noteBackgroundPlayback(inBackground: Bool) {
        let measured: Bool = backgroundLoad.update(
            playing: isPlaying, inBackground: inBackground, callbacks: engine?.statistics.callbacks ?? 0, now: .now)
        if measured { DiagLog.log("engine: \(backgroundLoad.summary)") }
        let changed: Bool = backgroundPlayback.update(
            playing: isPlaying, inBackground: inBackground, starved: engine?.statistics.starvedFrames ?? 0, now: .now)
        guard changed, let data: Data = try? JSONEncoder().encode(backgroundPlayback) else { return }
        UserDefaults.standard.set(data, forKey: Self.backgroundPlaybackKey)
    }

    // MARK: Live Activity

    var liveActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func startLiveActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            liveActivityResult = "disattivate nelle Impostazioni"
            DiagLog.log("liveActivity: disabled")
            return
        }
        if activity != nil { endLiveActivity() }
        do {
            activity = try Activity.request(
                attributes: PlaybackActivityAttributes(title: "Sonance · prova"),
                content: .init(state: currentActivityState, staleDate: nil)
            )
            liveActivityResult = "avviata"
            DiagLog.log("liveActivity: started")
        } catch {
            liveActivityResult = "errore \((error as NSError).domain) \((error as NSError).code)"
            DiagLog.log("liveActivity: \(liveActivityResult)")
        }
    }

    func endLiveActivity() {
        guard let ending = activity else { return }
        activity = nil
        liveActivityResult = "terminata"
        DiagLog.log("liveActivity: ended")
        // Activity is not Sendable in the SDK, but ActivityKit is meant to be driven from async tasks.
        nonisolated(unsafe) let unsafeEnding = ending
        Task { await unsafeEnding.end(nil, dismissalPolicy: .immediate) }
    }

    private var currentActivityState: PlaybackActivityAttributes.ContentState {
        .init(isPlaying: isPlaying, updatedAt: .now)
    }

    // MARK: Playback changes

    /// Every play, pause or track change of the player.
    func playbackChanged(playing: Bool, engine newEngine: PlaybackEngine?) {
        isPlaying = playing
        if let newEngine { engine = newEngine }
        noteBackgroundPlayback(inBackground: UIApplication.shared.applicationState == .background)
        if let defaults = SpikeShared.groupDefaults {
            defaults.set(playing, forKey: SpikeShared.isPlayingKey)
            if playing { defaults.set(Date.now.timeIntervalSince1970, forKey: SpikeShared.lastPlayedKey) }
        }
        // Off the main actor: calls to other processes, which held back the start of the sound (slice 5.4b).
        Task.detached(priority: .utility) {
            if playing {
                let status = SharedKeychain.write(.now, key: SharedKeychain.appWriteKey)
                DiagLog.log("keychain: app write \(SharedKeychain.label(status))")
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
        if let activity {
            let content = ActivityContent(state: currentActivityState, staleDate: nil)
            nonisolated(unsafe) let unsafeActivity = activity
            Task { await unsafeActivity.update(content) }
        }
        heartbeat?.cancel()
        heartbeat = nil
        DiagnosticsCenter.shared.audioStateChanged(playing: playing)
        if playing {
            heartbeat = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard let self, !Task.isCancelled else { return }
                    let inBackground = UIApplication.shared.applicationState == .background
                    if inBackground { self.backgroundHeartbeats += 1 }
                    self.noteBackgroundPlayback(inBackground: inBackground)
                    let position = Int(self.engine?.currentTime ?? 0)
                    let starved = self.engine?.statistics.starvedFrames ?? 0
                    DiagLog.log("heartbeat: playing pos=\(position)s background=\(inBackground) starved=\(starved)")
                    // C3: the soak result lives in memory only; log it so a relaunch cannot lose it.
                    // Only during the soak and the minute after it (the "10 min ok" line), not forever.
                    if let start = self.soakStartedAt, Date.now.timeIntervalSince(start) < 11 * 60 {
                        DiagLog.log(self.soakSummary)
                    }
                }
            }
        }
    }
}

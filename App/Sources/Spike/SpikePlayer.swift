import ActivityKit
import AVFoundation
import MediaPlayer
import Observation
import SonanceAudio
import UIKit
import WidgetKit

/// What the spike reports about an incoming file, without its name.
struct ReceivedFile: Sendable {
    let fileExtension: String
    let byteCount: Int64?
    let readable: Bool
    let arrivedAt: Date

    var summary: String {
        let size = byteCount.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?"
        let ext = fileExtension.isEmpty ? "?" : fileExtension
        return ".\(ext) · \(size) · \(readable ? "leggibile" : "NON leggibile")"
            + " · arrivato alle \(arrivedAt.formatted(date: .omitted, time: .standard))"
    }
}

/// Keeps only the latest shared file, copied out of the Inbox so it can be played again.
enum SpikeStorage {
    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Spike", directoryHint: .isDirectory)
    }

    static var currentTrack: URL? {
        let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return items?.first { $0.lastPathComponent.hasPrefix("current.") }
    }

    static func receive(_ url: URL) -> ReceivedFile {
        let fm = FileManager.default
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
        let readable = fm.isReadableFile(atPath: url.path(percentEncoded: false))
        // Only a-z0-9 up to 8 characters ever reaches the summary, the log and the stored name (public repo).
        let ext = TagProbe.sanitizedExtension(url)
        let storedExt = ext == "?" ? "audio" : ext
        // C4 (ADR 0020): the old track used to be deleted before the copy, so a failed copy left nothing.
        // Now the new file is copied aside first and the old one goes only after the copy succeeded.
        let staging = directory.appending(path: "incoming.\(storedExt)")
        let target = directory.appending(path: "current.\(storedExt)")
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            // Leftovers of an interrupted share, whatever their extension.
            let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for item in items where item.lastPathComponent.hasPrefix("incoming.") { try? fm.removeItem(at: item) }
            try fm.copyItem(at: url, to: staging)
            let old = currentTrack
            // The new track is in place before the old one goes: no failure can leave nothing.
            if let old, old.lastPathComponent == target.lastPathComponent {
                _ = try fm.replaceItemAt(target, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: target)
                if let old { try? fm.removeItem(at: old) }
            }
            if url.path(percentEncoded: false).contains("/Documents/Inbox/") { try? fm.removeItem(at: url) }
            DiagLog.log("share: received .\(ext), stored (replaced \(old == nil ? "nothing" : "previous"))")
        } catch {
            try? fm.removeItem(at: staging)
            let kept = currentTrack == nil ? "no track kept" : "previous track kept"
            DiagLog.log("share: received .\(ext), store FAILED (\((error as NSError).code)), \(kept)")
        }
        return ReceivedFile(fileExtension: ext, byteCount: size, readable: readable, arrivedAt: .now)
    }
}

/// Generates a quiet test tone so the background test works without a shared file.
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

@MainActor
@Observable
final class SpikePlayer {
    private(set) var isPlaying = false
    private(set) var sourceLabel = "non caricata"
    private(set) var interruptions = 0
    private(set) var routeChanges = 0
    private(set) var backgroundHeartbeats = 0
    private(set) var liveActivityResult = "non provata"
    private(set) var lastReceived: ReceivedFile?
    /// EQ preset of the S0.2 engine: flat (real bypass) or bass boost.
    private(set) var bassBoost = false
    /// Start of the S0.2 soak measurement (10 minutes, 0 underruns).
    private(set) var soakStartedAt: Date?

    /// S0.2: playback runs through the scratch engine (kernel always in the path, ADR 0016).
    @ObservationIgnored private var engine: PlaybackEngine?
    @ObservationIgnored private var loadedURL: URL?
    @ObservationIgnored private var activity: Activity<PlaybackActivityAttributes>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var commandsInstalled = false
    /// Slice 4.4 play bridge (ADR 0032 #6): titles and artists of the loaded library list, by engine index.
    @ObservationIgnored private var libraryTitles: [(title: String, artist: String?)] = []
    @ObservationIgnored private var trackWatch: Task<Void, Never>?

    init() {
        observeSession()
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard let engine = preparedEngine() else { return }
        do {
            // The engine sets the session to .playback and activates it (SonanceAudio, iOS).
            try engine.play()
            isPlaying = true
        } catch {
            isPlaying = false
            DiagLog.log("engine: play FAILED (\((error as NSError).code))")
        }
        installRemoteCommands()
        DiagLog.log("player: play \(isPlaying ? "ok" : "FAILED") source=\(sourceLabel) rate=\(Int(engine.sampleRate))")
        stateChanged()
    }

    /// Pause through the motor: the platter brakes (pitch falls), then the engine stops.
    func pause() {
        engine?.pause()
        isPlaying = false
        DiagLog.log("player: pause")
        stateChanged()
    }

    func setBassBoost(_ on: Bool) {
        bassBoost = on
        engine?.setEQPreset(on ? .bassBoost : .flat)
        DiagLog.log("engine: EQ \(on ? "bass boost" : "flat")")
    }

    /// Resets the engine counters and starts the 10-minute soak clock.
    func startSoak() {
        guard let engine = preparedEngine() else { return }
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
        return "\(Int(engine.sampleRate)) Hz · EQ \(engine.isEQBypassed ? "bypass" : engine.eqPreset.rawValue)"
            + " · config change \(engine.configurationChanges) · errori decoder \(engine.decodeFailures)"
            + (engine.lastError.map { " · ultimo errore \($0)" } ?? "")
    }

    func received(_ file: ReceivedFile) {
        lastReceived = file
        libraryTitles = []
        engine?.pause()
        loadedURL = nil
        isPlaying = false
        sourceLabel = "non caricata"
        stateChanged()
    }

    func scenePhaseChanged(toBackground: Bool) {
        DiagLog.log("scene: \(toBackground ? "background" : "foreground") playing=\(isPlaying)")
        if toBackground { MaintenanceTask.submitIfNeeded() }
    }

    // MARK: Live Activity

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

    var liveActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// S0.3a: the engine with the current source loaded (created on first use, exactly as `play()`
    /// would), for the vinyl screen. Does not start or stop playback.
    var vinylEngine: PlaybackEngine? { preparedEngine() }

    // MARK: Private

    private var currentActivityState: PlaybackActivityAttributes.ContentState {
        .init(isPlaying: isPlaying, updatedAt: .now)
    }

    /// The engine with the current source loaded (the shared track, else the test tone), looping.
    private func preparedEngine() -> PlaybackEngine? {
        guard let current: PlaybackEngine = createdEngine() else { return nil }
        if loadedURL == nil { load(into: current) }
        return loadedURL == nil ? nil : current
    }

    /// The engine, created on first use, with nothing loaded by this call.
    private func createdEngine() -> PlaybackEngine? {
        if let engine { return engine }
        let current: PlaybackEngine
        do {
            current = try PlaybackEngine()
        } catch {
            DiagLog.log("engine: init FAILED (\((error as NSError).code))")
            return nil
        }
        current.setEQPreset(bassBoost ? .bassBoost : .flat)
        current.onStateChange = { [weak self] in self?.engineStateChanged() }
        engine = current
        return current
    }

    /// Slice 4.4 play bridge (ADR 0032 #6, replaced by the Phase 5 queue): plays `urls` from `startIndex`.
    /// Returns false when the engine or a file could not be loaded (logged with codes only).
    @discardableResult
    func playLibrary(_ urls: [URL], titles: [(title: String, artist: String?)], startIndex: Int) -> Bool {
        guard !urls.isEmpty, urls.indices.contains(startIndex), let current: PlaybackEngine = createdEngine() else {
            return false
        }
        current.pause()
        do {
            try current.load(urls, startIndex: startIndex, repeatAll: false, playing: false)
        } catch {
            loadedURL = nil
            isPlaying = false
            trackWatch?.cancel()
            sourceLabel = "errore di caricamento"
            DiagLog.log("engine: library load FAILED (\((error as NSError).code)) count=\(urls.count)")
            stateChanged()
            return false
        }
        loadedURL = urls[startIndex]
        libraryTitles = titles
        sourceLabel = "libreria"
        DiagLog.log("player: library list count=\(urls.count) start=\(startIndex)")
        play()
        return isPlaying
    }

    /// Now Playing follows the library list: the engine reports no track change, so one check is scheduled at the
    /// end of the current track (no polling) and re-armed after every change, play or pause.
    private func scheduleTrackWatch() {
        trackWatch?.cancel()
        trackWatch = nil
        guard isPlaying, sourceLabel == "libreria", let engine else { return }
        let remaining: Double = max(engine.currentDuration - engine.currentTime, 0) + 0.3
        let index: Int? = engine.currentIndex
        trackWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, let self else { return }
            if self.engine?.currentIndex != index { self.updateNowPlaying() }
            self.scheduleTrackWatch()
        }
    }

    /// Title and artist of the playing library track, nil for the tone or a shared file.
    private var currentLibraryTitle: (title: String, artist: String?)? {
        guard sourceLabel == "libreria", let index: Int = engine?.currentIndex, libraryTitles.indices.contains(index)
        else { return nil }
        return libraryTitles[index]
    }

    private func load(into engine: PlaybackEngine) {
        let url: URL
        if let track = SpikeStorage.currentTrack {
            url = track
            sourceLabel = "file condiviso (.\(track.pathExtension))"
        } else {
            do {
                url = try ToneMaker.toneURL()
                sourceLabel = "tono di prova"
            } catch {
                DiagLog.log("player: tone FAILED")
                return
            }
        }
        do {
            // Repeat on: the single track loops gaplessly, like the S0.1b player did.
            try engine.load([url], repeatAll: true)
            loadedURL = url
        } catch {
            sourceLabel = "errore di caricamento"
            DiagLog.log("engine: load FAILED (\((error as NSError).code))")
        }
    }

    /// The engine changed state by itself (interruption, route change, configuration change).
    private func engineStateChanged() {
        isPlaying = engine?.isPlaying ?? false
        stateChanged()
    }

    private func stateChanged() {
        updateNowPlaying()
        scheduleTrackWatch()
        if let defaults = SpikeShared.groupDefaults {
            defaults.set(isPlaying, forKey: SpikeShared.isPlayingKey)
            if isPlaying { defaults.set(Date.now.timeIntervalSince1970, forKey: SpikeShared.lastPlayedKey) }
        }
        if isPlaying {
            let status = SharedKeychain.write(.now, key: SharedKeychain.appWriteKey)
            DiagLog.log("keychain: app write \(SharedKeychain.label(status))")
        }
        WidgetCenter.shared.reloadAllTimelines()
        if let activity {
            let content = ActivityContent(state: currentActivityState, staleDate: nil)
            nonisolated(unsafe) let unsafeActivity = activity
            Task { await unsafeActivity.update(content) }
        }
        heartbeat?.cancel()
        heartbeat = nil
        DiagnosticsCenter.shared.audioStateChanged(playing: isPlaying)
        if isPlaying {
            heartbeat = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard let self, !Task.isCancelled else { return }
                    let inBackground = UIApplication.shared.applicationState == .background
                    if inBackground { self.backgroundHeartbeats += 1 }
                    let position = Int(self.engine?.currentTime ?? 0)
                    DiagLog.log("heartbeat: playing pos=\(position)s background=\(inBackground)")
                    // C3: the soak result lives in memory only; log it so a relaunch cannot lose it.
                    // Only during the soak and the minute after it (the "10 min ok" line), not forever.
                    if let start = self.soakStartedAt, Date.now.timeIntervalSince(start) < 11 * 60 {
                        DiagLog.log(self.soakSummary)
                    }
                }
            }
        }
    }

    private func updateNowPlaying() {
        let library: (title: String, artist: String?)? = currentLibraryTitle
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: library?.title ?? "Brano di prova",
            MPMediaItemPropertyArtist: library.map { $0.artist ?? "" } ?? "Sonance",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: engine?.currentTime ?? 0,
        ]
        if let duration = engine?.currentDuration, duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        let image = Self.artworkImage
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private static let artworkImage: UIImage = {
        let config = UIImage.SymbolConfiguration(pointSize: 400, weight: .regular)
        let symbol = UIImage(systemName: "opticaldisc", withConfiguration: config) ?? UIImage()
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            symbol.withTintColor(.white).draw(in: CGRect(x: 100, y: 100, width: 400, height: 400))
        }
    }()

    private func installRemoteCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        DiagLog.log("remote commands: installed")
    }

    private func observeSession() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in
                guard let self else { return }
                self.interruptions += 1
                DiagLog.log("session: interruption \(began ? "began" : "ended")")
                if began { self.isPlaying = false; self.stateChanged() }
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                self.routeChanges += 1
                DiagLog.log("session: route change reason=\(reason)")
            }
        })
    }
}

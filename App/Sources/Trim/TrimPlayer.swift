import AVFoundation
import Foundation
import SonanceCore
import UIKit

enum TrimSoundEnd: Equatable {
    /// It reached its end, or could not be heard.
    case finished
    /// The app went to the background, or a call came.
    case cutOff
    /// The headphones were pulled out. Said also when nothing sounds.
    case unplugged
}

/// The few seconds of a trial. `TrimPlayer` in the app; the tests and the demo have their own.
@MainActor
protocol TrimSound: AnyObject {
    /// Not called by `stop()` and `close()`.
    var onEnd: (@MainActor (TrimSoundEnd) -> Void)? { get set }
    /// Seconds into the file; nil while nothing sounds.
    var place: Double? { get }
    func play(_ url: URL, from: Double, to: Double)
    func stop()
    /// The page is gone.
    func close()
}

/// Plays a stretch of an audio file beside the engine, which is paused, with the fades a cut has (`TrackTrim.fadeSeconds`).
/// It ends by itself in the background, at an interruption and when the headphones are unplugged.
@MainActor
final class TrimPlayer: TrimSound {
    var onEnd: (@MainActor (TrimSoundEnd) -> Void)?

    private var player: AVAudioPlayer?
    /// Asked for, not sounding yet.
    private var isMaking: Bool = false
    /// Incremented at every start and end: a player that comes too late is dropped.
    private var ticket: Int = 0
    private var watch: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    var place: Double? {
        guard let player, player.isPlaying else { return nil }
        return player.currentTime
    }

    func play(_ url: URL, from: Double, to: Double) {
        stop()
        observe()
        isMaking = true
        let wanted: Int = ticket
        Task { [weak self] in
            let made: TrimPlayerMaker.Made? = await TrimPlayerMaker.make(url: url, from: from)
            guard let self, self.ticket == wanted else { return }
            self.isMaking = false
            guard let player: AVAudioPlayer = made?.player, self.begin(player, fadesIn: from > 0, until: to) else {
                DiagLog.log("trim: no sound")
                self.end(.finished)
                return
            }
        }
    }

    func stop() {
        ticket &+= 1
        isMaking = false
        watch?.cancel()
        watch = nil
        guard let player: AVAudioPlayer = player else { return }
        self.player = nil
        player.setVolume(0, fadeDuration: TrackTrim.fadeSeconds)
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            player.stop()
        }
    }

    func close() {
        stop()
        for observer: NSObjectProtocol in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }

    // MARK: Playing

    private func begin(_ player: AVAudioPlayer, fadesIn: Bool, until end: Double) -> Bool {
        if fadesIn { player.volume = 0 }
        guard player.play() else { return false }
        if fadesIn { player.setVolume(1, fadeDuration: TrackTrim.fadeSeconds) }
        self.player = player
        watch = Task { [weak self] in
            guard let self else { return }
            await self.follow(player, until: end)
        }
        return true
    }

    /// Looks at the player's own clock, more and more closely, and fades over the last hundredths before `end`.
    private func follow(_ player: AVAudioPlayer, until end: Double) async {
        let fade: Double = TrackTrim.fadeSeconds
        while !Task.isCancelled, player.isPlaying {
            let left: Double = end - player.currentTime
            if left <= fade {
                player.setVolume(0, fadeDuration: max(left, 0))
                try? await Task.sleep(for: .seconds(max(left, 0) + 0.005), tolerance: Duration.zero)
                break
            }
            try? await Task.sleep(for: .seconds(min(left - fade, 0.2)), tolerance: Duration.zero)
        }
        guard !Task.isCancelled, self.player === player else { return }
        player.stop()
        self.player = nil
        self.end(.finished)
    }

    private func end(_ ending: TrimSoundEnd) {
        stop()
        onEnd?(ending)
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let center: NotificationCenter = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { @Sendable [weak self] _ in
            Task { @MainActor in self?.cutOff() }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { @Sendable [weak self] _ in
            Task { @MainActor in self?.cutOff() }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let reason: UInt? = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in self?.end(.unplugged) }
        })
    }

    private func cutOff() {
        guard isMaking || player != nil else { return }
        end(.cutOff)
    }
}

private enum TrimPlayerMaker {
    /// `@unchecked Sendable`: made off the main actor and handed over once; its maker keeps no reference.
    struct Made: @unchecked Sendable {
        let player: AVAudioPlayer
    }

    /// A player that stands at `from`, ready. Off the main actor: the session (the app may not have played yet, and another
    /// app may hold the sound) and the file take from milliseconds to most of a second.
    @concurrent
    static func make(url: URL, from: Double) async -> Made? {
        do {
            let session: AVAudioSession = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            let player: AVAudioPlayer = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            player.currentTime = from
            return Made(player: player)
        } catch {
            DiagLog.log("trim: no player (\((error as NSError).code))")
            return nil
        }
    }
}

import AVFoundation
import Foundation
import QuartzCore
import SonanceCore
import UIKit

/// The gentle ending of a queue (I-04, ADR 0050 #8): the record goes on turning in its run-out groove with a soft "tup"
/// once a turn, until the user plays, touches the disc or leaves it alone for a minute.
///
/// Outside the engine and the queue on purpose: for them the music is paused at the first entry, and stays so. The disc
/// turns by itself (`DiscModel.beginRunOut`), the sound is a player of its own. Nothing here waits: whoever ends it goes
/// on at once, the sound fades in the meantime.
@MainActor
final class LockedGroove {
    static let shared: LockedGroove = LockedGroove()

    /// `UserDefaults` key (Impostazioni → Giradischi), on unless switched off.
    nonisolated static let key: String = "turntable.lockedGroove"

    nonisolated static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    typealias SoundMaker = @Sendable (Double) async -> LockedGrooveSound.Player?

    /// The disc turns by itself.
    private(set) var isActive: Bool = false

    /// The one disc of the app, set once at launch.
    weak var disc: DiscModel? {
        didSet { disc?.onRunOutTouched = { [weak self] in self?.end(.hand) } }
    }

    private let situation: @MainActor (DiscModel) -> LockedGrooveRules.Situation
    private let makeSound: SoundMaker
    private var sound: AVAudioPlayer?
    private var startedAt: Double = 0
    /// Incremented at every start and end: a sound that comes too late is dropped.
    private var ticket: Int = 0
    private var watch: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// Tests pass their own situation and no sound.
    init(
        situation: @escaping @MainActor (DiscModel) -> LockedGrooveRules.Situation = { (disc: DiscModel) in
            LockedGroove.liveSituation(disc)
        },
        makeSound: @escaping SoundMaker = { (turn: Double) in await LockedGrooveSound.player(turnSeconds: turn) }
    ) {
        self.situation = situation
        self.makeSound = makeSound
        observe()
    }

    // MARK: For the player

    /// The queue ended by itself. Call it in the same turn of the main actor in which the engine is paused: the disc is
    /// taken over at the speed it still has.
    func queueFinished() {
        guard !isActive, let disc, let mode: LockedGrooveRules.Mode = LockedGrooveRules.mode(situation(disc)) else {
            return
        }
        let rate: Double = disc.beginRunOut()
        isActive = true
        ticket &+= 1
        startedAt = CACurrentMediaTime()
        DiagLog.log("groove: start\(mode == .silent ? " (no sound)" : "")")
        if mode == .sounding { startSound(turnSeconds: LockedGrooveRules.turnSeconds(rate: rate)) }
        startWatching()
    }

    /// The music starts, or something else needs the disc still. Does nothing when it does not turn.
    func stop() { end(.player) }

    // MARK: Ending

    private func end(_ ending: LockedGrooveRules.Ending) {
        guard isActive else { return }
        isActive = false
        ticket &+= 1
        watch?.cancel()
        watch = nil
        disc?.endRunOut(coast: ending.coast)
        silence(over: ending.fade)
        DiagLog.log("groove: end \(ending.rawValue) after \(Int(CACurrentMediaTime() - startedAt)) s")
    }

    /// Once a second: the minute is over, or something it depends on has changed.
    private func startWatching() {
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.check(now: CACurrentMediaTime())
            }
        }
    }

    func check(now: Double) {
        guard isActive else { return }
        guard let disc, let mode: LockedGrooveRules.Mode = LockedGrooveRules.mode(situation(disc)) else {
            end(.notWanted)
            return
        }
        if LockedGrooveRules.isTimeUp(started: startedAt, now: now) {
            end(.timeUp)
        } else if mode == .silent {
            silence(over: 0.3)  // VoiceOver was switched on meanwhile
        }
    }

    static func liveSituation(_ disc: DiscModel) -> LockedGrooveRules.Situation {
        LockedGrooveRules.Situation(
            isOn: isOn(), inFront: UIApplication.shared.applicationState != .background,
            isPlaying: PlayerModel.shared.isPlaying, isSelfTesting: PlayerModel.shared.isSelfTesting,
            reduceMotion: UIAccessibility.isReduceMotionEnabled, voiceOver: UIAccessibility.isVoiceOverRunning,
            // Not asked while Sonance is taking the sound from another app: the session may keep the screen waiting.
            otherAudio: PlayerModel.shared.engine?.isActivatingSession != true
                && AVAudioSession.sharedInstance().isOtherAudioPlaying, handOnDisc: disc.isGestureActive)
    }

    private func observe() {
        let center: NotificationCenter = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { @Sendable [weak self] _ in
            Task { @MainActor in self?.end(.cutOff) }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { @Sendable [weak self] _ in
            Task { @MainActor in self?.end(.cutOff) }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let reason: UInt? = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in self?.end(.cutOff) }
        })
    }

    // MARK: Sound

    private func startSound(turnSeconds: Double) {
        let wanted: Int = ticket
        let maker: SoundMaker = makeSound
        Task { [weak self] in
            let made: LockedGrooveSound.Player? = await maker(turnSeconds)
            guard let self, self.isActive, self.ticket == wanted, let player: AVAudioPlayer = made?.player else { return }
            self.sound = player
            player.play()
        }
    }

    /// Never waits: the volume goes down by itself, the player is stopped afterwards.
    private func silence(over seconds: Double) {
        guard let player: AVAudioPlayer = sound else { return }
        sound = nil
        guard seconds > 0 else {
            player.stop()
            return
        }
        player.setVolume(0, fadeDuration: seconds)
        Task {
            try? await Task.sleep(for: .seconds(seconds + 0.05))
            player.stop()
        }
    }
}

/// The "tup" of a needle in a locked groove, made by code: a short, dull bump in the middle of one turn of silence.
enum LockedGrooveSound {
    static let sampleRate: Double = 44_100
    /// Quiet: the loudest sample, dB under full scale.
    static let peakDecibels: Double = -30
    private static let bumpSeconds: Double = 0.12

    /// `@unchecked Sendable`: made off the main actor and handed over once; its maker keeps no reference.
    struct Player: @unchecked Sendable {
        let player: AVAudioPlayer
    }

    /// A player that repeats one turn for ever, ready to start. Off the main actor: opening one takes milliseconds.
    @concurrent
    static func player(turnSeconds: Double) async -> Player? {
        do {
            let player: AVAudioPlayer = try AVAudioPlayer(data: wav(samples(turnSeconds: turnSeconds)))
            player.numberOfLoops = -1
            player.prepareToPlay()
            return Player(player: player)
        } catch {
            DiagLog.log("groove: no sound (\((error as NSError).code))")
            return nil
        }
    }

    /// One turn. It starts and ends in silence, so the loop has no click, and the first bump comes half a turn after the
    /// music.
    static func samples(turnSeconds: Double) -> [Float] {
        let count: Int = Int((turnSeconds * sampleRate).rounded())
        guard count > 0, count < 1_000_000 else { return [] }
        var turn: [Float] = [Float](repeating: 0, count: count)
        let bump: [Double] = (0..<Int(bumpSeconds * sampleRate)).map { (i: Int) -> Double in
            let t: Double = Double(i) / sampleRate
            let attack: Double = min(t / 0.002, 1)
            let release: Double = min((bumpSeconds - t) / 0.02, 1)
            let body: Double = sin(2 * Double.pi * 165 * t) * exp(-t / 0.022)
            let skin: Double = 0.45 * sin(2 * Double.pi * 390 * t + 0.6) * exp(-t / 0.009)
            return attack * release * (body + skin)
        }
        let loudest: Double = bump.map { (value: Double) -> Double in abs(value) }.max() ?? 0
        guard loudest > 0 else { return turn }
        let gain: Double = pow(10, peakDecibels / 20) / loudest
        let start: Int = count / 2
        for (i, value) in bump.enumerated() where start + i < count {
            turn[start + i] = Float(value * gain)
        }
        return turn
    }

    /// 16-bit mono WAV.
    static func wav(_ samples: [Float]) -> Data {
        let rate: UInt32 = UInt32(sampleRate)
        let bytes: UInt32 = UInt32(samples.count * 2)
        var data: Data = Data()
        func put(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func put32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        put("RIFF")
        put32(36 + bytes)
        put("WAVEfmt ")
        put32(16)
        put16(1)  // PCM
        put16(1)  // mono
        put32(rate)
        put32(rate * 2)
        put16(2)
        put16(16)
        put("data")
        put32(bytes)
        for sample: Float in samples {
            let value: Int16 = Int16((min(max(sample, -1), 1) * 32_767).rounded())
            put16(UInt16(bitPattern: value))
        }
        return data
    }
}

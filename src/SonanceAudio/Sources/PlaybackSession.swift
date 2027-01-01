// The audio session as `PlaybackEngine` needs it: a protocol, so that the tests can stand in for iOS (another app that
// plays, a slow activation, a refused one).

#if os(iOS)
import AVFoundation
#endif
import Dispatch

/// `Sendable`: a play that takes the sound from another app activates the session off the main actor.
protocol PlaybackSession: Sendable {
    /// Another app plays: activating the session takes its sound away, which blocks for most of a second.
    var isOtherAudioPlaying: Bool { get }
    /// The category of a music player. Does not take the sound from anyone.
    func setCategory() throws
    /// Blocks until the session is active.
    func activate() throws
    /// Blocks until the session is inactive, and tells the other apps that they may play again.
    func deactivate() throws
}

/// Runs blocking session work on a background thread; the error it threw, or nil.
func offMainActor(_ work: @escaping @Sendable () throws -> Void) async -> (any Error)? {
    await withCheckedContinuation { (continuation: CheckedContinuation<(any Error)?, Never>) in
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try work()
                continuation.resume(returning: nil)
            } catch {
                continuation.resume(returning: error)
            }
        }
    }
}

#if os(iOS)
struct SystemPlaybackSession: PlaybackSession {
    var isOtherAudioPlaying: Bool { AVAudioSession.sharedInstance().isOtherAudioPlaying }

    func setCategory() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    func activate() throws {
        try AVAudioSession.sharedInstance().setActive(true)
    }

    func deactivate() throws {
        try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
#endif

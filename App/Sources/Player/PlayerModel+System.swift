import AVFoundation
import MediaPlayer
import UIKit

/// Now Playing, remote commands and session notifications of `PlayerModel`.
extension PlayerModel {
    func updateNowPlaying() {
        guard let row: TrackRow = nowPlaying else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: row.fullTitle,
            MPMediaItemPropertyArtist: row.artist ?? "",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? TurntableSettings.speed : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
        ]
        if let album: String = row.albumTitle { info[MPMediaItemPropertyAlbumTitle] = album }
        let duration: Double = currentDuration
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let position = queuePosition {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = position.index - 1
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = position.count
        }
        if let image: MPMediaItemArtwork = artwork.artwork(for: row) { info[MPMediaItemPropertyArtwork] = image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        updateLikeCommand()
    }

    /// The system's "mi piace" follows the current track.
    func updateLikeCommand() {
        let command: MPFeedbackCommand = MPRemoteCommandCenter.shared().likeCommand
        let isRateable: Bool = libraryTrackID != nil
        if command.isEnabled != isRateable { command.isEnabled = isRateable }
        let liked: Bool = libraryTrackID.map { (id: Int64) -> Bool in TrackRatings.shared.isLiked(id) } ?? false
        if command.isActive != liked { command.isActive = liked }
    }

    func installRemoteCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let center: MPRemoteCommandCenter = MPRemoteCommandCenter.shared()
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
        center.nextTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let change = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds: Double = change.positionTime
            Task { @MainActor in self?.seek(to: seconds) }
            return .success
        }
        // Beside play the lock screen shows previous and next: with the ±10 s pair on too, iOS would choose by itself.
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.likeCommand.localizedTitle = String(localized: "Mi piace")
        center.likeCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in
                if let id: Int64 = self?.libraryTrackID { TrackRatings.shared.toggleLike(id) }
            }
            return .success
        }
        TrackRatings.shared.onChange = { [weak self] (_: Int64) in self?.updateLikeCommand() }
        DiagLog.log("remote commands: installed")
    }

    func observeSession() {
        let center: NotificationCenter = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let raw: UInt? = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began: Bool = raw == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in
                guard let self else { return }
                self.interruptions += 1
                DiagLog.log("session: interruption \(began ? "began" : "ended")")
                if began { self.interruptionBegan() }
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let reason: UInt = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                self.routeChanges += 1
                DiagLog.log("session: route change reason=\(reason)")
                // The headphones were pulled out: a track still on its way must not start aloud later.
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    self.holdGuests()
                    self.stateChanged()
                }
            }
        })
    }
}

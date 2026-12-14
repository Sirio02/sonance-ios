import AVFoundation
import MediaPlayer
import UIKit

/// Now Playing, remote commands and session notifications of `PlayerModel`. Lock-screen artwork, "mi piace" and
/// ±10 s commands come with slice 5.3.
extension PlayerModel {
    func updateNowPlaying() {
        guard let row: TrackRow = nowPlaying else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: row.title,
            MPMediaItemPropertyArtist: row.artist ?? "",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
        ]
        if let album: String = row.albumTitle { info[MPMediaItemPropertyAlbumTitle] = album }
        let duration: Double = currentDuration
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let position = queuePosition {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = position.index - 1
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = position.count
        }
        let image: UIImage = PlayerArtwork.placeholder
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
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
            }
        })
    }
}

/// The lock-screen image until covers come in slice 5.3: a disc symbol on black (no real cover).
@MainActor
enum PlayerArtwork {
    static let placeholder: UIImage = {
        let config: UIImage.SymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 400, weight: .regular)
        let symbol: UIImage = UIImage(systemName: "opticaldisc", withConfiguration: config) ?? UIImage()
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            symbol.withTintColor(.white).draw(in: CGRect(x: 100, y: 100, width: 400, height: 400))
        }
    }()
}

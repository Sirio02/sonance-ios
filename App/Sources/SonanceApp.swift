import SwiftUI
import UIKit

/// App entry. `PlayerModel` (queue + scratch engine, lock screen; slice 5.0) and `VinylLab` (vinyl measurements,
/// engine adapter) drive the disc; the shell (own tab bar, mini-vinyl, shared transition) and the library, import
/// and recognition services hang off them.
@main
struct SonanceApp: App {
    @State private var player: PlayerModel
    @State private var vinyl: VinylLab
    /// The one disc (S0.3b): texture and angle shared by every disc surface.
    @State private var disc: DiscModel
    @State private var shell: ShellModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        LibraryHost.applyPendingRestoreSettings()  // before any model reads UserDefaults (ADR 0033 #3)
        let playerModel: PlayerModel = PlayerModel.shared
        let lab = VinylLab()
        let discModel = DiscModel(lab: lab)
        LockedGroove.shared.disc = discModel  // turns by itself at the end of the queue (I-04)
        // The disc follows the track (slice 5.1): the current one is shown, the next one's texture is prepared.
        playerModel.onDiscTracks = { [weak discModel] (current: DiscTrack?, next: DiscTrack?) in
            discModel?.setTrack(current)
            discModel?.prepare(next)
        }
        discModel.nowFraction = { [weak playerModel] in  // the circle on the groove (ADR 0058)
            guard let playerModel, playerModel.currentDuration > 0 else { return nil }
            return playerModel.currentTime / playerModel.currentDuration
        }
        discModel.onHandLanded = { [weak playerModel] in playerModel?.sleep.userActed() }
        discModel.onHandLifted = { [weak playerModel] in playerModel?.handLifted() }
        _player = State(initialValue: playerModel)
        _vinyl = State(initialValue: lab)
        _disc = State(initialValue: discModel)
        _shell = State(initialValue: ShellModel(player: playerModel, vinyl: lab, disc: discModel))
        DiagnosticsCenter.shared.start()
        MetricsSubscriber.shared.start()
        BrandFont.applyNavigationBarTitles()
        LibraryHost.shared.onChange = { [weak playerModel] in playerModel?.libraryChanged() }
        LibraryHost.shared.start()  // opens + migrates the library DB off the main actor (ADR 0029)
        MailboxModel.shared.start()
        DiagLog.log("launch state=\(Self.launchState)")
    }

    /// Not a proof that the user opened the app: see `DiagnosticsCenter.start`.
    private static var launchState: String {
        switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }

    var body: some Scene {
        WindowGroup {
            ShellRoot(player: player, vinyl: vinyl, discModel: disc, shell: shell)
                .onOpenURL { url in
                    // Share and "Apri con" go to the import pipeline (ADR 0030 #1); the spike storage no longer
                    // receives shared files.
                    ImportCoordinator.shared.handleOpenedURL(url)
                }
                .modifier(ThemeRoot(store: ThemeStore.shared))
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                player.scenePhaseChanged(toBackground: true)
                DiagnosticsCenter.shared.setForeground(false)
                ImportCoordinator.shared.sceneDidEnterBackground()
                RecognitionCoordinator.shared.sceneDidEnterBackground()
                LoudnessCoordinator.shared.sceneChanged(inFront: false)
                MailboxModel.shared.sceneDidEnterBackground()
            case .active:
                player.scenePhaseChanged(toBackground: false)
                DiagnosticsCenter.shared.setForeground(true)
                ImportCoordinator.shared.sceneDidBecomeActive()
                RecognitionCoordinator.shared.sceneDidBecomeActive()
                LoudnessCoordinator.shared.sceneChanged(inFront: true)
                DiscoverKeeper.shared.sceneDidBecomeActive()
                MailboxModel.shared.sceneDidBecomeActive()
            case .inactive: DiagnosticsCenter.shared.becameInactive()
            @unknown default: break
            }
        }
    }
}

import SwiftUI
import UIKit

/// App entry. `SpikePlayer` (playback through the scratch engine, lock screen, Live Activity, soak counters) and
/// `VinylLab` (vinyl measurements, engine adapter) are the live player and engine adapter until Phase 5; the shell
/// (own tab bar, mini-vinyl, shared transition) and the library, import and recognition services hang off them.
@main
struct SonanceApp: App {
    @State private var player: SpikePlayer
    @State private var vinyl: VinylLab
    /// The one disc (S0.3b): texture and angle shared by every disc surface.
    @State private var disc: DiscModel
    @State private var shell: ShellModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        LibraryHost.applyPendingRestoreSettings()  // before any model reads UserDefaults (ADR 0033 #3)
        let spikePlayer = SpikePlayer()
        let lab = VinylLab()
        let discModel = DiscModel(lab: lab)
        _player = State(initialValue: spikePlayer)
        _vinyl = State(initialValue: lab)
        _disc = State(initialValue: discModel)
        _shell = State(initialValue: ShellModel(player: spikePlayer, vinyl: lab, disc: discModel))
        DiagnosticsCenter.shared.start(launchedInBackground: UIApplication.shared.applicationState == .background)
        MaintenanceTask.register()
        MetricsSubscriber.shared.start()
        BrandFont.applyNavigationBarTitles()
        LibraryHost.shared.start()  // opens + migrates the library DB off the main actor (ADR 0029)
        LibraryPlayback.shared.attach(spikePlayer)  // slice 4.4 play bridge (ADR 0032 #6)
        DiagLog.log("launch state=\(Self.launchState)")
    }

    /// "background" here means the system launched the app without the user, e.g. for a BGProcessingTask.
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
                .overlay(alignment: .top) { DiagnosticsHUDHost(player: player) }
                .modifier(ThemeRoot(store: ThemeStore.shared))
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                player.scenePhaseChanged(toBackground: true)
                DiagnosticsCenter.shared.setForeground(false)
                ImportCoordinator.shared.sceneDidEnterBackground()
                RecognitionCoordinator.shared.sceneDidEnterBackground()
            case .active:
                player.scenePhaseChanged(toBackground: false)
                DiagnosticsCenter.shared.setForeground(true)
                ImportCoordinator.shared.sceneDidBecomeActive()
                RecognitionCoordinator.shared.sceneDidBecomeActive()
            default: break
            }
        }
    }
}

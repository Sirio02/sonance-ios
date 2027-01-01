import SonanceCore
import SwiftUI
import UIKit

/// Root of the app (spike S0.3b): 4 tabs + our tab bar floating over them, the player layer (`VinylScreen` driven by
/// `ShellModel`) and the mini-vinyl as a SwiftUI overlay (ADR 0018). Z-order: tabs < bar < player <
/// mini < splash (cold launch only, `SplashHost`).
///
/// The pages take the whole screen; their stacks end above the bar by themselves (`endsAboveTabBar()`). The keyboard
/// moves neither the pages' frame nor the bar: the stacks avoid it inside.
///
/// This body reads only state that changes at the END of a transition (`playerHooks.isActive`),
/// never `phase`: a transition start must not re-evaluate the root.
struct ShellRoot: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel

    @State private var tab: ShellTab = .home
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            // Under two pages that cross-fade, never the window's black.
            ShellBackdrop()
            // Covered by the player: out of the accessibility tree (changes at transition ends).
            tabContent
                .environment(\.shellScrollReporter, shell.scrollReporter)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .accessibilityHidden(shell.playerHooks.isActive)
            ShellBar(shell: shell, selection: $tab)
                .accessibilityHidden(shell.playerHooks.isActive)

            // Always mounted (opacity 0 while collapsed): an open only animates.
            PlayerLayer(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
                .zIndex(1)
            MiniVinylOverlay(shell: shell)
                .zIndex(2)
            SelfTestOverlay(shell: shell)
                .zIndex(3.5)
            RestoreToast()
                .zIndex(3.6)
            // Cold launch only, over everything; the shell above is built and loads underneath at once.
            SplashHost()
                .zIndex(4)
        }
        .background {
            WindowReader { window in
                shell.mainWindowChanged(window)
            }
        }
        .modifier(TrackEditorPresenter())
        .modifier(TrackTrimmerPresenter())
        .modifier(PlaylistPickerPresenter())
        .modifier(TrackDeletionPresenter())
        .onAppear {
            // Engine for the mini-vinyl's angle only (the IO buffer is the player's, ADR 0043).
            vinyl.attachEngine(player: player)
        }
        .onChange(of: shell.requestedTab) { _, requested in
            guard let requested else { return }
            // Under the player, which starts to close right after: no cross-fade during a flight.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { tab = requested }
            shell.requestedTab = nil
        }
        .onChange(of: DiscoverRouter.shared.requestedAlbum) { _, requested in
            guard let requested else { return }
            DiscoverRouter.shared.requestedAlbum = nil
            shell.requestedDestination = .album(requested)
            shell.requestedTab = .library
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background { shell.selfTest.cancel() }
            // iOS may kill the app in the background: save the shell measurements first.
            if newPhase != .active {
                shell.lab.persistAll()
            }
        }
    }

    /// All four tabs stay alive (scroll position and state survive a tab switch, as with a system
    /// tab bar); only the selected one is visible, hit-testable and in the accessibility tree. A tab change cross-fades
    /// the two pages; nothing moves.
    /// The top edge of every page is the hard one: a search field or a title stays over the list, and with the soft edge
    /// of iOS 26 the rows read through it.
    private var tabContent: some View {
        ZStack {
            tabPage(.home) {
                HomeTab()
            }
            tabPage(.library) {
                LibraryTab(shell: shell)
            }
            tabPage(.discover) {
                DiscoverTab()
            }
            tabPage(.listens) {
                ListensTab(player: player, vinyl: vinyl, shell: shell)
            }
        }
        .scrollEdgeEffectStyle(.hard, for: .top)
    }

    private func tabPage<Content: View>(_ page: ShellTab, @ViewBuilder content: () -> Content) -> some View {
        let selected = tab == page
        return content()
            // Only the opacity: what else changes in the page with the tab is not animated.
            .animation(.easeOut(duration: MotionToken.tabFade)) { view in
                view.opacity(selected ? 1 : 0)
            }
            .allowsHitTesting(selected)
            .accessibilityHidden(!selected)
            .environment(\.isTabVisible, selected)
            .zIndex(selected ? 1 : 0)
    }
}

/// The background of the app, behind the pages. Its own view: the root does not read the theme.
private struct ShellBackdrop: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.background
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// The player layer: its own view, so the phase and chrome opacity are read here and not by the
/// root; `VinylScreen` gets references only (its body is skipped when they did not change).
private struct PlayerLayer: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel

    var body: some View {
        VinylScreen(player: player, lab: vinyl, discModel: discModel, hooks: shell.playerHooks)
            .opacity(shell.chromeOpacity)
            .allowsHitTesting(shell.phase == .expanded)
            .accessibilityHidden(!shell.playerHooks.isActive)
    }
}

/// Reports the hosting window (for the safe area), asynchronously,
/// so the shell's state never changes inside a SwiftUI or UIKit layout pass.
struct WindowReader: UIViewRepresentable {
    let onWindow: @MainActor (UIWindow) -> Void

    func makeUIView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.isUserInteractionEnabled = false
        view.onWindow = onWindow
        return view
    }

    func updateUIView(_ uiView: WindowReaderView, context: Context) {
        uiView.onWindow = onWindow
    }
}

final class WindowReaderView: UIView {
    var onWindow: (@MainActor (UIWindow) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        scheduleReport()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scheduleReport()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        scheduleReport()
    }

    private func scheduleReport() {
        Task { [weak self] in
            guard let self, let window = self.window else { return }
            self.onWindow?(window)
        }
    }
}

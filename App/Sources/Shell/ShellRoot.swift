import SwiftUI
import UIKit

/// Root of the app (spike S0.3b): 4 tabs + our tab bar, the player layer (`VinylScreen` driven by
/// `ShellModel`) and the mini-vinyl as a SwiftUI overlay (ADR 0018). Z-order: tabs < player <
/// mini < HUD < splash (cold launch only, `SplashHost`).
///
/// This body reads only state that changes at the END of a transition (`playerHooks.isActive`),
/// never `phase`: a transition start must not re-evaluate the root.
struct ShellRoot: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel

    @AppStorage("shell.hud") private var showHUD = false
    @State private var tab: ShellTab = .home
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                MiniVinylInsetsProvider(shell: shell) {
                    tabContent
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if shell.usesClassicBar {
                    ClassicMiniBar(shell: shell)
                }
                SonanceTabBar(selection: $tab)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .global).minY
                    } action: { top in
                        shell.setTabBarTop(top)
                    }
            }
            // Covered by the player: out of the accessibility tree (changes at transition ends).
            .accessibilityHidden(shell.playerHooks.isActive)

            // Always mounted (opacity 0 while collapsed): an open only animates.
            PlayerLayer(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
                .zIndex(1)
            MiniVinylOverlay(shell: shell)
                .zIndex(2)
            if showHUD {
                hud
                    .zIndex(3)
            }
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
        .modifier(PlaylistPickerPresenter())
        .onAppear {
            // Engine for the mini-vinyl's angle only (the IO buffer is the player's, ADR 0043).
            vinyl.attachEngine(player: player)
        }
        .onChange(of: shell.requestedTab) { _, requested in
            guard let requested else { return }
            tab = requested
            shell.requestedTab = nil
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background { shell.selfTest.cancel() }
            // iOS may kill the app in the background: save the shell measurements and the mini's place first.
            if newPhase != .active {
                shell.lab.persistAll()
                shell.saveMiniPlace()
            }
        }
    }

    /// All four tabs stay alive (scroll position and state survive a tab switch, as with a system
    /// tab bar); only the selected one is visible, hit-testable and in the accessibility tree.
    private var tabContent: some View {
        ZStack {
            tabPage(.home) {
                HomeTab()
            }
            tabPage(.library) {
                LibraryTab(shell: shell)
            }
            tabPage(.discover) {
                PlaceholderTab(title: "Scopri", symbol: "safari", message: "Scopri arriverà in una fase successiva.")
            }
            tabPage(.settings) {
                SettingsView(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
            }
        }
    }

    private func tabPage<Content: View>(_ page: ShellTab, @ViewBuilder content: () -> Content) -> some View {
        let selected = tab == page
        return content()
            .opacity(selected ? 1 : 0)
            .allowsHitTesting(selected)
            .accessibilityHidden(!selected)
            .environment(\.isTabVisible, selected)
            .zIndex(selected ? 1 : 0)
    }


    /// Shell measurements, polled at 4 Hz (not per frame).
    private var hud: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            Text(shell.lab.hudText())
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .foregroundStyle(Color.green)
                .padding(6)
                .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, 8)
        .padding(.top, 4)
        .allowsHitTesting(false)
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

/// Scopri for now.
struct PlaceholderTab: View {
    let title: LocalizedStringKey
    let symbol: String
    let message: LocalizedStringKey
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ContentUnavailableView(title, systemImage: symbol, description: Text(message))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.background)
                .navigationTitle(title)
        }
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

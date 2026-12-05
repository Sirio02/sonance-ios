import SwiftUI
import UIKit

/// Root of the app (spike S0.3b): 4 tabs + our tab bar, the player layer (`VinylScreen` driven by
/// `ShellModel`) and the mini-vinyl, hosted by the overlay variant chosen in Impostazioni
/// (`@AppStorage("shell.overlay")`, switched live). Z-order: tabs < player < SwiftUI mini < HUD;
/// the UIKit variant's window sits above the whole main window.
///
/// This body reads only state that changes at the END of a transition (`playerHooks.isActive`),
/// never `phase`: a transition start must not re-evaluate the root.
struct ShellRoot: View {
    let player: SpikePlayer
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel

    @AppStorage("shell.overlay") private var variant: OverlayVariant = .swiftUI
    @AppStorage("shell.hud") private var showHUD = false
    @State private var tab: ShellTab = .home
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if variant == .swiftUI {
                MiniVinylOverlay(shell: shell)
                    .zIndex(2)
            }
            if showHUD {
                hud
                    .zIndex(3)
            }
        }
        .background {
            WindowReader { window in
                shell.mainWindowChanged(window)
            }
        }
        .onAppear {
            // Engine for the mini-vinyl's angle only (no IO buffer change, ADR 0017 §6).
            vinyl.attachEngine(player: player)
        }
        .onChange(of: variant, initial: true) { _, newVariant in
            shell.setVariant(newVariant)
        }
        .onChange(of: scenePhase) { _, newPhase in
            // iOS may kill the app in the background: save the shell measurements first.
            if newPhase != .active { shell.lab.persistAll() }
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
                PlaceholderTab(
                    title: "Libreria", symbol: "square.stack", message: "La libreria arriverà in una fase successiva.")
            }
            tabPage(.discover) {
                PlaceholderTab(title: "Scopri", symbol: "safari", message: "Scopri arriverà in una fase successiva.")
            }
            tabPage(.settings) {
                SpikeView(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
            }
        }
    }

    private func tabPage<Content: View>(_ page: ShellTab, @ViewBuilder content: () -> Content) -> some View {
        let selected = tab == page
        return content()
            .opacity(selected ? 1 : 0)
            .allowsHitTesting(selected)
            .accessibilityHidden(!selected)
            .zIndex(selected ? 1 : 0)
    }


    /// Shell measurements, polled at 4 Hz (not per frame).
    private var hud: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            Text(shell.lab.hudText(variant: variant))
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
    let player: SpikePlayer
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

/// Home: 500 synthetic rows to scroll and drag the mini-vinyl over (no real names).
struct HomeTab: View {
    var body: some View {
        NavigationStack {
            List(1...500, id: \.self) { index in
                HStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.title(index))
                        Text("Artista di prova")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
            }
            .listStyle(.plain)
            .navigationTitle("Home")
        }
    }

    static func title(_ index: Int) -> String {
        "Brano " + String(format: "%03d", index)
    }
}

/// Libreria and Scopri for now.
struct PlaceholderTab: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(title, systemImage: symbol, description: Text(message))
                .navigationTitle(title)
        }
    }
}

/// Reports the hosting window (for the safe area and the UIKit overlay's scene), asynchronously,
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

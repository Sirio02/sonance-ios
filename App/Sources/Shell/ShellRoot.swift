import SwiftUI
import UIKit

/// Root of the app (spike S0.3b): 4 tabs + our tab bar, the player layer (`VinylScreen` driven by
/// `ShellModel`) and the mini-vinyl as a SwiftUI overlay (ADR 0018). Z-order: tabs < player <
/// mini < HUD.
///
/// This body reads only state that changes at the END of a transition (`playerHooks.isActive`),
/// never `phase`: a transition start must not re-evaluate the root.
struct ShellRoot: View {
    let player: SpikePlayer
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel
    let tagLab: TagLab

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
            MiniVinylOverlay(shell: shell)
                .zIndex(2)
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
                SettingsView(player: player, vinyl: vinyl, discModel: discModel, shell: shell, tagLab: tagLab)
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
    @Environment(\.theme) private var theme
    @State private var importModel: ImportSectionModel = ImportSectionModel()

    var body: some View {
        NavigationStack {
            List {
                ImportSectionView(model: importModel)
                Section {
                    ForEach(1...500, id: \.self) { index in
                        HStack(spacing: 12) {
                            Image(systemName: "music.note")
                                .foregroundStyle(theme.textSecondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Brano \(Self.number(index))")
                                    .foregroundStyle(theme.textPrimary)
                                Text("Artista di prova")
                                    .font(.caption)
                                    .foregroundStyle(theme.textSecondary)
                            }
                        }
                        .frame(minHeight: 44)
                        .listRowBackground(theme.background)
                        .listRowSeparatorTint(theme.separator)
                    }
                }
            }
            .listStyle(.plain)
            .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("Home")
        }
    }

    /// Three-digit row number of the synthetic list ("Brano 001": the catalog key is "Brano %@").
    static func number(_ index: Int) -> String {
        String(format: "%03d", index)
    }
}

/// Libreria and Scopri for now.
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

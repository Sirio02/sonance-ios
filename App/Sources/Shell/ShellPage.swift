import SonanceCore
import SwiftUI
import UIKit

// What a page of the shell tells it and gets from it: its scrolling, and where it ends above the floating bar.

/// Receives the scrolling of the lists: the Diagnostics "scorrimento" window, so "riposo" is truly idle.
struct ShellScrollReporter: Sendable {
    let report: @MainActor @Sendable (_ scrolling: Bool) -> Void
}

extension EnvironmentValues {
    /// Set once at the root by `ShellRoot`; nil outside the shell (previews, the player's sheets).
    @Entry var shellScrollReporter: ShellScrollReporter? = nil
}

extension View {
    /// Every scroll view under the shell uses this.
    func reportsScrollToShell() -> some View {
        modifier(ShellScrollModifier())
    }

    /// On the root page of each tab's `NavigationStack`, inside it: the stack and every page it pushes end above the tab
    /// bar and scroll under it.
    func endsAboveTabBar() -> some View {
        background {
            TabBarInsetReader()
                .accessibilityHidden(true)
        }
    }
}

private struct ShellScrollModifier: ViewModifier {
    @Environment(\.shellScrollReporter) private var reporter

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                reporter?.report(phase != .idle)
            }
            .onDisappear {
                // A list removed mid-scroll (pop, section change) never reports the end of its scroll.
                reporter?.report(false)
            }
    }
}

/// The inset is given in UIKit, to the stack's `UINavigationController`: its scroll views then end above the bar as they
/// do above a system tab bar. The bottom search field of iOS 26 does not follow it (CI run 52799016776), so the search
/// fields of the app sit under the title (`SearchScope`, `DiscoverTab`).
private struct TabBarInsetReader: UIViewRepresentable {
    func makeUIView(context: Context) -> TabBarInsetView {
        let view = TabBarInsetView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: TabBarInsetView, context: Context) {}
}

/// Finds the navigation controller it is in and gives it the inset. Asynchronously, as `WindowReaderView`: never inside a
/// layout pass. Setting the same inset again does nothing, so the change it causes ends there.
final class TabBarInsetView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        scheduleInset()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        scheduleInset()
    }

    private func scheduleInset() {
        Task { [weak self] in
            self?.applyInset()
        }
    }

    private func applyInset() {
        guard let window: UIWindow = window, let stack: UINavigationController = enclosingStack else { return }
        // What the stack has already: the home indicator.
        let safeBottom: CGFloat = window.safeAreaInsets.bottom
        let inset: CGFloat = CGFloat(MiniVinylLayout.contentInset(safeBottom: Double(safeBottom)))
        let extra: CGFloat = max(0, inset - safeBottom)
        guard abs(stack.additionalSafeAreaInsets.bottom - extra) > 0.5 else { return }
        stack.additionalSafeAreaInsets.bottom = extra
    }

    private var enclosingStack: UINavigationController? {
        var responder: UIResponder? = next
        while let current: UIResponder = responder {
            if let stack: UINavigationController = current as? UINavigationController { return stack }
            responder = current.next
        }
        return nil
    }
}

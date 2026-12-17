import SonanceCore
import SwiftUI

/// How the collapsed player shows (Impostazioni -> Giradischi, SPEC 7.6): the floating mini-vinyl or the
/// "Barra classica" above the tab bar (recommended with VoiceOver / Switch Control).
enum MiniPlayerStyle: String, CaseIterable, Sendable {
    case vinyl
    case classicBar
}

/// What a list is doing, for the shell: any scrolling (the Diagnostics "scorrimento" window, so "riposo" is truly
/// idle) and a fling (the collapsed disc turns translucent meanwhile, SPEC 7.6).
struct MiniVinylScrollActivity: Equatable, Sendable {
    var scrolling: Bool
    var flinging: Bool

    static let idle = MiniVinylScrollActivity(scrolling: false, flinging: false)

    init(scrolling: Bool, flinging: Bool) {
        self.scrolling = scrolling
        self.flinging = flinging
    }

    init(phase: ScrollPhase) {
        self.init(scrolling: phase != .idle, flinging: phase == .decelerating)
    }
}

/// Receives the lists' scroll activity.
struct MiniVinylScrollReporter: Sendable {
    let report: @MainActor @Sendable (_ activity: MiniVinylScrollActivity) -> Void
}

extension EnvironmentValues {
    /// Space every list keeps at its end for the mini-vinyl (slice 5.2b, ADR 0038 #3): set once at the root by
    /// `MiniVinylInsetsProvider`, the same whatever the disc's position (it changes only with the size or the
    /// style), so moving the disc never moves the content. 0 outside the shell (previews, sheets).
    @Entry var miniVinylListMargin: CGFloat = 0
    @Entry var miniVinylScrollReporter: MiniVinylScrollReporter? = nil
}

extension View {
    /// Every scroll view under the shell uses this: the fixed end space for the mini-vinyl and the scroll report.
    func miniVinylClearance() -> some View {
        modifier(MiniVinylClearanceModifier())
    }
}

private struct MiniVinylClearanceModifier: ViewModifier {
    @Environment(\.miniVinylListMargin) private var margin
    @Environment(\.miniVinylScrollReporter) private var reporter

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, margin, for: .scrollContent)
            .onScrollPhaseChange { _, phase in
                reporter?.report(MiniVinylScrollActivity(phase: phase))
            }
            .onDisappear {
                // A list removed mid-scroll (pop, section change) never reports the end of its scroll.
                reporter?.report(.idle)
            }
    }
}

/// Puts the list margin and the scroll reporter in the environment of the tabs. Its own view: it reads only the
/// size and the style (through `ShellModel.listEndMargin`), never the disc's position.
struct MiniVinylInsetsProvider<Content: View>: View {
    let shell: ShellModel
    @ViewBuilder let content: Content

    var body: some View {
        content
            .environment(\.miniVinylListMargin, shell.listEndMargin)
            .environment(\.miniVinylScrollReporter, shell.scrollReporter)
    }
}

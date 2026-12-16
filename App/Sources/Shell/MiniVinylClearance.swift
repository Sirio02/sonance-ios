import SonanceCore
import SwiftUI

/// How the collapsed player shows (Impostazioni -> Giradischi, SPEC 7.6): the floating mini-vinyl or the
/// "Barra classica" above the tab bar (recommended with VoiceOver / Switch Control).
enum MiniPlayerStyle: String, CaseIterable, Sendable {
    case vinyl
    case classicBar
}

/// What scrolling content needs to stay clear of the collapsed mini-vinyl (slice 5.2): the space to
/// reserve at its start / end, and the disc's resting square (global) for overlays that must step aside.
struct MiniVinylInsets: Equatable, Sendable {
    var top: CGFloat
    var bottom: CGFloat
    var exclusion: CGRect?

    static let zero = MiniVinylInsets(top: 0, bottom: 0, exclusion: nil)
}

/// Receives the lists' fling state (the shell turns the disc translucent meanwhile).
struct MiniVinylScrollReporter: Sendable {
    let report: @MainActor @Sendable (_ flinging: Bool) -> Void
}

extension EnvironmentValues {
    /// Set once at the root by `MiniVinylInsetsProvider`; `.zero` outside the shell (previews, sheets).
    @Entry var miniVinylInsets: MiniVinylInsets = .zero
    @Entry var miniVinylScrollReporter: MiniVinylScrollReporter? = nil
}

extension View {
    /// Every scroll view under the shell uses this (instead of a fixed bottom margin): it reserves the
    /// mini-vinyl's space at the start / end of the content and reports flings for the translucency.
    func miniVinylClearance() -> some View {
        modifier(MiniVinylClearanceModifier())
    }
}

private struct MiniVinylClearanceModifier: ViewModifier {
    @Environment(\.miniVinylInsets) private var insets
    @Environment(\.miniVinylScrollReporter) private var reporter

    func body(content: Content) -> some View {
        content
            .contentMargins(.top, insets.top, for: .scrollContent)
            .contentMargins(.bottom, insets.bottom, for: .scrollContent)
            .onScrollPhaseChange { _, phase in
                reporter?.report(phase == .decelerating)
            }
    }
}

/// Puts the shell's clearance in the environment of the tabs. Its own view, so a landing of the disc
/// re-evaluates this body only, not `ShellRoot`.
struct MiniVinylInsetsProvider<Content: View>: View {
    let shell: ShellModel
    @ViewBuilder let content: Content

    var body: some View {
        let clearance = shell.contentClearance
        content
            .environment(
                \.miniVinylInsets,
                MiniVinylInsets(
                    top: CGFloat(clearance.top), bottom: CGFloat(clearance.bottom),
                    exclusion: shell.miniExclusionRect))
            .environment(\.miniVinylScrollReporter, shell.scrollReporter)
    }
}

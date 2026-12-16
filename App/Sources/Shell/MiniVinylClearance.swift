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

/// The part of a scroll view not under its top bars (global y): below the navigation bar and title; the bottom
/// is the frame's bottom (see the measurement below).
private struct VisibleBand: Equatable {
    var top: CGFloat
    var bottom: CGFloat
}

/// Margins measured against the scroll view's own visible band, so the system's bars (large title, Libreria's
/// picker above the list, the iOS 26 search field at the bottom) are counted once whatever the screen.
private struct MiniVinylClearanceModifier: ViewModifier {
    @Environment(\.miniVinylInsets) private var insets
    @Environment(\.miniVinylScrollReporter) private var reporter
    /// Top of the visible band as first laid out (large title expanded, content at its start: the only place
    /// the top margin matters). Taken once per appearance, so a collapsing or rubber-banding title never moves it.
    @State private var visibleTop: CGFloat?
    @State private var visibleBottom: CGFloat?

    func body(content: Content) -> some View {
        let margins: (top: CGFloat, bottom: CGFloat) = Self.margins(
            insets: insets, visibleTop: visibleTop, visibleBottom: visibleBottom)
        content
            .contentMargins(.top, margins.top, for: .scrollContent)
            .contentMargins(.bottom, margins.bottom, for: .scrollContent)
            .onGeometryChange(for: VisibleBand.self) { (proxy: GeometryProxy) -> VisibleBand in
                let frame: CGRect = proxy.frame(in: .global)
                let safe: EdgeInsets = proxy.safeAreaInsets
                // Bottom = the frame's own bottom, not minus the safe area: the iOS 26 search field floats over the
                // content and the margin is not added to its inset (CI screenshot 90, run 49903724112: measured
                // above the field, the last row stayed under the disc). At worst a little extra room at the end.
                return VisibleBand(top: frame.minY + safe.top, bottom: frame.maxY)
            } action: { (band: VisibleBand) in
                if visibleTop == nil { visibleTop = band.top }
                visibleBottom = band.bottom
            }
            .onScrollPhaseChange { _, phase in
                reporter?.report(phase == .decelerating)
            }
            .onDisappear {
                // A list removed mid-fling (pop, section change) never reports the end of its fling.
                reporter?.report(false)
                visibleTop = nil
            }
    }

    /// Top band: from the visible top to the disc's bottom + outset; bottom band: from the disc's top - outset
    /// to the visible bottom. Before the first geometry (or without a disc) the shell's estimate.
    static func margins(
        insets: MiniVinylInsets, visibleTop: CGFloat?, visibleBottom: CGFloat?
    ) -> (top: CGFloat, bottom: CGFloat) {
        guard let disc: CGRect = insets.exclusion else { return (insets.top, insets.bottom) }
        var top: CGFloat = insets.top
        var bottom: CGFloat = insets.bottom
        if insets.top > 0, let visibleTop { top = max(0, disc.maxY - visibleTop) }
        if insets.bottom > 0, let visibleBottom { bottom = max(0, visibleBottom - disc.minY) }
        return (top, bottom)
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

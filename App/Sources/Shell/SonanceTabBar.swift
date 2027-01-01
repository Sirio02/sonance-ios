import SonanceCore
import SwiftUI

/// The four tabs of the shell (SPEC 6).
enum ShellTab: String, CaseIterable, Identifiable, Sendable {
    case home
    case library
    case discover
    case listens

    var id: String { rawValue }

    /// Displayed title, localized (Localizable.xcstrings).
    var title: LocalizedStringKey { LocalizedStringKey(titleKey) }

    /// Italian source string: the catalog key.
    var titleKey: String {
        switch self {
        case .home: "Home"
        case .library: "Libreria"
        case .discover: "Scopri"
        case .listens: "Ascolti"
        }
    }

    /// Our own icon.
    var glyph: Glyph {
        switch self {
        case .home: .home
        case .library: .library
        case .discover: .discover
        case .listens: .listens
        }
    }
}

/// The bottom of the shell, floating over the pages (ADR 0061 #10): the fade, the capsule of the tabs and the well where
/// the mini-vinyl rests (the disc and its progress are `MiniVinylOverlay`'s, above the player). Full window, window
/// coordinates: the places come from `MiniVinylLayout` through `ShellModel`, so the keyboard covers the bar and never lifts
/// it. Touches outside the capsule reach the page underneath.
struct ShellBar: View {
    let shell: ShellModel
    @Binding var selection: ShellTab
    @Environment(\.theme) private var theme

    var body: some View {
        let capsule: CGRect = shell.capsuleRect
        let well: CGRect = shell.wellRect
        ZStack {
            if capsule.width > 0 {
                fade(barTop: capsule.minY)
                SonanceTabBar(selection: $selection)
                    .frame(width: capsule.width, height: capsule.height)
                    .position(x: capsule.midX, y: capsule.midY)
                wellFace
                    .frame(width: well.width, height: well.height)
                    .position(x: well.midX, y: well.midY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    /// The page dissolves into the background behind the bar: over the gap every page leaves above the bar
    /// (`TabBarMetrics.contentGap`), and it is opaque a little below the bar's top edge, so nothing shows between the
    /// capsule and the well.
    private func fade(barTop: CGFloat) -> some View {
        GeometryReader { (proxy: GeometryProxy) in
            let lead: CGFloat = CGFloat(TabBarMetrics.contentGap)
            let top: CGFloat = barTop - lead
            let height: CGFloat = max(lead + 1, proxy.size.height - top)
            let atBar: CGFloat = lead / height
            let opaque: CGFloat = min(1, max(atBar, (lead + CGFloat(TabBarMetrics.fadeOpaqueAfter)) / height))
            let stops: [Gradient.Stop] = [
                Gradient.Stop(color: theme.background.opacity(0), location: 0),
                Gradient.Stop(color: theme.background.opacity(TabBarMetrics.fadeAtBarTop), location: atBar),
                Gradient.Stop(color: theme.background, location: opaque),
                Gradient.Stop(color: theme.background, location: 1),
            ]
            LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                .frame(width: proxy.size.width, height: height)
                .position(x: proxy.size.width / 2, y: top + height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var wellFace: some View {
        Circle()
            .fill(theme.surface)
            .overlay {
                Circle()
                    .strokeBorder(theme.separator, lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

/// Our own tab bar (ADR 0004, 0061): a capsule with four equal cells, our glyph and the Italian label, and the hand line
/// under the selected one. The whole cell is the target (>= 44 pt), with the `.isButton` and `.isSelected` traits; Dynamic
/// Type is capped so the text stays in the capsule. Opaque: no material, no offscreen pass.
struct SonanceTabBar: View {
    @Binding var selection: ShellTab
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ShellTab.allCases) { (tab: ShellTab) in
                Button {
                    selection = tab
                } label: {
                    TabCell(tab: tab, selected: selection == tab)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.title))
                .accessibilityIdentifier("tab.\(tab.rawValue)")  // UI smoke test (not shown to the user)
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        // The round ends of the capsule are no room for a label.
        .padding(.horizontal, CGFloat(Spacing.s))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Capsule()
                .fill(theme.surface)
        }
        .overlay {
            Capsule()
                .strokeBorder(theme.separator, lineWidth: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        // Capped like the system tab bar: every label must fit a quarter of the width.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // One container over the page for the accessibility hit test, which answered with the row under a tab (run
        // 52813399873). The tabs stay elements of their own.
        .accessibilityElement(children: .contain)
    }
}

/// What one tab shows. The line and the firm glyph are always laid out, so nothing moves when the selection does. The
/// active glyph is drawn with a firmer hand: with a cream record its colour alone is too close to the others'.
private struct TabCell: View {
    let tab: ShellTab
    let selected: Bool
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var labelSize: CGFloat = 10.5

    /// The box `GlyphLibrary.tabUnderline` is drawn in.
    private static let lineBox: CGSize = CGSize(width: 22, height: 6)

    var body: some View {
        VStack(spacing: 3) {
            GlyphView(tab.glyph, size: 24)
                .overlay {
                    // It covers the light one whole.
                    GlyphView(tab.glyph, size: 24, isFirm: true)
                        .opacity(selected ? 1 : 0)
                }
            Text(tab.title)
                .font(.system(size: labelSize, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 2)
            HandStrokeShape(GlyphLibrary.tabUnderline, box: Self.lineBox)
                .fill(.foreground)
                .frame(width: Self.lineBox.width, height: Self.lineBox.height)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .foregroundStyle(selected ? theme.accent : theme.textSecondary)
        .animation(.easeOut(duration: MotionToken.tabFade), value: selected)
    }
}

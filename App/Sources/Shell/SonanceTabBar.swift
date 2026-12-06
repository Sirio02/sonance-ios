import SwiftUI

/// The four tabs of the shell (SPEC 6).
enum ShellTab: String, CaseIterable, Identifiable, Sendable {
    case home
    case library
    case discover
    case settings

    var id: String { rawValue }

    /// Displayed title, localized (Localizable.xcstrings).
    var title: LocalizedStringKey { LocalizedStringKey(titleKey) }

    /// Italian source string: the catalog key.
    var titleKey: String {
        switch self {
        case .home: "Home"
        case .library: "Libreria"
        case .discover: "Scopri"
        case .settings: "Impostazioni"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .library: "square.stack.fill"
        case .discover: "safari.fill"
        case .settings: "gearshape.fill"
        }
    }
}

/// Our own tab bar (ADR 0004): SF Symbols + Italian labels, a full-width >= 49 pt target per tab,
/// `.isButton` and `.isSelected` traits, Dynamic Type (capped so the bar never eats the screen),
/// opaque background (no material: no offscreen pass under the mini-vinyl) that extends under the
/// home indicator.
struct SonanceTabBar: View {
    @Binding var selection: ShellTab
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ShellTab.allCases) { tab in
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.symbol)
                            .font(.title3)
                            .accessibilityHidden(true)
                        Text(tab.title)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .frame(maxWidth: .infinity, minHeight: 49)
                    .contentShape(Rectangle())
                    .foregroundStyle(selection == tab ? theme.accent : theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.title))
                .accessibilityIdentifier("tab.\(tab.rawValue)")  // UI smoke test (not shown to the user)
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.top, 4)
        // Capped like the system tab bar: the longest label ("Impostazioni") must fit a quarter of the width.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(theme.surface, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.separator)
                .frame(height: 1 / 3)
                .accessibilityHidden(true)
        }
    }
}

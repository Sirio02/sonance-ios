import SwiftUI

extension View {
    /// The card look of the import and review screens: 14 pt padding, the theme's surface, a 14 pt rounded corner,
    /// full width, leading aligned.
    func cardContainer() -> some View {
        modifier(CardContainerStyle())
    }
}

private struct CardContainerStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// The bordered button of a card (accent tint, at least 44 pt high). Callers add the identifier, label and
/// disabled state they need.
struct CardButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.bordered)
        .tint(theme.accent)
    }
}

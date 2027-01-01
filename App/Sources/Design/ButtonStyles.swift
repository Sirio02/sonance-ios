import SonanceCore
import SwiftUI

/// The two button looks of the pages (docs/DESIGN.md "Buttons"): the action of the page is filled with the accent, every
/// other one is a surface with a line in the accent, so it reads as a button on the page and on a card alike. A disabled
/// button is one look for both: no accent at all, sand text, the separator around it.
struct LibraryButtonStyle: ButtonStyle {
    let prominent: Bool
    /// False: as wide as its words, for a button inside a card.
    var fillsWidth: Bool = true
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: CGFloat(Radius.control), style: .continuous)
        let isFilled: Bool = prominent && isEnabled
        let text: Color = isFilled ? theme.onAccent : (isEnabled ? theme.textPrimary : theme.textSecondary)
        let line: Color = isEnabled ? theme.accent.opacity(0.6) : theme.separator
        return configuration.label
            .labelStyle(ButtonLabelStyle())
            .font(fillsWidth ? Font.headline : Font.subheadline.weight(.semibold))
            .foregroundStyle(text)
            // Before the least height: at large text the button grows with the words, which never reach the outline.
            .padding(.vertical, CGFloat(Spacing.s))
            .frame(maxWidth: fillsWidth ? CGFloat.infinity : nil, minHeight: fillsWidth ? 48 : 44)
            .padding(.horizontal, fillsWidth ? CGFloat(Spacing.m) : CGFloat(Spacing.l))
            .background(isFilled ? theme.accent : theme.surface, in: shape)
            .overlay {
                if !isFilled {
                    shape.strokeBorder(line, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

/// The icon and the words of a button, 10 pt apart everywhere: inside a list the system's own style spreads them as in a
/// row.
private struct ButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon
            configuration.title
        }
    }
}

/// The button of a card: the quiet look, as wide as its words. Callers add the identifier, label and disabled state they
/// need.
struct CardButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(LibraryButtonStyle(prominent: false, fillsWidth: false))
    }
}

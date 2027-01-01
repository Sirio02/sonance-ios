import SonanceCore
import SwiftUI

/// The line around a card.
enum CardOutline: Equatable {
    case none
    case separator
    /// The card of what plays: the accent at 30 % over the separator.
    case playing
}

extension View {
    /// The app's card: the theme's surface, `Radius.card`, 16 pt padding, full width, leading aligned.
    func cardContainer(outline: CardOutline = .none) -> some View {
        modifier(CardContainerStyle(outline: outline))
    }
}

private struct CardContainerStyle: ViewModifier {
    let outline: CardOutline
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let card: RoundedRectangle = RoundedRectangle(cornerRadius: CGFloat(Radius.card), style: .continuous)
        content
            .padding(CGFloat(Spacing.l))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: card)
            .overlay {
                if outline != .none {
                    card.strokeBorder(theme.separator, lineWidth: 1)
                        .allowsHitTesting(false)
                }
                if outline == .playing {
                    card.strokeBorder(theme.accent.opacity(0.3), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// The rows of a form on the theme's surface, between the theme's hairlines: put it on a section, or on a group of them.
    func cardRows() -> some View {
        modifier(CardRowsStyle())
    }

    /// A form or a list of cards on the theme's background, its scrolling reported to the shell.
    func cardForm() -> some View {
        modifier(CardFormStyle())
    }

    /// On the last row of a card when it is a line of text as tall as a finger: the empty half under the words goes into
    /// the card's padding, so the card ends as far from them as it begins from its title.
    func endsCard() -> some View {
        padding(.bottom, -CGFloat(Spacing.m))
    }

    /// The hairline under a form row starts where the card's text does, whatever icon the row has.
    func alignsSeparatorToCard() -> some View {
        alignmentGuide(.listRowSeparatorLeading) { (d: ViewDimensions) -> CGFloat in d[.leading] }
    }
}

private struct CardRowsStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .listRowBackground(theme.surface)
            .listRowSeparatorTint(theme.separator)
            // Cream labels, and their values in the same warm tone made lighter: not the system's white and cool grey.
            .foregroundStyle(theme.textPrimary)
    }
}

private struct CardFormStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .reportsScrollToShell()
            .scrollContentBackground(.hidden)
            .background(theme.background)
    }
}

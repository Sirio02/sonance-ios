import SonanceCore
import SwiftUI

/// One choice of a `ChoiceChips` row.
struct ChoiceChip<Value: Hashable>: Identifiable {
    let value: Value
    let name: LocalizedStringKey
    /// For the UI tests.
    let identifier: String

    var id: Value { value }
}

/// One choice out of a few, always in sight (docs/DESIGN.md "Chips"): a row of capsules, cream with ink text when chosen. The
/// row scrolls when the text is too large for the width, or breaks into more rows when `wraps` is set (a form, where what
/// is beyond the margin is not found). For VoiceOver a group of buttons, the chosen one selected.
struct ChoiceChips<Value: Hashable>: View {
    /// The name of the group for VoiceOver.
    let label: LocalizedStringKey
    let chips: [ChoiceChip<Value>]
    let selection: Value
    /// Left and right of the row: the row itself takes the whole width, so it scrolls edge to edge.
    let margin: CGFloat
    /// On a card, whose ground is the surface, the other chips are one step lighter.
    var isOnCard: Bool = false
    /// Every chip in sight: one row if it fits, else two, else one chip per row.
    var wraps: Bool = false
    let choose: (Value) -> Void

    var body: some View {
        layout
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(label))
    }

    @ViewBuilder private var layout: some View {
        if wraps {
            ViewThatFits(in: .horizontal) {
                row
                twoRows
                stack
            }
        } else {
            ViewThatFits(in: .horizontal) {
                row
                ScrollView(.horizontal, showsIndicators: false) { row }
            }
        }
    }

    private var row: some View {
        line(chips)
    }

    private var twoRows: some View {
        let half: Int = (chips.count + 1) / 2
        return VStack(alignment: .leading, spacing: 0) {
            line(Array(chips.prefix(half)))
            line(Array(chips.dropFirst(half)))
        }
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(chips) { (chip: ChoiceChip<Value>) in
                button(chip)
            }
        }
        .padding(.horizontal, margin)
    }

    private func line(_ shown: [ChoiceChip<Value>]) -> some View {
        HStack(spacing: CGFloat(Spacing.s)) {
            ForEach(shown) { (chip: ChoiceChip<Value>) in
                button(chip)
            }
        }
        .padding(.horizontal, margin)
    }

    private func button(_ chip: ChoiceChip<Value>) -> some View {
        let isSelected: Bool = chip.value == selection
        return Button {
            choose(chip.value)
        } label: {
            Text(chip.name)
        }
        .buttonStyle(ChoiceChipStyle(isSelected: isSelected, isOnCard: isOnCard))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(chip.identifier)
    }
}

/// Disabled, the words stay readable: sand, and only the chosen chip keeps a ground.
private struct ChoiceChipStyle: ButtonStyle {
    let isSelected: Bool
    let isOnCard: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let raised: Color = isOnCard ? theme.separator : theme.surface
        let isFilled: Bool = isSelected && isEnabled
        let other: Color = isSelected || isEnabled ? raised : Color.clear
        return configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(isFilled ? theme.background : theme.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, CGFloat(Spacing.s))
            .background(isFilled ? theme.textPrimary : other, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            // Inside the 44 pt at the usual sizes; at large text, where the capsule is taller, what keeps two rows of chips
            // 8 pt apart.
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

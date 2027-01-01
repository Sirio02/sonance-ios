import SonanceCore
import SwiftUI
import UIKit

// The pieces of "Aggiungi da link" (docs/DESIGN.md "Aggiungi da link").

extension View {
    /// Both faces of the page: cards on the theme's background, 12 apart.
    func mailboxList(identifier: String) -> some View {
        modifier(MailboxListStyle(identifier: identifier))
    }
}

private struct MailboxListStyle: ViewModifier {
    let identifier: String
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .listSectionSpacing(CGFloat(Spacing.m))
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .scrollDismissesKeyboard(.immediately)
            .accessibilityIdentifier(identifier)
    }
}

/// A field with its name above, "Incolla" at its end and, under it, what is wrong with it.
struct MailboxField<Field: View>: View {
    private let label: LocalizedStringKey
    private let problem: String?
    private let paste: MailboxPaste?
    private let field: Field
    @Environment(\.theme) private var theme

    init(
        _ label: LocalizedStringKey, problem: String?, paste: MailboxPaste? = nil, @ViewBuilder field: () -> Field
    ) {
        self.label = label
        self.problem = problem
        self.paste = paste
        self.field = field()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
                .accessibilityHidden(true)
            HStack(spacing: CGFloat(Spacing.m)) {
                field
                    .foregroundStyle(theme.textPrimary)
                    .frame(minHeight: 32)
                if let paste: MailboxPaste = paste { paste }
            }
            if let problem: String = problem {
                MailboxNotice(text: problem, glyph: .warning)
                    .padding(.vertical, 4)
            }
        }
        .padding(.vertical, 2)
    }
}

/// "Incolla": the clipboard is read at the tap only, and the system asks the user by itself.
struct MailboxPaste: View {
    let label: LocalizedStringKey
    let identifier: String
    let take: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            if let text: String = UIPasteboard.general.string { take(text) }
        } label: {
            Text("Incolla")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accent)
                .fixedSize()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The field's own line stays 32 high: the target reaches over the name above and the edge below.
        .padding(.vertical, -6)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
    }
}

/// One thing to know, with its sign.
struct MailboxNotice: View {
    let text: String
    let glyph: Glyph
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CGFloat(Spacing.s)) {
            TextGlyph(glyph, size: 18, relativeTo: .subheadline)
                .foregroundStyle(theme.accent)
            Text(verbatim: text)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The three steps of the bot as three strokes of the pen, gone over in the accent up to the one that runs.
struct MailboxSteps: View {
    private static let box: CGSize = CGSize(width: 36, height: 6)
    private static let centre: [HandPoint] = HandLine.bowed(
        HandPoint(x: 2, y: 3.2), HandPoint(x: 34, y: 2.8), bow: 0.5)
    private static let drawn: HandStroke = HandStroke(spans: [centre], startWidth: 1.6, endWidth: 2.8)
    private static let left: HandStroke = HandStroke(spans: [centre], startWidth: 1.25, endWidth: 1.7)

    let done: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<MailboxText.stepCount, id: \.self) { (index: Int) in
                let isDone: Bool = index < done
                HandStrokeShape(isDone ? MailboxSteps.drawn : MailboxSteps.left, box: MailboxSteps.box)
                    .fill(isDone ? theme.accent : theme.textSecondary.opacity(0.4))
                    .frame(width: MailboxSteps.box.width, height: MailboxSteps.box.height)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A request: what it waits for, its address, the steps, and how to give it up.
struct MailboxRequestRow: View {
    let item: MailboxModel.Item
    /// Being taken away, or asked again.
    let isBusy: Bool
    let onRemove: () -> Void
    let onRetry: () -> Void
    @Environment(\.theme) private var theme

    /// A file that is entering the library is let through.
    static func canRemove(_ item: MailboxModel.Item) -> Bool { return item.state != .importing }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                words
                if MailboxText.canRetry(item.state) {
                    retryLine
                } else {
                    address
                }
                if let done: Int = MailboxText.steps(item.state) { steps(done) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if MailboxRequestRow.canRemove(item) {
                GlyphButton(.close, label: "Togli la richiesta", size: 20, action: onRemove)
                    .foregroundStyle(theme.textSecondary)
                    .disabled(isBusy)
                    // The cross stands on the first line and on the card's inner edge.
                    .padding(.top, -11)
                    .padding(.trailing, -12)
                    .accessibilityIdentifier("mailbox.remove.\(item.id)")
            }
        }
        .padding(.vertical, 2)
        .opacity(isBusy ? 0.6 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mailbox.request.\(item.id)")
    }

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    /// For VoiceOver one element: the state, then the rest with the address.
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: CGFloat(Spacing.s)) {
                if isFailed {
                    TextGlyph(.warning, size: 20)
                        .foregroundStyle(theme.accent)
                }
                Text(verbatim: MailboxText.title(item.state))
                    .foregroundStyle(theme.textPrimary)
            }
            if let detail: String = MailboxText.detail(item.state) {
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: MailboxText.title(item.state)))
        .accessibilityValue(Text(verbatim: spokenValue))
    }

    private var spokenValue: String {
        var parts: [String] = []
        if let detail: String = MailboxText.detail(item.state) { parts.append(detail) }
        if let step: String = stepText { parts.append(step) }
        parts.append(MailboxAddress.shown(item.address))
        return parts.joined(separator: " ")
    }

    private var stepText: String? {
        guard case .working(let step) = item.state else { return nil }
        return String(localized: "Passo \(step) di 3")
    }

    private var address: some View {
        Text(verbatim: MailboxAddress.shown(item.address))
            .font(.footnote)
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.top, 2)
            .accessibilityHidden(true)
    }

    private var retryLine: some View {
        HStack(spacing: CGFloat(Spacing.m)) {
            address
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onRetry) {
                Text("Riprova")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .fixedSize()
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .accessibilityIdentifier("mailbox.retry.\(item.id)")
        }
        // Under the cross, on the same inner edge as "Incolla"; the empty half under the word goes into the row's padding.
        .padding(.trailing, -36)
        .padding(.bottom, -CGFloat(Spacing.m))
    }

    private func steps(_ done: Int) -> some View {
        HStack(spacing: 10) {
            MailboxSteps(done: done)
            if let text: String = stepText {
                Text(verbatim: text)
                    .font(.footnote)
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 20)
    }
}

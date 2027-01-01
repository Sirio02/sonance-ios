import SwiftUI

/// The title of a section of a page (Fraunces 22 / 500), with optional content at its trailing end. The quiet titles of
/// the lists are `SectionTitle`.
struct SectionHeader<Trailing: View>: View {
    private let title: LocalizedStringKey
    private let trailing: Trailing
    @Environment(\.theme) private var theme

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .brandFont(.sectionHeader)
                .foregroundStyle(theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title, trailing: { EmptyView() })
    }
}

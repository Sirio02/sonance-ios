import SonanceCore
import SwiftUI

/// Texts shared by the review list and the detail.
enum ReviewText {
    /// "Da verificare · 72%" or the Italian reason of an Inbox track.
    static func status(_ state: RecognitionState) -> String {
        switch state {
        case .toVerify(let score, _):
            let percent: String = percentText(score)
            return String(localized: "Da verificare") + " · " + percent
        case .inbox(let reason):
            switch reason {
            case .lowConfidence: return String(localized: "Corrispondenza incerta")
            case .noMatch: return String(localized: "Nessuna corrispondenza")
            case .conflict: return String(localized: "Fonti in disaccordo")
            default: return String(localized: "Da rivedere")
            }
        default:
            return String(localized: "Da rivedere")
        }
    }

    static func percentText(_ score: Double) -> String {
        let clamped: Double = min(max(score.isFinite ? score : 0, 0), 1)
        return clamped.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// The tracks recognition could not settle: Inbox and "da verificare" (ADR 0031 #8).
struct ReviewListView: View {
    let model: ReviewModel
    @Environment(\.theme) private var theme
    @State private var items: [ReviewItem] = []
    @State private var loaded: Bool = false

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        List {
            Section {
                ForEach(items) { (item: ReviewItem) in
                    NavigationLink {
                        ReviewDetailView(model: model, item: item)
                    } label: {
                        DisclosureRow { row(item) }
                    }
                    .houseDisclosure()
                    .accessibilityIdentifier("review.row.\(item.id)")
                    .listRowBackground(theme.background)
                    .listRowSeparatorTint(theme.separator)
                    // Nothing stands above the first row: no line either.
                    .listRowSeparator(item.id == items.first?.id ? .hidden : .automatic, edges: .top)
                }
            }
        }
        .navigationTitle("Da rivedere")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if loaded && items.isEmpty {
                EmptyNotice("Niente da rivedere", glyph: .done)
            }
        }
        .libraryList(identifier: "review.list")
        // Runs again when the detail pops and when the library changes under the list.
        .task(id: revision) { await reload() }
    }

    private func reload() async {
        let read: [ReviewItem] = await model.items()
        if Task.isCancelled { return }
        items = read
        loaded = true
    }

    private func row(_ item: ReviewItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(.title3)
                .foregroundStyle(theme.textPrimary)
            if let fileName: String = item.fileName {
                Text(fileName)
                    .font(.footnote)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(ReviewText.status(item.recognition))
                .font(.subheadline)
                .foregroundStyle(theme.accent)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

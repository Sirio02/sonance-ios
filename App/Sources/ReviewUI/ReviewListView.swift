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

    /// "3:34".
    static func duration(ms: Int) -> String {
        let total: Int = max(ms, 0) / 1000
        let seconds: Int = total % 60
        return "\(total / 60):" + (seconds < 10 ? "0" : "") + "\(seconds)"
    }
}

/// The tracks recognition could not settle: Inbox and "da verificare" (ADR 0031 #8).
struct ReviewListView: View {
    let model: ReviewModel
    @Environment(\.theme) private var theme
    @State private var items: [ReviewItem] = []
    @State private var loaded: Bool = false

    var body: some View {
        List {
            Section {
                ForEach(items) { (item: ReviewItem) in
                    NavigationLink {
                        ReviewDetailView(model: model, item: item)
                    } label: {
                        row(item)
                    }
                    .accessibilityIdentifier("review.row.\(item.id)")
                    .listRowBackground(theme.background)
                    .listRowSeparatorTint(theme.separator)
                }
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("Da rivedere")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if loaded && items.isEmpty {
                ContentUnavailableView("Niente da rivedere", systemImage: "checkmark.circle")
            }
        }
        .accessibilityIdentifier("review.list")
        // `onAppear` also runs when the detail pops, so the list reloads after every action.
        .onAppear {
            Task { await reload() }
        }
    }

    private func reload() async {
        items = await model.items()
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

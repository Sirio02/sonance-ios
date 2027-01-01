import Observation
import SonanceCore
import SonanceDiagnostics
import SwiftUI

/// Home's warning in the last 24 hours of the free signature (slice 9.3, rule `SigningCountdown.needsNotice`). Closed
/// until the next launch; once expired it says so again, because then the app does not open any more.
@MainActor
@Observable
final class SigningNoticeModel {
    static let shared: SigningNoticeModel = SigningNoticeModel()

    struct Notice: Equatable {
        let expiration: Date
        let expired: Bool
    }

    /// Changes only when what the card says changes, so the clock does not redraw Home every minute.
    private(set) var notice: Notice? = nil
    @ObservationIgnored private var closed: Notice? = nil

    /// The app has one (`shared`); a test makes its own.
    init() {}

    func refresh() {
        refresh(DiagnosticsCenter.shared.countdown(now: Date()))
    }

    func refresh(_ countdown: SigningCountdown) {
        var next: Notice? = nil
        if countdown.needsNotice, let expiration: Date = countdown.expiration {
            next = Notice(expiration: expiration, expired: countdown.level == .expired)
        }
        if next == closed { next = nil }
        if next != notice { notice = next }
    }

    func close() {
        closed = notice
        notice = nil
    }
}

/// Reads the countdown every minute and when the app comes back.
struct SigningNoticeClock: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task {
                while !Task.isCancelled {
                    SigningNoticeModel.shared.refresh()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { SigningNoticeModel.shared.refresh() }
            }
    }
}

/// The card, on top of Home's list.
struct SigningNoticeSection: View {
    private let model: SigningNoticeModel = SigningNoticeModel.shared
    @Environment(\.theme) private var theme

    var body: some View {
        if let notice: SigningNoticeModel.Notice = model.notice {
            Section {
                card(notice)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
        }
    }

    private func card(_ notice: SigningNoticeModel.Notice) -> some View {
        let when: String = notice.expiration.formatted(date: .abbreviated, time: .shortened)
        let title: LocalizedStringKey = notice.expired ? "Firma scaduta" : "Firma in scadenza"
        let limit: LocalizedStringKey = notice.expired
            ? "Scaduta il \(when): se chiudi Sonance, non si riapre finché non la rinnovi."
            : "Sonance si apre fino al \(when)."
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextGlyph(.warning, isFirm: true)
                    .foregroundStyle(theme.accent)
                Text(title)
                    .foregroundStyle(theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            .font(.headline)
            Text(limit)
                .foregroundStyle(theme.textPrimary)
            step(1, "Collega l'iPhone al PC col cavo, con il PC acceso.")
            step(2, "Reinstalla con Sideloadly la stessa IPA, sopra l'app e con lo stesso Apple ID.")
            step(3, "Non eliminare mai l'app: perderesti la musica.")
            CardButton(title: "Chiudi", action: { model.close() })
                .accessibilityIdentifier("signing.notice.close")
        }
        .font(.subheadline)
        .cardContainer()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("signing.notice")
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(number).")
                .monospacedDigit()
            Text(text)
        }
        .foregroundStyle(theme.textSecondary)
        .accessibilityElement(children: .combine)
    }
}

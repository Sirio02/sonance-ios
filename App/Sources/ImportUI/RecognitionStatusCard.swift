import SwiftUI

/// Home's recognition status (slice 4.5b): what the one-at-a-time recognizer is doing, how long it may take, and why it
/// waits. Same card look as the import cards. Not animated: updates arrive every few seconds.
struct RecognitionStatusCard: View {
    let snapshot: RecognitionSnapshot
    let onRetry: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                title
                    .font(.headline)
                    .foregroundStyle(theme.textPrimary)
                detail
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Riconoscimento dei brani"))
            .accessibilityValue(Text(spokenValue))

            if case .paused = snapshot.activity {
                CardButton(title: "Riprova ora", action: onRetry)
                    .disabled(!snapshot.canRetryNow)
                    .accessibilityIdentifier("recognition.retry")
            }
        }
        .cardContainer()
        .transaction { (transaction: inout Transaction) in transaction.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recognition.card")
    }

    // MARK: Content

    @ViewBuilder private var title: some View {
        switch snapshot.activity {
        case .running(let done, let total):
            Text("Riconosco i brani: \(done) di \(total)")
        case .idle, .paused, .waiting, .background, .disabled:
            Text("Riconoscimento dei brani")
        }
    }

    @ViewBuilder private var detail: some View {
        switch snapshot.activity {
        case .running(let done, let total):
            if total > 0 {
                ProgressView(value: Self.fraction(done: done, total: total))
                    .tint(theme.accent)
            } else {
                ProgressView()
                    .tint(theme.accent)
            }
            if let minutes: Int = Self.minutesLeft(done: done, total: total, average: snapshot.averageSecondsPerTrack) {
                Text("Ancora circa \(minutes) min")
                    .font(.subheadline)
                    .foregroundStyle(theme.textPrimary)
            }
            Text("Uno alla volta, per rispettare i limiti dei servizi")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
        case .paused(let until, let offline):
            Text(Self.pausedText(until: until, offline: offline))
                .font(.subheadline)
                .foregroundStyle(theme.textPrimary)
            pendingLine
        case .waiting(let until):
            Text("Riprende da solo alle \(Self.clock(until))")
                .font(.subheadline)
                .foregroundStyle(theme.textPrimary)
            pendingLine
        case .background:
            Text("Riprende quando riapri Sonance")
                .font(.subheadline)
                .foregroundStyle(theme.textPrimary)
            pendingLine
        case .disabled:
            Text("Ricerche online disattivate")
                .font(.subheadline)
                .foregroundStyle(theme.textPrimary)
            pendingLine
        case .idle:
            pendingLine
        }
    }

    private var pendingLine: some View {
        Text("\(snapshot.pendingCount) brani in attesa")
            .font(.subheadline)
            .foregroundStyle(theme.textSecondary)
    }

    // MARK: Rules

    static func fraction(done: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(max(Double(done) / Double(total), 0), 1)
    }

    /// Whole minutes left (rounded up) from the average seconds per track; `nil` without an average or nothing left.
    static func minutesLeft(done: Int, total: Int, average: Double?) -> Int? {
        guard let average: Double = average, average > 0, total > done else { return nil }
        let seconds: Double = Double(total - done) * average
        return max(1, Int((seconds / 60).rounded(.up)))
    }

    private static func clock(_ date: Date) -> String {
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static func pausedText(until: Date, offline: Bool) -> LocalizedStringKey {
        let time: String = clock(until)
        if offline {
            return "In pausa fino alle \(time) · rete assente"
        }
        return "In pausa fino alle \(time) · servizio occupato"
    }

    private var spokenValue: String {
        switch snapshot.activity {
        case .running(let done, let total):
            let percent: Int = Int((Self.fraction(done: done, total: total) * 100).rounded())
            var text: String = String(localized: "\(percent) per cento, \(done) di \(total)")
            if let minutes: Int = Self.minutesLeft(done: done, total: total, average: snapshot.averageSecondsPerTrack) {
                text += ". " + String(localized: "Ancora circa \(minutes) min")
            }
            return text
        case .paused(let until, let offline):
            let time: String = Self.clock(until)
            let reason: String = offline
                ? String(localized: "In pausa fino alle \(time) · rete assente")
                : String(localized: "In pausa fino alle \(time) · servizio occupato")
            return reason + ". " + String(localized: "\(snapshot.pendingCount) brani in attesa")
        case .waiting(let until):
            return String(localized: "Riprende da solo alle \(Self.clock(until))") + ". "
                + String(localized: "\(snapshot.pendingCount) brani in attesa")
        case .background:
            return String(localized: "Riprende quando riapri Sonance") + ". "
                + String(localized: "\(snapshot.pendingCount) brani in attesa")
        case .disabled:
            return String(localized: "Ricerche online disattivate") + ". "
                + String(localized: "\(snapshot.pendingCount) brani in attesa")
        case .idle:
            return String(localized: "\(snapshot.pendingCount) brani in attesa")
        }
    }
}

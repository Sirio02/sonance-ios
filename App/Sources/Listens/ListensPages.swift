import SonanceCore
import SonanceDiagnostics
import SwiftUI

// The pages behind the tiles of Ascolti, and the one of the record of the year.

/// The look of these pages: a form on the theme's background, its cards on the theme's surface.
private struct ListensFormStyle: ViewModifier {
    let title: LocalizedStringKey

    func body(content: Content) -> some View {
        content
            .cardForm()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Ascolti → Suono: crossfade, even volume, equalizer, "Analogico".
struct SoundPage: View {
    let player: PlayerModel

    var body: some View {
        Form {
            SoundSection(
                equalizer: player.equalizer, analog: player.analog, onCrossfadeChange: { player.applyCrossfade() },
                onEvenVolumeChange: { player.applyEvenVolume() })
                .cardRows()
        }
        .modifier(ListensFormStyle(title: "Suono"))
    }
}

/// Ascolti → Archivio: the backup and the space.
struct ArchivePage: View {
    var body: some View {
        Form {
            BackupSettingsSection()
                .cardRows()
            Section {
                NavigationLink {
                    StorageView()
                } label: {
                    DisclosureRow { Text("Spazio") }
                }
                .houseDisclosure()
                .accessibilityIdentifier("settings.storage")
            }
            .cardRows()
        }
        .modifier(ListensFormStyle(title: "Archivio"))
    }
}

/// Ascolti → Informazioni: what the app is (version, signature, sources).
struct InformationPage: View {
    let openOfficina: () -> Void
    private let diagnostics: DiagnosticsCenter = DiagnosticsCenter.shared

    init(openOfficina: @escaping () -> Void) {
        self.openOfficina = openOfficina
    }

    var body: some View {
        Form {
            Section {
                // Held for two seconds it opens Officina: the only door, on purpose not shown.
                LabeledContent("Versione", value: "\(DiagnosticsCenter.version) (\(DiagnosticsCenter.build))")
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 2) { openOfficina() }
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: Text("Officina")) { openOfficina() }
                    .alignsSeparatorToCard()
                    .accessibilityIdentifier("settings.version")
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    SigningRow(countdown: diagnostics.countdown(now: context.date))
                }
                .alignsSeparatorToCard()
                Button("Ricordamelo un giorno prima", glyph: .bell) {
                    Task { await diagnostics.requestReminder() }
                }
                .alignsSeparatorToCard()
                Text(diagnostics.reminderStatus)
                    .font(.footnote)
                    .secondaryText()
                    .alignsSeparatorToCard()
                NavigationLink {
                    CreditsView()
                } label: {
                    DisclosureRow { Text("Fonti e licenze") }
                }
                .houseDisclosure()
                .alignsSeparatorToCard()
                .accessibilityIdentifier("settings.credits")
            } footer: {
                Text("""
                    Sonance invia solo artista, titolo, album e durata, mai nomi di file o dati tuoi. A Internet Archive \
                    arrivano solo le parole che cerchi, il genere e il disco che apri. A Google, solo quando cerchi \
                    su YouTube, le parole che cerchi e la tua chiave.
                    """)
                    .secondaryText()
            }
            .cardRows()
        }
        .modifier(ListensFormStyle(title: "Informazioni"))
    }
}

/// Days and hours left on the free signature; orange in the last 3 days, red in the last 24 hours (`SigningText.color`).
private struct SigningRow: View {
    let countdown: SigningCountdown
    @Environment(\.theme) private var theme

    var body: some View {
        // The columns of the `Label` in the row below: the icon in the middle of 24, the text 16 after it.
        HStack(alignment: .firstTextBaseline, spacing: CGFloat(Spacing.l)) {
            TextGlyph(glyph, isFirm: true)
                .frame(minWidth: 24)
                .foregroundStyle(SigningText.color(countdown.level, normal: theme.textPrimary))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(SigningText.color(countdown.level, normal: theme.textPrimary))
                if let expiration = countdown.expiration {
                    Text("Scade \(expiration.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.footnote)
                        .secondaryText()
                }
                if countdown.level == .soon || countdown.level == .urgent || countdown.level == .expired {
                    Text("Collega l'iPhone al PC e reinstalla con Sideloadly, sopra l'app e con lo stesso Apple ID.")
                        .font(.footnote)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: LocalizedStringKey {
        guard let parts = countdown.daysAndHours else { return "Scadenza della firma sconosciuta" }
        switch countdown.level {
        case .expired: return "Firma scaduta"
        case .urgent: return "La firma scade tra \(parts.hours) h"
        default: return "Firma valida ancora \(parts.days) g \(parts.hours) h"
        }
    }

    private var glyph: Glyph {
        switch countdown.level {
        case .ok: .seal
        case .soon: .clock
        case .urgent, .expired: .warning
        case .unknown: .question
        }
    }
}

/// Ascolti → Disco dell'anno: the record of the current year (ADR 0049 #4), its one place.
struct YearRecordPage: View {
    let model: StatisticsModel
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            if let record: YearRecord = model.yearRecord {
                YearRecordView(record: record)
                    .padding(CGFloat(PageMetrics.margin))
            }
        }
        .reportsScrollToShell()
        .background(theme.background)
        .navigationTitle("Disco dell'anno")
        .navigationBarTitleDisplayMode(.inline)
    }
}

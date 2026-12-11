import Observation
import SwiftUI

/// Holds the last "Corpus reale" measurement so the Diagnostics report can carry its counts (slice 4.5). Memory only:
/// the failing names stay in the report value, never in the Diagnostics report or the log.
@MainActor
@Observable
final class RealCorpusStore {
    static let shared: RealCorpusStore = RealCorpusStore()

    private(set) var last: RealCorpusReport? = nil
    private(set) var isRunning: Bool = false

    private init() {}

    /// Runs the audit on the open library. Ignored while a run is going.
    func measure() async {
        guard !isRunning else { return }
        isRunning = true
        last = await RealCorpusAudit.runOnLibrary()
        isRunning = false
    }

    /// Lines for the Diagnostics report: counts only (`RealCorpusReport.reportLines`), never names.
    var reportLines: [String] {
        var lines: [String] = ["Corpus reale (SPEC 19 #5):"]
        if let report: RealCorpusReport = last {
            lines += report.reportLines.map { (line: String) -> String in "  " + line }
        } else {
            lines.append("  non misurato in questa sessione")
        }
        return lines
    }
}

/// Impostazioni → Avanzate → Corpus reale: SPEC 19 #5 on the real library. Diagnostics screen: Italian only (ADR 0028).
/// The failing names are real file names: they are shown here and shared only on an explicit tap.
struct RealCorpusView: View {
    /// Rows shown on screen per list; the share text carries all of them.
    private static let visibleNames: Int = 200

    private let store: RealCorpusStore = RealCorpusStore.shared
    private let themeStore: ThemeStore = ThemeStore.shared

    var body: some View {
        Form {
            Section {
                Text(verbatim: "Legge sonance-corpus.tsv, copiato nella cartella Documents di Sonance via cavo (colonne name, artists, title, version).")
                    .font(.footnote)
                Button {
                    Task { await store.measure() }
                } label: {
                    HStack {
                        Text(verbatim: "Misura")
                        if store.isRunning { ProgressView() }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                .disabled(store.isRunning)
                .accessibilityIdentifier("corpus.run")
            }
            Section {
                statusContent
                    .accessibilityIdentifier("corpus.status")
            } header: {
                Text(verbatim: "Stato")
            }
            if let report: RealCorpusReport = store.last, report.libraryReady, report.fileFound, report.headerOK {
                namesSections(report)
            }
        }
        .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(themeStore.colors.background)
        .navigationTitle(Text(verbatim: "Corpus reale"))
        .accessibilityIdentifier("corpus.view")
    }

    @ViewBuilder
    private var statusContent: some View {
        if let report: RealCorpusReport = store.last {
            if !report.libraryReady {
                Text(verbatim: "Libreria non pronta: riprova tra un attimo.")
            } else if !report.fileFound {
                Text(verbatim: "File sonance-corpus.tsv non trovato in Documents.")
            } else if !report.headerOK {
                Text(verbatim: "Intestazione non valida: servono le colonne name, artists, title, version.")
            } else {
                ForEach(Array(report.reportLines.enumerated()), id: \.offset) { item in
                    Text(verbatim: item.element)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        } else {
            Text(verbatim: "Non ancora misurato.")
        }
    }

    @ViewBuilder
    private func namesSections(_ report: RealCorpusReport) -> some View {
        Section {
            nameRows(report.failingNames)
        } header: {
            Text(verbatim: "Nomi non riconosciuti (solo su questo telefono)")
        }
        Section {
            nameRows(report.wrongAcceptedNames)
        } header: {
            Text(verbatim: "Accettati in automatico ma sbagliati (\(report.wrongAcceptedNames.count))")
        }
        Section {
            ShareLink(item: report.shareText) {
                Label(title: { Text(verbatim: "Condividi i nomi") }, icon: { Image(systemName: "square.and.arrow.up") })
            }
            .accessibilityIdentifier("corpus.share")
        } footer: {
            Text(verbatim: "I nomi sono nomi reali di file: escono dal telefono solo se tocchi Condividi.")
        }
    }

    @ViewBuilder
    private func nameRows(_ names: [String]) -> some View {
        if names.isEmpty {
            Text(verbatim: "Nessuno")
                .foregroundStyle(themeStore.colors.textSecondary)
        } else {
            ForEach(Array(names.prefix(RealCorpusView.visibleNames).enumerated()), id: \.offset) { item in
                Text(verbatim: item.element)
                    .font(.footnote)
            }
            if names.count > RealCorpusView.visibleNames {
                Text(verbatim: "… e altri \(names.count - RealCorpusView.visibleNames) (nel testo condiviso)")
                    .font(.footnote)
                    .foregroundStyle(themeStore.colors.textSecondary)
            }
        }
    }
}

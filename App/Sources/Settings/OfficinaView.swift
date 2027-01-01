import SonanceCore
import SwiftUI

/// Officina, the hidden page behind the version row: the self-test, the trial of the television, the shareable report and
/// the log. Without a Mac they are the only way to understand a fault on the phone.
struct OfficinaView: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let shell: ShellModel
    @State private var report: String = ""

    var body: some View {
        Form {
            Group {
                Section {
                    NavigationLink {
                        SelfTestView(shell: shell)
                    } label: {
                        DisclosureRow { Text("Autotest") }
                    }
                    .houseDisclosure()
                    .accessibilityIdentifier("selftest.link")
                    NavigationLink {
                        TVTrialView(shell: shell)
                    } label: {
                        DisclosureRow { Text("Televisore (prova)") }
                    }
                    .houseDisclosure()
                    .accessibilityIdentifier("tv.link")
                }
                Section {
                    Button("Aggiorna report", glyph: .refresh) { refresh() }
                        .alignsSeparatorToCard()
                    ShareLink(item: report) { Label("Condividi report", glyph: .share) }
                        .alignsSeparatorToCard()
                    ShareLink(item: DiagLog.fileURL) { Label("Condividi file di log", glyph: .share) }
                        .alignsSeparatorToCard()
                    NavigationLink {
                        ReportPage(report: report)
                    } label: {
                        DisclosureRow { Text("Mostra report") }
                    }
                    .houseDisclosure()
                    .accessibilityIdentifier("report.link")
                }
            }
            .cardRows()
        }
        .cardForm()
        .navigationTitle("Officina")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
    }

    private func refresh() {
        DiagLog.flush()
        report = DiagnosticsReport.make(player: player, vinyl: vinyl, shell: shell)
    }
}

/// The report on a page of its own, line by line: as one text inside its form it was drawn whole, and the page took about
/// 60 MB (#65).
private struct ReportPage: View {
    let report: String
    @Environment(\.theme) private var theme

    private var lines: [Substring] { report.split(separator: "\n", omittingEmptySubsequences: false) }

    var body: some View {
        let lines: [Substring] = self.lines
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(lines.indices, id: \.self) { (index: Int) in
                    Text(verbatim: String(lines[index]))
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .reportsScrollToShell()
        .background(theme.background)
        .navigationTitle("Report")
        .toolbar {
            ShareLink(item: report) { Label("Condividi report", barGlyph: .share) }
        }
        .onAppear { note("open") }
        .onDisappear { note("closed") }
    }

    private func note(_ step: String) {
        DiagLog.log("report: page \(step) footprint=\((DiagnosticsCenter.physFootprint() ?? 0) / 1_048_576) MB")
    }
}

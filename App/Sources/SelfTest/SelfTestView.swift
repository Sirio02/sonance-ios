import SonanceCore
import SonanceDiagnostics
import SwiftUI

/// Officina → Autotest (slice 5.4).
struct SelfTestView: View {
    let shell: ShellModel

    private var model: SelfTestModel { shell.selfTest }

    var body: some View {
        Form {
            Group {
                Section {
                    Text("Il telefono prova da solo musica, player e liste per circa tre minuti, poi ti chiede 60 secondi di scratch.")
                        .font(.subheadline)
                        .alignsSeparatorToCard()
                    Text("Si sente la musica. Usa l'altoparlante o le cuffie con il filo, non il Bluetooth. Per misurare anche il primo play, chiudi l'app dal multitasking e riaprila prima di iniziare.")
                        .font(.footnote)
                        .secondaryText()
                        .alignsSeparatorToCard()
                    Button("Avvia l'autotest", glyph: .done) { model.start(shell: shell) }
                        .disabled(model.isRunning)
                        .alignsSeparatorToCard()
                        .accessibilityIdentifier("selftest.start")
                    if let message = model.message {
                        Text(verbatim: message)
                            .font(.footnote)
                            .alignsSeparatorToCard()
                            .accessibilityIdentifier("selftest.message")
                    }
                } footer: {
                    Text("Coda, posizione e impostazioni del suono tornano come prima; la musica resta in pausa.")
                        .secondaryText()
                }
                if !model.checks.isEmpty {
                    Section {
                        Text(verbatim: SelfTestRules.summary(model.checks))
                            .font(.headline)
                            .accessibilityIdentifier("selftest.result")
                        ForEach(model.checks) { (check: SelfTestCheck) in
                            SelfTestRow(check: check)
                        }
                    } header: {
                        Text("Risultato")
                            .secondaryText()
                    }
                }
                if let result = SelfTestModel.lastResult, !model.isRunning {
                    Section {
                        ShareLink(item: result) {
                            Label("Condividi l'ultimo risultato", glyph: .share)
                        }
                            .accessibilityIdentifier("selftest.share")
                    }
                }
            }
            .cardRows()
        }
        .cardForm()
        .navigationTitle("Autotest")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One verdict.
struct SelfTestRow: View {
    let check: SelfTestCheck

    private var glyph: Glyph {
        switch check.verdict {
        case .pass: return .done
        case .fail: return .warning
        case .notMeasured: return .remove
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            TextGlyph(glyph, size: 20, relativeTo: .subheadline, isFirm: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: check.title)
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: check.value)
                    .font(.footnote.monospacedDigit())
                Text(verbatim: "\(check.verdict.label) · obiettivo \(check.target)")
                    .font(.caption)
                    .secondaryText()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What shows over the app while the self-test runs: a touch shield (automatic part) and one banner. Its own view:
/// it reads the self-test's state only, which changes once per step.
struct SelfTestOverlay: View {
    let shell: ShellModel

    private var model: SelfTestModel { shell.selfTest }

    var body: some View {
        if model.isRunning {
            ZStack {
                if model.blocksTouches {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0))
                        .accessibilityHidden(true)
                        .ignoresSafeArea()
                }
                VStack {
                    // The scratch needs the disc and the top handle free.
                    if atBottom { Spacer() }
                    banner
                    if !atBottom { Spacer() }
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private var atBottom: Bool {
        switch model.state {
        case .guided(.scratchReady), .guided(.scratchRunning): return true
        default: return false
        }
    }

    private var banner: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .font(.subheadline)
        .foregroundStyle(Color.white)
        .tint(.white)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 14))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("selftest.banner")
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .idle:
            EmptyView()
        case .automatic(let step):
            HStack {
                Text(verbatim: "Autotest \(step.rawValue + 1) di \(SelfTestModel.Step.allCases.count) · \(step.title)")
                Spacer(minLength: 8)
                bannerButton("Annulla") { model.cancel() }
            }
        case .guided(.scratchReady):
            Text("Ora tocca a te: quando premi Inizia, fai scratch col dito sul disco per 60 secondi.")
            HStack {
                bannerButton("Inizia") { model.answer(true) }
                Spacer(minLength: 8)
                bannerButton("Salta") { model.answer(false) }
            }
        case .guided(.scratchRunning):
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(verbatim: "Continua lo scratch · restano \(shell.vinyl.testRemaining ?? 0) s")
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                bannerButton("Annulla") { model.cancel() }
            }
        }
    }

    private func bannerButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

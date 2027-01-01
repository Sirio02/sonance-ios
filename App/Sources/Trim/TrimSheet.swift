import Observation
import SonanceCore
import SwiftUI

/// The track being cut from a list: one sheet at the root of the app, not one per row.
@MainActor
@Observable
final class TrackTrimmer {
    static let shared: TrackTrimmer = TrackTrimmer()
    var row: TrackRow?

    /// Not a guest, which leaves no trace (ADR 0052), and not a file too short to leave ten seconds.
    static func canCut(_ row: TrackRow) -> Bool {
        guard !row.isGuest else { return false }
        return row.fileMs.map { (ms: Int) -> Bool in TrackTrim.canCut(fileMs: ms) } ?? true
    }
}

/// Its own modifier: only this reads the trimmer, not the root.
struct TrackTrimmerPresenter: ViewModifier {
    @Bindable private var trimmer: TrackTrimmer = TrackTrimmer.shared

    func body(content: Content) -> some View {
        content.sheet(item: $trimmer.row) { (row: TrackRow) in TrimSheet(row: row) }
    }
}

/// "Taglia": where a track begins and ends (slice 10.6b, ADR 0064, docs/DESIGN.md "Taglia").
struct TrimSheet: View {
    @State private var model: TrimModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    init(row: TrackRow) {
        _model = State(initialValue: TrimModel(row: row, environment: TrimEnvironment.current))
    }

    private var hasProblem: Binding<Bool> {
        return Binding<Bool>(
            get: { model.problem != nil }, set: { (shown: Bool) in if !shown { model.problem = nil } })
    }

    var body: some View {
        NavigationStack {
            TrimPage(model: model)
                .background(theme.background)
                .navigationTitle("Taglia")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Annulla") { dismiss() }
                            .accessibilityIdentifier("trim.cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Salva") { save() }
                            .disabled(!model.canSave)
                            .accessibilityIdentifier("trim.save")
                    }
                }
        }
        // A cut that was chosen is not lost by a swipe.
        .interactiveDismissDisabled(model.isChanged || model.isSaving)
        .alert("Salvataggio non riuscito", isPresented: hasProblem, presenting: model.problem) { (_: TrimModel.Problem) in
            Button("OK", role: .cancel) {}
        } message: { (problem: TrimModel.Problem) in
            switch problem {
            case .busy: Text("È in corso un backup o un ripristino. Riprova quando è finito.")
            case .failed: Text("Il taglio non è stato salvato. Riprova.")
            }
        }
        .task { await model.open() }
        .onChange(of: PlayerModel.shared.isPlaying) { (_: Bool, plays: Bool) in
            if plays { model.musicStarted() }
        }
        .onDisappear { model.close() }
    }

    private func save() {
        Task {
            if await model.save() { dismiss() }
        }
    }
}

private struct TrimPage: View {
    let model: TrimModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TrimHeader(row: model.row)
                if model.isGone {
                    TrimNotice(text: "Il brano o il suo file non è disponibile adesso. Riprova.")
                } else if model.isTooShort {
                    TrimNotice(text: "Questo brano è troppo corto per tagliarlo.")
                } else if let fileMs: Int = model.fileMs {
                    TrimLength(trim: model.trim, fileMs: fileMs)
                        .padding(.top, 18)
                    TrimStrips(model: model, fileMs: fileMs)
                    TrimNote(model: model)
                        .padding(.top, 8)
                    TrimButtons(model: model, fileMs: fileMs)
                        .padding(.top, 16)
                } else if model.isFileMissing {
                    TrimNotice(text: "Il brano o il suo file non è disponibile adesso. Riprova.")
                }
            }
            .padding(.horizontal, CGFloat(PageMetrics.margin))
            .padding(.top, 14)
            .padding(.bottom, CGFloat(Spacing.xxl))
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("trim.view")
    }
}

private struct TrimHeader: View {
    let row: TrackRow
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            CoverThumbnail(file: row.coverFile, palette: row.palette, points: 64)
            VStack(alignment: .leading, spacing: 0) {
                VersionedTitle.text(row.title, version: row.version, tone: theme.textSecondary)
                    .brandFont(.sectionHeader)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)
                Text(verbatim: LibraryText.artist(row))
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct TrimNotice: View {
    let text: LocalizedStringKey
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .foregroundStyle(theme.textPrimary)
            .padding(.top, CGFloat(Spacing.xxl))
            .accessibilityIdentifier("trim.notice")
    }
}

/// How long the track plays, and how much shorter than the file that is.
private struct TrimLength: View {
    let trim: TrackTrim
    let fileMs: Int
    @Environment(\.theme) private var theme

    var body: some View {
        let detail: (long: String, short: String) = trim.isWhole
            ? (long: String(localized: "il brano intero"), short: String(localized: "il brano intero"))
            : TrimText.shorter(trim, fileMs: fileMs)
        ViewThatFits(in: .horizontal) {
            line(detail.long)
            line(detail.short)
            VStack(alignment: .leading, spacing: 0) {
                number
                Text(verbatim: detail.long)
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("trim.length")
    }

    private func line(_ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CGFloat(Spacing.m)) {
            number
            Text(verbatim: detail)
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var number: some View {
        Text(verbatim: LibraryText.duration(ms: trim.playedMs(fileMs: fileMs)))
            .monospacedDigit()
            .tracking(-1)
            .brandFont(.trackLength)
            .foregroundStyle(theme.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The whole track, the choice between the two cuts, the seconds around the chosen one.
private struct TrimStrips: View {
    let model: TrimModel
    let fileMs: Int
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look: TrimStripLook = TrimStripLook(model, fileMs: fileMs, theme: theme, reduceMotion: reduceMotion)
        VStack(alignment: .leading, spacing: 0) {
            TrimWholeStrip(model: model, look: look)
                .frame(height: TrimWholeStrip.height)
                .accessibilityHidden(true)
                .overlay { TrimHandleElements(model: model, trim: look.trim, fileMs: fileMs) }
                .padding(.top, 36)
            ChoiceChips(
                label: "Punto del taglio",
                chips: [
                    ChoiceChip(
                        value: TrimSide.start, name: "Inizio \(TrimStrip.clock(ms: look.place(of: .start)))",
                        identifier: "trim.side.start"),
                    ChoiceChip(
                        value: TrimSide.end, name: "Fine \(TrimStrip.clock(ms: look.place(of: .end)))",
                        identifier: "trim.side.end"),
                ],
                selection: look.side, margin: 0, wraps: true
            ) { (side: TrimSide) in model.choose(side) }
                .monospacedDigit()
                .padding(.top, 10)
            TrimCloseStrip(model: model, look: look)
                .frame(height: TrimCloseStrip.height)
                .accessibilityHidden(true)
                .padding(.top, 8)
        }
    }
}

/// The two handles for VoiceOver, where they are drawn: one tenth of a second a swipe, or five seconds by an action.
private struct TrimHandleElements: View {
    let model: TrimModel
    let trim: TrackTrim
    let fileMs: Int

    var body: some View {
        GeometryReader { (proxy: GeometryProxy) in
            let scale: TrimScale = TrimScale.whole(
                width: Double(proxy.size.width), inset: Double(TrimWholeStrip.inset), fileMs: fileMs)
            ForEach(TrimSide.allCases, id: \.self) { (side: TrimSide) in
                let ms: Int = TrimStrip.place(of: side, in: trim, fileMs: fileMs)
                Color.clear
                    .frame(width: 44, height: proxy.size.height)
                    .accessibilityElement()
                    .accessibilityLabel(side == .start ? Text("Inizio del brano") : Text("Fine del brano"))
                    .accessibilityValue(Text(verbatim: TrimText.spoken(ms: ms)))
                    .accessibilityAdjustableAction { (direction: AccessibilityAdjustmentDirection) in
                        switch direction {
                        case .increment: model.nudge(side, by: TrackTrim.stepMs)
                        case .decrement: model.nudge(side, by: -TrackTrim.stepMs)
                        @unknown default: break
                        }
                    }
                    .accessibilityAction(named: Text("Avanti di 5 secondi")) { model.nudge(side, by: 5_000) }
                    .accessibilityAction(named: Text("Indietro di 5 secondi")) { model.nudge(side, by: -5_000) }
                    .accessibilityIdentifier("trim.handle.\(side.rawValue)")
                    .position(x: CGFloat(scale.x(ms: ms)), y: proxy.size.height / 2)
            }
        }
        // The strip underneath takes the finger.
        .allowsHitTesting(false)
    }
}

/// How the close strip works, or what is sounding.
private struct TrimNote: View {
    let model: TrimModel
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("trim.note")
    }

    private var text: LocalizedStringKey {
        if model.isFileMissing { return "Il file del brano non si trova: si può tagliare, ma non ascoltare." }
        switch model.trial {
        case .start: return "I primi 5 secondi."
        case .end:
            return model.trim.endMs == nil ? "Gli ultimi 5 secondi." : "Gli ultimi 5 secondi, poi si ferma sul taglio."
        case nil: return "Fai scorrere il solco sotto la puntina: un decimo alla volta."
        }
    }
}

private struct TrimButtons: View {
    let model: TrimModel
    let fileMs: Int

    var body: some View {
        VStack(spacing: CGFloat(Spacing.m)) {
            Button {
                model.toggleTrial()
            } label: {
                Label(listenTitle, glyph: model.trial == nil ? .play : .pause, isFirm: true)
            }
            .buttonStyle(LibraryButtonStyle(prominent: true))
            .disabled(!model.canListen)
            .accessibilityIdentifier("trim.listen")
            if let silence: TrackTrim = model.offeredSilence {
                let seconds: Int = TrimText.seconds(cutBy: silence, fileMs: fileMs)
                Button {
                    model.removeSilence()
                } label: {
                    // The dot stays with the word before it: never alone at the end of a line.
                    Label("Togli il silenzio\u{00A0}· \(seconds)\u{00A0}s", glyph: .trim, isFirm: true)
                }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityLabel(Text("Togli il silenzio, \(seconds) secondi"))
                .accessibilityIdentifier("trim.silence")
            } else if !model.trim.isWhole {
                Button {
                    model.restore()
                } label: {
                    Label("Ripristina", glyph: .restore, isFirm: true)
                }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityIdentifier("trim.restore")
            }
        }
        .disabled(model.isSaving)
    }

    private var listenTitle: LocalizedStringKey {
        if model.trial != nil { return "Ferma" }
        return model.side == .start ? "Ascolta l'inizio" : "Ascolta la fine"
    }
}

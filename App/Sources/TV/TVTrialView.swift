import SonanceAudio
import SonanceCore
import SwiftUI

/// Officina → Televisore (prova), slice 11.2: a measuring tool, not the product (`TVTrialModel`).
struct TVTrialView: View {
    let shell: ShellModel
    @State private var isAddressWrong: Bool = false
    @FocusState private var isTyping: Bool
    @Environment(\.theme) private var theme

    private var model: TVTrialModel { TVTrialModel.shared }

    var body: some View {
        Form {
            Group {
                linkSection
                if !model.isBusy {
                    televisionsSection
                    addressSection
                }
                choicesSection
                if let numbers: TVLinkNumbers = model.numbers {
                    delaySection(numbers)
                    televisionSection(numbers)
                    phoneSection(numbers)
                }
            }
            .cardRows()
        }
        .cardForm()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Televisore (prova)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.open(shell: shell) }
        .onDisappear { model.close() }
    }

    // MARK: The link

    private var linkSection: some View {
        Section {
            TVNumberRow("Collegamento", stateText)
                .accessibilityIdentifier("tv.state")
            if case .linked(let name, let androidLevel) = model.phase {
                TVNumberRow("Televisore", "\(name) · Android API \(androidLevel)")
            }
            if model.isBusy {
                Button("Scollega", glyph: .close) { model.disconnect() }
                    .alignsSeparatorToCard()
                    .accessibilityIdentifier("tv.disconnect")
            }
        } footer: {
            Text("Resta su questa pagina: se torni indietro il collegamento si chiude e il telefono suona di nuovo. Puoi cambiare scheda, aprire il lettore e bloccare il telefono.")
                .secondaryText()
        }
    }

    private var stateText: String {
        switch model.phase {
        case .idle: return "Scollegato"
        case .connecting: return "Mi collego…"
        case .linked: return "Collegato"
        case .ended(let reason): return reason
        }
    }

    private var televisionsSection: some View {
        Section {
            if model.found.isEmpty {
                Text(verbatim: searchText)
                    .font(.subheadline)
                    .secondaryText()
                    .alignsSeparatorToCard()
            }
            ForEach(model.found) { (television: TVFound) in
                Button {
                    model.connect(to: television.target)
                } label: {
                    Label {
                        Text(verbatim: "Collega «\(television.name)»")
                    } icon: {
                        TextGlyph(.link)
                    }
                }
                .alignsSeparatorToCard()
                .accessibilityIdentifier("tv.found")
            }
            Button("Cerca di nuovo", glyph: .refresh) { model.search() }
                .alignsSeparatorToCard()
                .accessibilityIdentifier("tv.search")
        } header: {
            Text("Televisori trovati")
                .secondaryText()
        }
    }

    private var searchText: String {
        guard let problem: String = model.searchProblem else {
            return "Cerco… Apri Sonance sul televisore, sulla stessa rete Wi-Fi."
        }
        return "La ricerca non parte (\(problem)). Controlla Impostazioni, Privacy e sicurezza, Rete locale: Sonance deve essere accesa."
    }

    private var addressSection: some View {
        Section {
            TextField(
                "Indirizzo del televisore", text: Bindable(model).address,
                prompt: Text(verbatim: "<indirizzo>").foregroundStyle(theme.textSecondary))
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isTyping)
                .frame(minHeight: 32)
                .onSubmit { connectToAddress() }
                .onChange(of: model.address) { (_: String, _: String) in isAddressWrong = false }
                .accessibilityIdentifier("tv.address")
            if isAddressWrong {
                Text("Non sembra un indirizzo.")
                    .font(.footnote)
                    .alignsSeparatorToCard()
            }
            Button("Collega", glyph: .link) { connectToAddress() }
                .disabled(model.address.isEmpty)
                .alignsSeparatorToCard()
                .accessibilityIdentifier("tv.connect")
        } header: {
            Text("Oppure a mano")
                .secondaryText()
        } footer: {
            Text("È scritto sullo schermo del televisore.")
                .secondaryText()
        }
    }

    private func connectToAddress() {
        isTyping = false
        isAddressWrong = !model.connectToAddress()
    }

    // MARK: The choices

    private var choicesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: CGFloat(Spacing.xs)) {
                Text("Da dove prendo il suono")
                    .font(.subheadline)
                    .accessibilityHidden(true)
                ChoiceChips<OutputCaptureSource>(
                    label: "Da dove prendo il suono",
                    chips: [
                        ChoiceChip<OutputCaptureSource>(value: .renderRing, name: "Anello", identifier: "tv.source.ring"),
                        ChoiceChip<OutputCaptureSource>(value: .mixerTap, name: "Tap", identifier: "tv.source.tap"),
                    ],
                    selection: model.source, margin: 0, isOnCard: true, wraps: true
                ) { (source: OutputCaptureSource) in
                    model.source = source
                }
            }
            .alignsSeparatorToCard()
            Toggle("Zittisci il telefono", isOn: Bindable(model).silencesPhone)
                .disabled(model.source == .mixerTap)
                .accessibilityIdentifier("tv.silence")
            Toggle("Manda l'immagine del disco", isOn: Bindable(model).sendsArt)
                .accessibilityIdentifier("tv.art")
        } header: {
            Text("Prova")
                .secondaryText()
        } footer: {
            Text("Si scelgono prima di collegare. Con Tap il telefono suona sempre: abbassane il volume.")
                .secondaryText()
        }
        .disabled(model.isBusy)
    }

    // MARK: The numbers

    private func delaySection(_ n: TVLinkNumbers) -> some View {
        Section {
            TVNumberRow("Adesso", n.isDelayFresh ? milliseconds(n.delay.latest) : "-")
            TVNumberRow("Minimo", delay(n, n.delay.least))
            TVNumberRow("Medio", delay(n, n.delay.mean))
            TVNumberRow("Massimo", delay(n, n.delay.most))
        } header: {
            Text("Ritardo")
                .secondaryText()
        } footer: {
            Text("Quanto dopo il telefono suona il televisore, senza il tempo che il televisore aggiunge dopo l'uscita HDMI.")
                .secondaryText()
        }
    }

    private func televisionSection(_ n: TVLinkNumbers) -> some View {
        Section {
            TVNumberRow("Scorta di suono", milliseconds(n.bufferMilliseconds))
            TVNumberRow("Scorta minima", milliseconds(n.bufferLeast))
            TVNumberRow("Vuoti", "\(n.underruns)")
            TVNumberRow("Campioni scartati", "\(n.televisionDropped)")
            TVNumberRow("Campioni inseriti", "\(n.televisionInserted)")
            TVNumberRow("Fotogrammi al secondo", TVTrialModel.number(n.drawnPerSecond, digits: 1))
            TVNumberRow("Andata e ritorno", milliseconds(n.roundTrip, digits: 1))
        } header: {
            Text("Televisore")
                .secondaryText()
        }
    }

    private func phoneSection(_ n: TVLinkNumbers) -> some View {
        Section {
            TVNumberRow("Frequenza", "\(Int(n.sampleRate)) Hz")
            TVNumberRow("Campioni per callback", "\(n.callbackFrames)")
            TVNumberRow("Mandati al secondo", "\(Int(n.sentFramesPerSecond)) · \(Int(n.sentKilobytesPerSecond)) kB")
            TVNumberRow("Persi nella cattura", "\(n.captureLost)")
            TVNumberRow("Scartati per la rete", "\(n.senderDropped)")
        } header: {
            Text("Telefono")
                .secondaryText()
        }
    }

    private func delay(_ n: TVLinkNumbers, _ value: Double) -> String {
        return n.delay.count == 0 ? "-" : milliseconds(value)
    }

    private func milliseconds(_ value: Double?, digits: Int = 0) -> String {
        guard let value else { return "-" }
        return "\(TVTrialModel.number(value, digits: digits)) ms"
    }
}

/// A name and its value, one under the other when the text is large. VoiceOver reads them together.
private struct TVNumberRow: View {
    private let title: LocalizedStringKey
    private let value: String

    init(_ title: LocalizedStringKey, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: CGFloat(Spacing.m)) {
                Text(title)
                    .fixedSize()
                Spacer(minLength: 0)
                valueText
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                valueText
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .alignsSeparatorToCard()
        .accessibilityElement(children: .combine)
    }

    private var valueText: some View {
        Text(verbatim: value)
            .monospacedDigit()
            .secondaryText()
    }
}

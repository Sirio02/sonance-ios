import SonanceCore
import SwiftUI
import UIKit

/// What is typed to link the bot. It lives as long as the sheet and is emptied as soon as the link works.
struct MailboxLinkDraft: Equatable {
    var token: String = ""
    var chat: String = ""

    var isEmpty: Bool { return token.isEmpty && chat.isEmpty }
    var isComplete: Bool { return !token.isEmpty && !chat.isEmpty }
}

/// "Aggiungi da link" (slice 10.6), from Home's "Importa" menu: the link with the user's personal Telegram bot, then the
/// requests of audio files.
struct MailboxSheet: View {
    private let model: MailboxModel = MailboxModel.shared
    @State private var draft: MailboxLinkDraft = MailboxLinkDraft()
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Aggiungi da link")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Chiudi") { dismiss() }
                            .accessibilityIdentifier("mailbox.close")
                    }
                }
        }
        // Text typed is not lost by a swipe.
        .interactiveDismissDisabled(!draft.isEmpty)
        .onDisappear { model.clearArrival() }
    }

    @ViewBuilder private var content: some View {
        if model.isLinked {
            MailboxRequestsPage(model: model)
        } else if model.isStarting {
            theme.background
                .ignoresSafeArea()
        } else {
            MailboxLinkPage(model: model, draft: $draft)
        }
    }
}

/// Not linked: what this is, the two fields, "Collega".
private struct MailboxLinkPage: View {
    private enum Focus: Hashable {
        case token
        case chat
    }

    let model: MailboxModel
    @Binding var draft: MailboxLinkDraft
    @State private var outcome: MailboxModel.LinkOutcome? = nil
    @State private var isLinking: Bool = false
    @FocusState private var focus: Focus?
    @Environment(\.theme) private var theme

    var body: some View {
        List {
            Section { intro }
            Section {
                tokenField
                chatField
                    .listRowSeparator(.hidden, edges: .bottom)
                linkButton
                    .listRowSeparator(.hidden)
            } footer: {
                Text("Il token resta su questo iPhone e non viene più mostrato.")
                    .secondaryText()
            }
            .cardRows()
        }
        .mailboxList(identifier: "mailbox.link.view")
    }

    private var intro: some View {
        VStack(spacing: CGFloat(Spacing.s)) {
            TextGlyph(.link, size: 44, relativeTo: .largeTitle)
                .foregroundStyle(theme.accent)
                .padding(.bottom, CGFloat(Spacing.xs))
            Text("Un tuo bot personale di Telegram, sul computer di casa, consegna qui i brani che gli chiedi con un link.")
                .foregroundStyle(theme.textPrimary)
            Text("Funziona quando quel computer è acceso.")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
    }

    private var tokenField: some View {
        MailboxField(
            "Token del bot", problem: tokenProblem,
            paste: MailboxPaste(label: "Incolla il token", identifier: "mailbox.token.paste") { (text: String) in
                draft.token = text
            }
        ) {
            SecureField(
                "Token del bot", text: $draft.token,
                prompt: Text("Come te lo ha dato Telegram").foregroundStyle(theme.textSecondary))
                // Not a password of the user: the system offers neither to fill it nor to save it.
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: Focus.token)
                .submitLabel(.next)
                .onSubmit { focus = .chat }
                .accessibilityIdentifier("mailbox.token")
        }
        .onChange(of: draft.token) { (_: String, _: String) in
            if outcome == .wrongToken || outcome == .noNetwork { outcome = nil }
        }
    }

    private var chatField: some View {
        MailboxField("Numero della tua chat", problem: chatProblem) {
            TextField(
                "Numero della tua chat", text: $draft.chat,
                prompt: Text("Solo cifre").foregroundStyle(theme.textSecondary))
                .keyboardType(.numberPad)
                .focused($focus, equals: Focus.chat)
                .accessibilityIdentifier("mailbox.chat")
        }
        .onChange(of: draft.chat) { (_: String, _: String) in
            if outcome == .wrongChat || outcome == .noNetwork { outcome = nil }
        }
    }

    private var linkButton: some View {
        let title: LocalizedStringKey = isLinking ? "Mi collego…" : "Collega"
        return VStack(spacing: CGFloat(Spacing.s)) {
            if let problem: String = generalProblem {
                MailboxNotice(text: problem, glyph: outcome == .noNetwork ? .offline : .warning)
            }
            Button(action: link) { Text(title) }
                .buttonStyle(LibraryButtonStyle(prominent: true))
                .disabled(isLinking || !draft.isComplete)
                .accessibilityIdentifier("mailbox.link")
        }
        .padding(.bottom, CGFloat(Spacing.xs))
    }

    private var tokenProblem: String? {
        guard outcome == .wrongToken else { return nil }
        return String(localized: "Telegram non riconosce questo token. Copialo di nuovo da dove hai creato il bot.")
    }

    private var chatProblem: String? {
        guard outcome == .wrongChat else { return nil }
        return String(localized: "Il bot non trova questa chat. Controlla il numero, e scrivi almeno una volta al bot.")
    }

    private var generalProblem: String? {
        switch outcome {
        case .noNetwork:
            return String(localized: "Telegram non risponde. Controlla la connessione e riprova.")
        case .notSaved:
            return String(localized: "L'iPhone non è riuscito a conservare il collegamento. Riprova.")
        case .linked, .wrongToken, .wrongChat, .none:
            return nil
        }
    }

    private func link() {
        guard !isLinking, draft.isComplete else { return }
        let typed: MailboxLinkDraft = draft
        focus = nil
        outcome = nil
        isLinking = true
        Task {
            let answer: MailboxModel.LinkOutcome = await model.link(token: typed.token, chat: typed.chat)
            isLinking = false
            if answer == .linked {
                draft = MailboxLinkDraft()
            } else {
                outcome = answer
                speak(problemText)
            }
        }
    }

    private var problemText: String? { return tokenProblem ?? chatProblem ?? generalProblem }

    private func speak(_ text: String?) {
        if let text: String = text { AccessibilityNotification.Announcement(text).post() }
    }
}

/// Linked: a field for the address, the requests, newest first, and "Scollega".
private struct MailboxRequestsPage: View {
    let model: MailboxModel
    @State private var address: String = ""
    @State private var problem: MailboxModel.AddOutcome? = nil
    /// Requests being taken away or asked again.
    @State private var busy: Set<String> = []
    @State private var notRemoved: Bool = false
    @State private var asksUnlink: Bool = false
    @State private var notUnlinked: Bool = false
    @FocusState private var isTyping: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        list
            .onChange(of: model.lastArrival) { (_: MailboxModel.Arrival?, new: MailboxModel.Arrival?) in
                guard let arrival: MailboxModel.Arrival = new else { return }
                AccessibilityNotification.Announcement(MailboxText.spoken(arrival)).post()
            }
            .alert("Richiesta non tolta", isPresented: $notRemoved) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Sta già entrando in libreria, oppure Telegram non risponde. Riprova tra poco.")
            }
            .alert("Scollegare il bot?", isPresented: $asksUnlink) {
                Button("Scollega", role: .destructive) { unlink() }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Sonance dimentica il token e la chat. Le richieste aperte restano al bot.")
            }
            .alert("Non sono riuscito a scollegare il bot. Riprova.", isPresented: $notUnlinked) {
                Button("OK", role: .cancel) {}
            }
    }

    private var list: some View {
        let requests: [MailboxModel.Item] = model.requests.reversed()
        let animation: Animation? = reduceMotion ? nil : Animation.easeOut(duration: MotionToken.quick)
        return List {
            Section { addCard }
                .cardRows()
            if let text: String = connectionProblem {
                Section {
                    MailboxNotice(text: text, glyph: model.connection == .refused ? .warning : .offline)
                        .accessibilityIdentifier("mailbox.connection")
                }
                .cardRows()
            }
            if let arrival: MailboxModel.Arrival = model.lastArrival {
                Section { arrivalCard(arrival) }
                    .cardRows()
            }
            if !requests.isEmpty {
                Section {
                    ForEach(requests) { (item: MailboxModel.Item) in row(item) }
                }
                .cardRows()
            } else if model.lastArrival == nil {
                Section {
                    EmptyNotice(
                        "Nessuna richiesta", glyph: .link,
                        detail: "Incolla l'indirizzo di un brano: il bot lo consegna e il brano entra in libreria.")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            Section { unlinkButton }
        }
        .animation(animation, value: model.requests)
        .mailboxList(identifier: "mailbox.view")
    }

    // MARK: - Asking

    private var addCard: some View {
        VStack(spacing: CGFloat(Spacing.m)) {
            MailboxField(
                "Indirizzo del brano", problem: addProblem,
                paste: MailboxPaste(label: "Incolla l'indirizzo", identifier: "mailbox.address.paste") {
                    (text: String) in
                    address = text
                    problem = nil
                }
            ) {
                TextField(
                    "Indirizzo del brano", text: $address,
                    prompt: Text(verbatim: "https://…").foregroundStyle(theme.textSecondary))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($isTyping)
                    .onSubmit { add() }
                    .accessibilityIdentifier("mailbox.address")
            }
            Button(action: add) { Text("Aggiungi") }
                .buttonStyle(LibraryButtonStyle(prominent: true))
                .disabled(address.isEmpty || model.isAdding)
                .accessibilityIdentifier("mailbox.add")
        }
        .padding(.bottom, CGFloat(Spacing.xs))
        // Only what the user types clears the message: an address put back by a failed retry keeps it.
        .onChange(of: address) { (_: String, _: String) in
            if isTyping { problem = nil }
        }
    }

    private var addProblem: String? {
        guard let problem: MailboxModel.AddOutcome = problem else { return nil }
        // Telegram refuses the link: the card below says it.
        if problem == .noNetwork && model.connection == .refused { return nil }
        return MailboxText.problem(problem)
    }

    private var connectionProblem: String? {
        switch model.connection {
        case .fine:
            return nil
        case .noNetwork:
            // Said once: already under the field.
            if problem == .noNetwork { return nil }
            return String(localized: "Telegram non risponde: controlla la connessione. Le richieste restano qui.")
        case .refused:
            return String(localized: "Telegram non accetta più il token o la chat. Scollega il bot qui sotto e collegalo di nuovo.")
        }
    }

    private func add() {
        guard !model.isAdding, !address.isEmpty else { return }
        let typed: String = address
        isTyping = false
        problem = nil
        Task { await send(typed) }
    }

    private func send(_ typed: String) async {
        let outcome: MailboxModel.AddOutcome = await model.add(address: typed)
        if outcome == .added {
            if address == typed { address = "" }
            return
        }
        if address.isEmpty { address = typed }
        problem = outcome
        if let text: String = addProblem { AccessibilityNotification.Announcement(text).post() }
    }

    // MARK: - The requests

    private func row(_ item: MailboxModel.Item) -> some View {
        MailboxRequestRow(
            item: item, isBusy: busy.contains(item.id), onRemove: { remove(item) }, onRetry: { retry(item) }
        )
        .alignsSeparatorToCard()
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if MailboxRequestRow.canRemove(item) {
                // No destructive role: the row goes only when the box was written.
                Button {
                    remove(item)
                } label: {
                    Label("Togli", menuGlyph: .close)
                }
                .tint(theme.separator)
            }
        }
    }

    private func remove(_ item: MailboxModel.Item) {
        guard !busy.contains(item.id) else { return }
        busy.insert(item.id)
        Task {
            _ = await takeAway(item)
            busy.remove(item.id)
        }
    }

    private func retry(_ item: MailboxModel.Item) {
        guard !busy.contains(item.id), !model.isAdding else { return }
        busy.insert(item.id)
        problem = nil
        Task {
            let isGone: Bool = await takeAway(item)
            busy.remove(item.id)
            if isGone { await send(item.address) }
        }
    }

    /// False, and said, when the request is still there.
    private func takeAway(_ item: MailboxModel.Item) async -> Bool {
        if await model.dismiss(id: item.id) { return true }
        // Gone by itself meanwhile: nothing to say.
        let isThere: Bool = model.requests.contains { (other: MailboxModel.Item) -> Bool in other.id == item.id }
        if isThere { notRemoved = true }
        return false
    }

    private func arrivalCard(_ arrival: MailboxModel.Arrival) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: CGFloat(Spacing.s)) {
                TextGlyph(arrival.isInLibrary ? .done : .warning, size: 20)
                    .foregroundStyle(theme.accent)
                Text(verbatim: MailboxText.title(arrival))
                    .foregroundStyle(theme.textPrimary)
            }
            Text(verbatim: MailboxFileName.title(arrival.name))
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(2)
            if !arrival.isInLibrary {
                Text("Lo trovi in Inbox, in Home, con il motivo.")
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mailbox.arrival")
    }

    // MARK: - The link

    private var unlinkButton: some View {
        Button {
            asksUnlink = true
        } label: {
            Text("Scollega")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Scollega il bot"))
        .accessibilityIdentifier("mailbox.unlink")
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func unlink() {
        Task {
            let isDone: Bool = await model.unlink()
            if !isDone { notUnlinked = true }
        }
    }
}

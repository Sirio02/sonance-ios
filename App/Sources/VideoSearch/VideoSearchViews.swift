import SonanceCore
import SonanceServices
import SwiftUI
import UIKit

// The search on YouTube (docs/DESIGN.md "Cerca su YouTube"): the row under the library's results, and the page it opens.

/// The last row of the library's search: the words go to YouTube only when it is tapped.
struct VideoSearchRow: View {
    let words: String
    private let store: VideoSearchStore = VideoSearchStore.shared
    @Environment(\.theme) private var theme

    init(words: String) {
        self.words = words
    }

    var body: some View {
        let isOpen: Bool = store.canOpen(words)
        Group {
            if isOpen {
                NavigationLink(value: LibraryDestination.videos(words)) { card(isOpen: true) }
                    .houseDisclosure()
            } else {
                // Not a disabled link: the system would dim the line that says when the searches come back.
                card(isOpen: false)
            }
        }
        .padding(.top, CGFloat(Spacing.s))
        .listRowInsets(EdgeInsets(
            top: 4, leading: CGFloat(PageMetrics.margin), bottom: 4, trailing: CGFloat(PageMetrics.margin)))
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
        .accessibilityIdentifier("search.youtube")
        .modifier(VideoSearchClock(store: store))
        .task { await store.start() }
    }

    private func card(isOpen: Bool) -> some View {
        HStack(spacing: CGFloat(Spacing.m)) {
            TextGlyph(.search, size: 24)
                .foregroundStyle(isOpen ? theme.accent : theme.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cerca «\(words)» su YouTube")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isOpen ? theme.textPrimary : theme.textSecondary)
                    .lineLimit(2)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isOpen {
                GlyphView(.chevronForward, size: 16)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .padding(.horizontal, CGFloat(Spacing.l))
        .padding(.vertical, CGFloat(Spacing.m))
        .background(theme.surface, in: RoundedRectangle(cornerRadius: CGFloat(Radius.control), style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch store.keyState {
        case .unknown: return " "
        case .unreadable: return String(localized: "La tua chiave non è leggibile ora")
        case .missing: return String(localized: "Serve una tua chiave di Google, una volta sola")
        case .present:
            if store.left > 0 { return VideoSearchWords.left(store.left) }
            return String(localized: "Ricerche finite, tornano \(VideoSearchWords.comeBack(store.nextDay))")
        }
    }
}

/// Has the count read again when the app comes to the front and when the day of the searches ends.
private struct VideoSearchClock: ViewModifier {
    let store: VideoSearchStore
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
                if phase == .active { store.readClock() }
            }
            .task(id: store.left == 0) {
                while !Task.isCancelled {
                    // One second past midnight on the Pacific coast.
                    try? await Task.sleep(for: .seconds(max(store.nextDay.timeIntervalSinceNow, 0) + 1))
                    if !Task.isCancelled { store.readClock() }
                }
            }
    }
}

/// The page: the key the first time, then the results.
struct VideoSearchPage: View {
    private let store: VideoSearchStore = VideoSearchStore.shared
    @State private var text: String
    @State private var model: VideoSearchModel = VideoSearchModel(store: VideoSearchStore.shared)
    @Environment(\.theme) private var theme

    init(words: String) {
        _text = State(wrappedValue: words)
    }

    var body: some View {
        content
            .navigationTitle("YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(VideoSearchClock(store: store))
            .task { await store.start() }
            .onChange(of: store.keyState, initial: true) { (_: VideoSearchStore.KeyState, new: VideoSearchStore.KeyState) in
                // The tap on the row was the request; coming back to the page asks nothing.
                if new == .present, model.phase == .idle || model.phase == .failed(.wrongKey) || model.phase == .failed(.notAllowed) {
                    model.search(text)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch store.keyState {
        case .unknown:
            theme.background
                .ignoresSafeArea()
        case .unreadable:
            DiscoverFullNotice(glyph: .warning) {
                DiscoverNotice(
                    text: "L'iPhone non riesce a leggere la tua chiave. Riprova tra poco.", identifier: "youtube.unreadable",
                    button: "Riprova", buttonIdentifier: "youtube.unreadable.retry"
                ) {
                    Task { await store.start() }
                }
            }
        case .missing:
            VideoSearchKeyPage(store: store)
        case .present:
            VideoSearchResults(store: store, model: model, text: $text)
        }
    }
}

private struct VideoSearchResults: View {
    let store: VideoSearchStore
    let model: VideoSearchModel
    @Binding var text: String
    @State private var copied: String? = nil
    @State private var asksToForget: Bool = false
    @State private var notForgotten: Bool = false
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isEmpty: Bool { return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        List {
            if isEmpty {
                recents
            } else {
                header
                found
            }
            terms
        }
        .libraryList(identifier: "youtube.results")
        // As in the library: under the title, always in sight.
        .searchable(
            text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Cerca su YouTube"))
        .onSubmit(of: .search) { model.search(text) }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .scrollDismissesKeyboard(.immediately)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = nil }
        }
        .onChange(of: model.phase) { (_: VideoSearchModel.Phase, new: VideoSearchModel.Phase) in
            if case .failed(let failure) = new { speak(VideoSearchWords.problem(failure)) }
        }
        .alert("Togliere la chiave?", isPresented: $asksToForget) {
            Button("Togli", role: .destructive) { forget() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Sonance dimentica la chiave e le ultime ricerche. Per cercare di nuovo dovrai incollarla ancora.")
        }
        .alert("Non sono riuscito a togliere la chiave. Riprova.", isPresented: $notForgotten) {
            Button("OK", role: .cancel) {}
        }
    }

    private func speak(_ words: String) { AccessibilityNotification.Announcement(words).post() }

    private func forget() {
        Task {
            if await !store.forgetKey() { notForgotten = true }
        }
    }

    // MARK: - The parts of the list

    private var header: some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CGFloat(Spacing.s)))
            : AnyLayout(HStackLayout(spacing: CGFloat(Spacing.m)))
        return layout {
            VideoSearchLogo(words: model.words)
            VideoSearchCounter(left: store.left)
                .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
        }
        .plainRow(theme)
    }

    @ViewBuilder private var found: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .searching:
            ProgressView()
                .tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 160)
                .accessibilityLabel(Text("Cerco su YouTube…"))
                .plainRow(theme)
        case .done:
            if model.hits.isEmpty {
                EmptyNotice("Nessun risultato", glyph: .search, detail: "Niente su YouTube per «\(model.words)».")
                    .frame(maxWidth: .infinity)
                    .plainRow(theme)
                    .accessibilityIdentifier("youtube.empty")
            }
            rows
        case .failed(let failure):
            problem(failure)
            // The rows of the search before: said, or they would pass for the answer to the new words.
            if !model.hits.isEmpty, model.hitsWords != model.words {
                SectionTitle(text: "Risultati di «\(model.hitsWords)»")
            }
            rows
        }
    }

    private var rows: some View {
        ForEach(model.hits) { (hit: VideoHit) in
            VideoHitRow(hit: hit, isCopied: copied == hit.id) { copy(hit) }
        }
    }

    private func copy(_ hit: VideoHit) {
        UIPasteboard.general.string = hit.address
        copied = hit.id
        speak(String(localized: "Link copiato"))
    }

    @ViewBuilder private func problem(_ failure: VideoSearchError) -> some View {
        if failure == .dayIsOver, store.left > 0 {
            // The new day began with the page open.
            DiscoverNotice(
                text: "Le ricerche sono tornate.", identifier: "youtube.back", button: "Riprova",
                buttonIdentifier: "youtube.back.retry"
            ) {
                model.search(model.words)
            }
            .padding(.vertical, CGFloat(Spacing.l))
            .plainRow(theme)
        } else if failure == .dayIsOver {
            EmptyNotice(
                "Per oggi basta così", glyph: .clock,
                detail: "Le ricerche di oggi sono finite. Tornano \(VideoSearchWords.comeBack(store.nextDay)).")
                .frame(maxWidth: .infinity)
                .plainRow(theme)
                .accessibilityIdentifier("youtube.over")
        } else {
            let isAboutKey: Bool = failure == .wrongKey || failure == .notAllowed
            VStack(spacing: CGFloat(Spacing.m)) {
                MailboxNotice(text: VideoSearchWords.problem(failure), glyph: failure == .offline ? .offline : .warning)
                HStack(spacing: CGFloat(Spacing.m)) {
                    CardButton(title: "Riprova") { model.search(model.words) }
                        .accessibilityIdentifier("youtube.retry")
                    if isAboutKey {
                        CardButton(title: "Cambia la chiave") { asksToForget = true }
                    }
                }
            }
            .padding(.vertical, CGFloat(Spacing.l))
            .plainRow(theme)
        }
    }

    /// Nothing typed: the last searches. Today's open again for free.
    @ViewBuilder private var recents: some View {
        HStack {
            Spacer(minLength: 0)
            VideoSearchCounter(left: store.left)
        }
        .plainRow(theme)
        if !store.ledger.recents.isEmpty {
            SectionTitle(text: "Ultime ricerche")
            ForEach(store.ledger.recents, id: \.words) { (recent: VideoSearchLedger.Recent) in
                Button {
                    text = recent.words
                    model.search(recent.words)
                } label: {
                    HStack(spacing: CGFloat(Spacing.m)) {
                        TextGlyph(.clock, size: 20)
                            .foregroundStyle(theme.textSecondary)
                        Text(verbatim: recent.words)
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(theme.background)
                .listRowSeparatorTint(theme.separator)
                .accessibilityIdentifier("youtube.recent.\(recent.words)")
            }
        }
        Button { asksToForget = true } label: {
            Text("Togli la chiave")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .plainRow(theme)
        .accessibilityIdentifier("youtube.forget")
    }

    private var terms: some View {
        Text("Risultati di YouTube. [Termini di servizio](https://www.youtube.com/t/terms) · [Norme sulla privacy di Google](https://policies.google.com/privacy)")
            .font(.caption)
            .foregroundStyle(theme.textSecondary)
            .tint(theme.accent)
            .padding(.vertical, CGFloat(Spacing.s))
            .plainRow(theme)
    }
}

private extension View {
    /// A row that is part of the page, not of the list of results.
    func plainRow(_ theme: ThemeColors) -> some View {
        listRowInsets(EdgeInsets(
            top: 6, leading: CGFloat(PageMetrics.margin), bottom: 6, trailing: CGFloat(PageMetrics.margin)))
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
    }
}

/// YouTube's logo as Google gives it for a dark ground: never recoloured, at least 20 pt high, and a link to YouTube (its
/// branding guidelines). The file carries its own clear space, half of its height.
private struct VideoSearchLogo: View {
    private static let height: CGFloat = 44
    let words: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            var parts: URLComponents? = URLComponents(string: "https://www.youtube.com/results")
            parts?.queryItems = [URLQueryItem(name: "search_query", value: words)]
            if let url: URL = parts?.url { openURL(url) }
        } label: {
            Image("YouTubeLogo")
                .resizable()
                .scaledToFit()
                .frame(height: Self.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Its clear space goes over the page margin: the mark stands on the edge of the pictures.
        .padding(.leading, -Self.height * 0.355)
        .accessibilityLabel(Text("Apri questa ricerca in YouTube"))
        .accessibilityIdentifier("youtube.logo")
    }
}

/// The searches left, as a ring that shortens. In the accent for the last ten.
private struct VideoSearchCounter: View {
    private static let box: CGSize = CGSize(width: 20, height: 20)
    private static let ring: HandStroke = HandStroke(
        spans: [HandLine.arc(center: HandPoint(x: 10, y: 10), radius: 7.8, from: -90, sweep: 360, grow: 0, every: 20)],
        startWidth: 1.8, endWidth: 2.6)

    let left: Int
    @Environment(\.theme) private var theme

    var body: some View {
        let part: Double = Double(left) / Double(VideoSearchLedger.dailyLimit)
        HStack(spacing: CGFloat(Spacing.s)) {
            ZStack {
                HandStrokeShape(Self.ring, box: Self.box)
                    .fill(theme.separator)
                if left > 0 {
                    HandStrokeShape(Self.ring, box: Self.box, to: part)
                        .fill(theme.accent)
                }
            }
            .frame(width: Self.box.width, height: Self.box.height)
            .accessibilityHidden(true)
            Text(verbatim: VideoSearchWords.left(left))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(left < 10 ? theme.accent : theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("youtube.left")
    }
}

/// A video: the row opens it in YouTube, the sign at its end copies its link. The picture is YouTube's own, whole, with nothing
/// over it and no hand-cut frame (its rules forbid changing the results).
private struct VideoHitRow: View {
    let hit: VideoHit
    let isCopied: Bool
    let copy: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility sizes the words need the whole width: under the picture.
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CGFloat(Spacing.s)))
            : AnyLayout(HStackLayout(spacing: CGFloat(Spacing.m)))
        HStack(spacing: 0) {
            Button {
                if let url: URL = URL(string: hit.address) { openURL(url) }
            } label: {
                layout {
                    picture
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: hit.title)
                            .font(.subheadline)
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(3)
                        Text(verbatim: isCopied ? String(localized: "Link copiato") : VideoSearchWords.detail(hit))
                            .font(.caption.weight(isCopied ? .semibold : .regular))
                            .foregroundStyle(isCopied ? theme.accent : theme.textSecondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(hit.title), \(VideoSearchWords.detail(hit))"))
            .accessibilityHint(Text("Apre il video in YouTube"))
            .accessibilityIdentifier("youtube.hit.\(hit.id)")
            Button(action: copy) {
                GlyphView(isCopied ? .done : .duplicate, size: 24)
                    .foregroundStyle(theme.accent)
                    .frame(width: 48, height: 60)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Copia il link"))
            .accessibilityIdentifier("youtube.copy.\(hit.id)")
        }
        .listRowInsets(EdgeInsets(top: 10, leading: CGFloat(PageMetrics.margin), bottom: 10, trailing: 4))
        .listRowBackground(theme.background)
        .listRowSeparatorTint(theme.separator)
    }

    private var picture: some View {
        AsyncImage(url: hit.thumbnail) { (image: Image) in
            image
                .resizable()
                .scaledToFit()
        } placeholder: {
            theme.surface
        }
        .frame(width: 120, height: 67.5)
        .accessibilityHidden(true)
    }
}

/// No key yet: what it is for, the field, and what using it means.
private struct VideoSearchKeyPage: View {
    let store: VideoSearchStore
    @State private var typed: String = ""
    @State private var outcome: VideoSearchStore.KeyOutcome? = nil
    @State private var isChecking: Bool = false
    @FocusState private var isTyping: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        List {
            Section { intro }
            Section {
                field
                    .listRowSeparator(.hidden)
                button
                    .listRowSeparator(.hidden)
            } footer: {
                Text(
                    "Continuando accetti i [Termini di servizio di YouTube](https://www.youtube.com/t/terms) e le [Norme sulla privacy di Google](https://policies.google.com/privacy). La ricerca usa i servizi API di YouTube: a Google vanno la chiave e le parole che cerchi. Le ultime cinque ricerche restano su questo iPhone.")
                    .secondaryText()
                    .tint(theme.accent)
            }
            .cardRows()
        }
        .mailboxList(identifier: "youtube.key.view")
        .reportsScrollToShell()
    }

    private var intro: some View {
        VStack(spacing: CGFloat(Spacing.s)) {
            TextGlyph(.search, size: 44, relativeTo: .largeTitle)
                .foregroundStyle(theme.accent)
                .padding(.bottom, CGFloat(Spacing.xs))
            Text("Per cercare su YouTube serve una tua chiave di Google. La crei una volta sola.")
                .foregroundStyle(theme.textPrimary)
            Text("Dà 100 ricerche al giorno e resta su questo iPhone: non va nei backup.")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
    }

    private var field: some View {
        MailboxField(
            "Chiave", problem: problem,
            paste: MailboxPaste(label: "Incolla la chiave", identifier: "youtube.key.paste") { (text: String) in typed = text }
        ) {
            SecureField(
                "Chiave", text: $typed, prompt: Text("Quella della console di Google").foregroundStyle(theme.textSecondary))
                // Not a password of the user: the system offers neither to fill it nor to save it.
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isTyping)
                .submitLabel(.done)
                .onSubmit(save)
                .accessibilityIdentifier("youtube.key")
        }
        .onChange(of: typed) { (_: String, _: String) in outcome = nil }
    }

    private var button: some View {
        Button(action: save) { Text(isChecking ? "Verifico…" : "Verifica e salva") }
            .buttonStyle(LibraryButtonStyle(prominent: true))
            .disabled(isChecking || typed.isEmpty)
            .padding(.bottom, CGFloat(Spacing.xs))
            .accessibilityIdentifier("youtube.key.save")
    }

    private var problem: String? {
        switch outcome {
        case .wrongKey:
            return String(localized: "Google non riconosce questa chiave. Copiala di nuovo dalla console.")
        case .notAllowed:
            return VideoSearchWords.problem(.notAllowed)
        case .noAnswer:
            return String(localized: "Google non risponde. Controlla la connessione e riprova.")
        case .notSaved:
            return String(localized: "L'iPhone non è riuscito a conservare la chiave. Riprova.")
        case .saved, .none:
            return nil
        }
    }

    private func save() {
        guard !isChecking, !typed.isEmpty else { return }
        isTyping = false
        outcome = nil
        isChecking = true
        Task {
            let answer: VideoSearchStore.KeyOutcome = await store.save(key: typed)
            isChecking = false
            outcome = answer
            if answer == .saved {
                typed = ""
            } else if let words: String = problem {
                AccessibilityNotification.Announcement(words).post()
            }
        }
    }
}

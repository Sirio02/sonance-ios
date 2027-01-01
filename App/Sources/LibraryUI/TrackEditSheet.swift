import Observation
import SonanceCore
import SonanceData
import SwiftUI

/// The track whose data is being edited from a list: one sheet at the root of the app, not one per row.
@MainActor
@Observable
final class TrackEditor {
    static let shared: TrackEditor = TrackEditor()
    var row: TrackRow?
}

/// Its own modifier: only this reads the editor, not the root.
struct TrackEditorPresenter: ViewModifier {
    @Bindable private var editor: TrackEditor = TrackEditor.shared

    func body(content: Content) -> some View {
        content.sheet(item: $editor.row) { (row: TrackRow) in TrackEditSheet(row: row) }
    }
}

/// What the form holds. A name keeps its id while it is typed, so its field keeps the focus.
struct TrackDraft: Sendable, Equatable {
    struct Artist: Sendable, Equatable, Identifiable {
        let id: Int
        var name: String
        /// Of the first artist it does not count: the first is always the main one.
        var role: ArtistRole = .primary
    }

    static let maxArtists: Int = 12

    var title: String
    var version: String
    var artists: [Artist]
    var album: String

    init(title: String, version: String? = nil, artists: [String], album: String? = nil) {
        self.init(
            title: title, version: version,
            credits: artists.map { (name: String) -> ArtistCredit in ArtistCredit(name: name) }, album: album)
    }

    init(title: String, version: String? = nil, credits: [ArtistCredit], album: String? = nil) {
        self.title = title
        self.version = version ?? ""
        self.artists = (credits.isEmpty ? [ArtistCredit(name: "")] : credits).enumerated().map {
            (item: (offset: Int, element: ArtistCredit)) -> Artist in
            Artist(id: item.offset, name: item.element.name, role: item.element.role)
        }
        self.album = album ?? ""
    }

    init(_ record: TrackRecord) {
        self.init(
            title: record.title, version: record.version,
            credits: record.artists.map { (artist: TrackArtist) -> ArtistCredit in
                ArtistCredit(name: artist.name, role: artist.role)
            },
            album: record.albumTitle)
    }

    /// Fills the form with a proposal of the catalogues. What they do not know stays: the version, the producers, and the album
    /// when the proposal has none (iTunes gives a title and artists only).
    mutating func take(_ candidate: StoredCandidate) {
        let match: AppliedMatch = AppliedMatch(candidate)
        title = match.title
        let producers: [ArtistCredit] = values.artists.filter { (artist: ArtistCredit) -> Bool in artist.role == .producer }
        // New ids: the fields are new ones, whatever was being typed in the old.
        let next: Int = (artists.map { (artist: Artist) -> Int in artist.id }.max() ?? -1) + 1
        artists = (match.artists + producers).prefix(TrackDraft.maxArtists).enumerated().map {
            (item: (offset: Int, element: ArtistCredit)) -> Artist in
            Artist(id: next + item.offset, name: item.element.name, role: item.element.role)
        }
        if candidate.catalogSource?.isMusicBrainz == true, let found: String = match.albumTitle, !found.isEmpty { album = found }
    }

    /// What to ask the catalogues; nil without a title and an artist.
    func lookupWords(durationMs: Int?) -> TrackLookup.Words? {
        let values: TrackCorrection = self.values
        let words: TrackLookup.Words = TrackLookup.Words(
            title: values.title, artist: values.artists.first?.name ?? "", version: values.version, durationMs: durationMs)
        return words.isEnough ? words : nil
    }

    mutating func addArtist() {
        guard artists.count < TrackDraft.maxArtists else { return }
        let last: Int = artists.map { (artist: Artist) -> Int in artist.id }.max() ?? -1
        artists.append(Artist(id: last + 1, name: ""))
    }

    /// The first field always stays.
    mutating func removeArtist(id: Int) {
        guard artists.count > 1 else { return }
        artists.removeAll { (artist: Artist) -> Bool in artist.id == id }
    }

    /// What to store, nil without a title or an artist.
    var correction: TrackCorrection? {
        let values: TrackCorrection = self.values
        return values.title.isEmpty || values.artists.isEmpty ? nil : values
    }

    /// The fields without spaces around and without empty names.
    var values: TrackCorrection {
        var credits: [ArtistCredit] = []
        for artist: Artist in artists {
            let name: String = TrackDraft.trimmed(artist.name)
            if !name.isEmpty { credits.append(ArtistCredit(name: name, role: credits.isEmpty ? .primary : artist.role)) }
        }
        let title: String = TrackDraft.trimmed(self.title)
        let version: String = TrackDraft.trimmed(self.version)
        let album: String = TrackDraft.trimmed(self.album)
        return TrackCorrection(
            title: title, version: version.isEmpty ? nil : version, artists: credits, album: album.isEmpty ? nil : album)
    }

    private static func trimmed(_ text: String) -> String {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The versions of a song one tap away in "Modifica dati".
enum TrackVersionChoice: String, CaseIterable {
    case live, remix, cover, acoustic, unplugged, demo

    /// What is stored and shown after the title.
    var word: String {
        switch self {
        case .live: return "Live"
        case .remix: return "Remix"
        case .cover: return "Cover"
        case .acoustic: return "Acoustic"
        case .unplugged: return "Unplugged"
        case .demo: return "Demo"
        }
    }
}

/// "Modifica dati": title, artists, version and album of any track (slice 6.6, ADR 0047), and a new lookup (ADR 0066).
struct TrackEditSheet: View {
    let row: TrackRow
    @State private var original: TrackDraft?
    @State private var draft: TrackDraft = TrackDraft(title: "", artists: [])
    @State private var unavailable: Bool = false
    @State private var busy: Bool = false
    @State private var failed: Bool = false
    @State private var lookup: TrackLookupModel = TrackLookupModel()
    /// The proposal the form was filled with.
    @State private var taken: StoredCandidate?
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var isChanged: Bool {
        guard let original else { return false }
        return draft.values != original.values
    }

    /// A proposal that says what the form already said still brings its recording and its cover.
    private var canSave: Bool { return !busy && (isChanged || taken != nil) && draft.correction != nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { (proxy: ScrollViewProxy) in
                List {
                    if original != nil {
                        trackSection
                        artistSection
                        albumSection
                        lookupSection(proxy)
                    } else if unavailable {
                        Text("Il brano o il suo file non è disponibile adesso. Riprova.")
                            .foregroundStyle(theme.textPrimary)
                            .listRowBackground(theme.surface)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(theme.background)
                .onChange(of: lookup.phase) { (_: TrackLookupModel.Phase, new: TrackLookupModel.Phase) in
                    if case .found = new { withAnimation { proxy.scrollTo(Self.lookupID, anchor: .top) } }
                }
            }
            // Shorter than the menu entry that opens it: between the two buttons "Modifica dati" is cut at large text.
            .navigationTitle("Modifica")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                        .accessibilityIdentifier("track.edit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("track.edit.save")
                }
            }
        }
        // Text typed is not lost by a swipe.
        .interactiveDismissDisabled(isChanged || busy)
        .accessibilityIdentifier("track.edit")
        .alert("Salvataggio non riuscito. Riprova.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
        .task {
            guard original == nil else { return }
            if let read: TrackDraft = try? await LibraryData.draft(of: row) {
                draft = read
                original = read
            } else {
                unavailable = true
            }
        }
    }

    private var trackSection: some View {
        Section {
            field("Titolo", text: $draft.title, identifier: "track.edit.title")
                .id(Self.titleID)
            field("Versione", prompt: "Per esempio Live o Remix", text: $draft.version, identifier: "track.edit.version")
                .listRowSeparator(.hidden, edges: .bottom)
            versionChips
        }
        .listRowBackground(theme.surface)
    }

    /// The usual ones in one tap; the field above takes any other word. A second tap takes it off.
    private var versionChips: some View {
        let typed: String = SearchKey.make(draft.version)
        return ChoiceChips(
            label: "Versione",
            chips: TrackVersionChoice.allCases.map { (choice: TrackVersionChoice) -> ChoiceChip<String> in
                ChoiceChip(value: SearchKey.make(choice.word), name: LocalizedStringKey(choice.word), identifier: "track.edit.version.\(choice.rawValue)")
            },
            selection: typed, margin: 0, isOnCard: true, wraps: true
        ) { (key: String) in
            let word: String? = TrackVersionChoice.allCases.map { (choice: TrackVersionChoice) -> String in choice.word }
                .first { (word: String) -> Bool in SearchKey.make(word) == key }
            draft.version = key == typed ? "" : word ?? ""
        }
    }

    private static let lookupID: String = "track.edit.lookup.section"

    /// "Cerca di nuovo": proposals for the words typed so far. A tap fills the form; only "Salva" writes.
    private func lookupSection(_ proxy: ScrollViewProxy) -> some View {
        Section {
            Button("Cerca di nuovo", glyph: .search) {
                guard let words: TrackLookup.Words = draft.lookupWords(durationMs: row.fileMs) else { return }
                UIApplication.shared.closeKeyboard()
                lookup.search(words)
            }
            .frame(minHeight: 44)
            .foregroundStyle(theme.accent)
            .disabled(draft.lookupWords(durationMs: nil) == nil || lookup.phase == .searching)
            .accessibilityIdentifier("track.edit.lookup")
            .id(Self.lookupID)
            if lookup.phase != .idle, lookup.proposals.isEmpty { LookupStatus(phase: lookup.phase) }
            ForEach(Array(lookup.proposals.enumerated()), id: \.offset) { (index: Int, candidate: StoredCandidate) in
                ProposalRow(candidate: candidate, durationMs: row.fileMs, isDisabled: busy) {
                    draft.take(candidate)
                    taken = candidate
                    lookup.clear()
                    withAnimation { proxy.scrollTo(Self.titleID, anchor: .top) }
                }
                .accessibilityIdentifier("track.edit.proposal.\(index)")
            }
        } footer: {
            if taken != nil && lookup.phase == .idle {
                Text("Dati della proposta inseriti. Controllali e tocca Salva.")
                    .secondaryText()
            } else {
                Text("Cerca titolo e artista scritti qui sopra. Nulla cambia finché non tocchi Salva.")
                    .secondaryText()
            }
        }
        .listRowBackground(theme.surface)
    }

    private static let titleID: String = "track.edit.title.row"

    private var artistSection: some View {
        Section {
            ForEach(draft.artists) { (artist: TrackDraft.Artist) in
                let isFirst: Bool = artist.id == draft.artists.first?.id
                HStack(spacing: 8) {
                    if isFirst {
                        field("Artista", text: name(ofArtist: artist.id), identifier: "track.edit.artist.\(artist.id)")
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            roleMenu(artist)
                            nameField("Altro artista", text: name(ofArtist: artist.id),
                                      identifier: "track.edit.artist.\(artist.id)")
                        }
                        .padding(.bottom, 2)
                    }
                    if draft.artists.count > 1 {
                        Button {
                            draft.removeArtist(id: artist.id)
                        } label: {
                            TextGlyph(.remove)
                                .foregroundStyle(theme.textSecondary)
                                // The glyph on the trailing margin, its target reaching inwards.
                                .frame(width: 44, height: 44, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Togli artista \(artist.name)"))
                    }
                }
            }
            if draft.artists.count < TrackDraft.maxArtists {
                Button("Aggiungi artista", glyph: .add) { draft.addArtist() }
                    .frame(minHeight: 44)
                    .foregroundStyle(theme.accent)
                    .accessibilityIdentifier("track.edit.addArtist")
            }
        }
        .listRowBackground(theme.surface)
    }

    private var albumSection: some View {
        Section {
            field("Titolo dell'album", prompt: "Senza album", text: $draft.album, identifier: "track.edit.album")
        } footer: {
            Text("Le modifiche valgono per questo brano. Maiuscole e accenti di artisti e album cambiano in tutta la libreria.")
                .secondaryText()
        }
        .listRowBackground(theme.surface)
    }

    /// What an artist after the first does on the track. In the place of the label of the field.
    private func roleMenu(_ artist: TrackDraft.Artist) -> some View {
        Menu {
            Picker("Ruolo", selection: role(ofArtist: artist.id)) {
                Text("Artista").tag(ArtistRole.primary)
                Text(verbatim: "feat.").tag(ArtistRole.featured)
                Text(verbatim: "prod.").tag(ArtistRole.producer)
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: Self.name(of: artist.role))
                    .font(.footnote.weight(.semibold))
                TextGlyph(.chevronDown, size: 12, relativeTo: .footnote)
            }
            .foregroundStyle(theme.accent)
            .frame(minWidth: 72, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Ruolo"))
        .accessibilityValue(Text(verbatim: Self.name(of: artist.role)))
        .accessibilityIdentifier("track.edit.role.\(artist.id)")
    }

    private static func name(of role: ArtistRole) -> String {
        switch role {
        case .primary: return String(localized: "Artista")
        case .featured: return "feat."
        case .producer: return "prod."
        }
    }

    private func role(ofArtist id: Int) -> Binding<ArtistRole> {
        return Binding(
            get: { draft.artists.first { (artist: TrackDraft.Artist) -> Bool in artist.id == id }?.role ?? .primary },
            set: { (role: ArtistRole) in
                guard let index: Int = draft.artists.firstIndex(where: { (artist: TrackDraft.Artist) -> Bool in
                    artist.id == id
                }) else { return }
                draft.artists[index].role = role
            })
    }

    /// By id, not by place: a field that is going away may still write once.
    private func name(ofArtist id: Int) -> Binding<String> {
        return Binding(
            get: { draft.artists.first { (artist: TrackDraft.Artist) -> Bool in artist.id == id }?.name ?? "" },
            set: { (name: String) in
                guard let index: Int = draft.artists.firstIndex(where: { (artist: TrackDraft.Artist) -> Bool in
                    artist.id == id
                }) else { return }
                draft.artists[index].name = name
            })
    }

    /// The label stays above the text: a filled field would not say what it is.
    private func field(
        _ label: LocalizedStringKey, prompt: LocalizedStringKey? = nil, text: Binding<String>, identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
                .accessibilityHidden(true)
            nameField(label, prompt: prompt, text: text, identifier: identifier)
        }
        .padding(.vertical, 2)
    }

    private func nameField(
        _ label: LocalizedStringKey, prompt: LocalizedStringKey? = nil, text: Binding<String>, identifier: String
    ) -> some View {
        TextField(
            label, text: text,
            prompt: prompt.map { (key: LocalizedStringKey) -> Text in Text(key).foregroundStyle(theme.textSecondary) })
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .foregroundStyle(theme.textPrimary)
            .frame(minHeight: 32)
            .accessibilityIdentifier(identifier)
    }

    private func save() {
        guard canSave, let correction: TrackCorrection = draft.correction, let original else { return }
        busy = true
        Task {
            let done: Bool = await LibraryData.correct(
                trackID: row.id, correction, opened: original.values, catalog: taken)
            busy = false
            if done { dismiss() } else { failed = true }
        }
    }
}

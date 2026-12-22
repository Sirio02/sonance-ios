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
    }

    static let maxArtists: Int = 12

    var title: String
    var version: String
    var artists: [Artist]
    var album: String

    init(title: String, version: String? = nil, artists: [String], album: String? = nil) {
        self.title = title
        self.version = version ?? ""
        self.artists = (artists.isEmpty ? [""] : artists).enumerated().map {
            (item: (offset: Int, element: String)) -> Artist in Artist(id: item.offset, name: item.element)
        }
        self.album = album ?? ""
    }

    init(_ record: TrackRecord) {
        self.init(
            title: record.title, version: record.version,
            artists: record.artists.map { (artist: TrackArtist) -> String in artist.name }, album: record.albumTitle)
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
        let names: [String] = artists.map { (artist: Artist) -> String in TrackDraft.trimmed(artist.name) }
            .filter { (name: String) -> Bool in !name.isEmpty }
        let title: String = TrackDraft.trimmed(self.title)
        let version: String = TrackDraft.trimmed(self.version)
        let album: String = TrackDraft.trimmed(self.album)
        return TrackCorrection(
            title: title, version: version.isEmpty ? nil : version, artists: names, album: album.isEmpty ? nil : album)
    }

    private static func trimmed(_ text: String) -> String {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// "Modifica dati": title, artists, version and album of any track (slice 6.6, ADR 0047).
struct TrackEditSheet: View {
    let row: TrackRow
    @State private var original: TrackDraft?
    @State private var draft: TrackDraft = TrackDraft(title: "", artists: [])
    @State private var unavailable: Bool = false
    @State private var busy: Bool = false
    @State private var failed: Bool = false
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var isChanged: Bool {
        guard let original else { return false }
        return draft.values != original.values
    }

    private var canSave: Bool { return !busy && isChanged && draft.correction != nil }

    var body: some View {
        NavigationStack {
            List {
                if original != nil {
                    trackSection
                    artistSection
                    albumSection
                } else if unavailable {
                    Text("Il brano o il suo file non è disponibile adesso. Riprova.")
                        .foregroundStyle(theme.textPrimary)
                        .listRowBackground(theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("Modifica dati")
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
            field("Versione", prompt: "Per esempio Live o Remix", text: $draft.version, identifier: "track.edit.version")
        }
        .listRowBackground(theme.surface)
    }

    private var artistSection: some View {
        Section {
            ForEach(draft.artists) { (artist: TrackDraft.Artist) in
                let isFirst: Bool = artist.id == draft.artists.first?.id
                HStack(spacing: 8) {
                    field(isFirst ? "Artista" : "Altro artista", text: name(ofArtist: artist.id),
                          identifier: "track.edit.artist.\(artist.id)")
                    if draft.artists.count > 1 {
                        Button {
                            draft.removeArtist(id: artist.id)
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Togli artista \(artist.name)"))
                    }
                }
            }
            if draft.artists.count < TrackDraft.maxArtists {
                Button("Aggiungi artista", systemImage: "plus") { draft.addArtist() }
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
            TextField(
                label, text: text,
                prompt: prompt.map { (key: LocalizedStringKey) -> Text in Text(key).foregroundStyle(theme.textSecondary) })
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .foregroundStyle(theme.textPrimary)
                .frame(minHeight: 32)
                .accessibilityIdentifier(identifier)
        }
        .padding(.vertical, 2)
    }

    private func save() {
        guard canSave, let correction: TrackCorrection = draft.correction, let original else { return }
        busy = true
        Task {
            let done: Bool = await LibraryData.correct(trackID: row.id, correction, opened: original.values)
            busy = false
            if done { dismiss() } else { failed = true }
        }
    }
}

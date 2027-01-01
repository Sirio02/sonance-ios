import SonanceCore
import SonanceData
import SwiftUI

/// One track of "Da rivedere": pick a proposal, type the metadata by hand, or apply the artist to its folder.
/// Every successful action pops back to the list.
struct ReviewDetailView: View {
    let model: ReviewModel
    let item: ReviewItem
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var candidates: [StoredCandidate] = []
    @State private var remember: Bool = true
    @State private var artist: String = ""
    @State private var title: String = ""
    @State private var album: String = ""
    @State private var siblingCount: Int = 0
    @State private var busy: Bool = false
    @State private var failed: Bool = false
    @State private var confirmFolder: Bool = false
    @State private var prefilled: Bool = false
    @State private var lookup: TrackLookupModel = TrackLookupModel()

    private var canSave: Bool {
        return !busy && !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollViewReader { (proxy: ScrollViewProxy) in
            List {
                headerSection
                    .id(Self.topID)
                if !candidates.isEmpty {
                    proposalsSection
                }
                manualSection
            }
            .listStyle(.insetGrouped)
            .reportsScrollToShell()
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .onChange(of: lookup.phase) { (_: TrackLookupModel.Phase, new: TrackLookupModel.Phase) in
                guard case .found(let found) = new else { return }
                candidates = found
                withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .navigationTitle("Da rivedere")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("review.detail")
        .alert("Salvataggio non riuscito. Riprova.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
        .task {
            candidates = await model.candidates(trackID: item.id)
            siblingCount = await model.folderSiblingCount(trackID: item.id)
            if !prefilled {
                prefilled = true
                title = item.title
                album = item.album ?? ""
                artist = item.artist ?? candidates.first?.artist ?? ""
            }
        }
        .confirmationDialog(
            "Applicare l'artista agli altri brani della cartella?", isPresented: $confirmFolder,
            titleVisibility: .visible
        ) {
            Button("Applica") { applyFolder() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Cambia artista e album di \(siblingCount) brani ancora da rivedere. Lo potrai correggere brano per brano.")
        }
    }

    private static let topID: String = "review.top"

    // MARK: - Sections

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let fileName: String = item.fileName {
                    Text(fileName)
                        .font(.headline)
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Text(ReviewText.status(item.recognition))
                    if let ms: Int = item.durationMs {
                        Text("·").accessibilityHidden(true)
                        Text(LibraryText.duration(ms: ms))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
            .listRowBackground(theme.surface)
        }
    }

    private var proposalsSection: some View {
        Section {
            ForEach(Array(candidates.enumerated()), id: \.offset) { (index: Int, candidate: StoredCandidate) in
                ProposalRow(candidate: candidate, durationMs: item.durationMs, isDisabled: busy) { use(candidate) }
                    .listRowBackground(theme.surface)
                    .accessibilityIdentifier("review.candidate.\(index)")
            }
            Toggle("Ricorda questa scelta", isOn: $remember)
                .tint(theme.accent)
                .frame(minHeight: 44)
                .foregroundStyle(theme.textPrimary)
                .listRowBackground(theme.surface)
                .accessibilityHint(Text("Usa la stessa scelta per i file con lo stesso nome"))
                .accessibilityIdentifier("review.remember")
        } header: {
            sectionHeader("Proposte")
        }
    }

    /// Section titles in the theme's secondary text colour (the system header grey is not checked for contrast).
    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(theme.textSecondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    /// Artist and title corrected, the catalogues are asked again: the answer takes the place of the proposals.
    @ViewBuilder private var lookupRows: some View {
        let words: TrackLookup.Words = TrackLookup.Words(
            title: title, artist: artist, version: item.version, durationMs: item.durationMs)
        Button("Cerca di nuovo", glyph: .search) {
            UIApplication.shared.closeKeyboard()
            lookup.search(words)
        }
        .frame(minHeight: 44)
        .foregroundStyle(theme.accent)
        .disabled(busy || lookup.phase == .searching || !words.isEnough)
        .listRowBackground(theme.surface)
        .accessibilityIdentifier("review.lookup")
        if lookup.phase != .idle, lookup.proposals.isEmpty {
            LookupStatus(phase: lookup.phase)
                .listRowBackground(theme.surface)
        }
    }

    private var manualSection: some View {
        Section {
            TextField("Artista", text: $artist)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
                .listRowBackground(theme.surface)
                .accessibilityLabel(Text("Artista"))
                .accessibilityIdentifier("review.artist")
            TextField("Titolo", text: $title)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
                .listRowBackground(theme.surface)
                .accessibilityLabel(Text("Titolo"))
                .accessibilityIdentifier("review.title")
            lookupRows
            TextField("Album (facoltativo)", text: $album)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
                .listRowBackground(theme.surface)
                .accessibilityLabel(Text("Album (facoltativo)"))
                .accessibilityIdentifier("review.album")
            if candidates.isEmpty {
                Toggle("Ricorda questa scelta", isOn: $remember)
                    .tint(theme.accent)
                    .frame(minHeight: 44)
                    .foregroundStyle(theme.textPrimary)
                    .listRowBackground(theme.surface)
                    .accessibilityHint(Text("Usa la stessa scelta per i file con lo stesso nome"))
                    .accessibilityIdentifier("review.remember")
            }
            Button {
                save()
            } label: {
                Text("Salva")
            }
            .buttonStyle(LibraryButtonStyle(prominent: true))
            .disabled(!canSave)
            .listRowBackground(theme.surface)
            .accessibilityIdentifier("review.save")
            if siblingCount > 0 {
                Button {
                    confirmFolder = true
                } label: {
                    Text("Applica l'artista ad altri \(siblingCount) brani della cartella")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(!canSave)
                .listRowBackground(theme.surface)
                .accessibilityIdentifier("review.folder")
            }
        } header: {
            sectionHeader("Correggi a mano")
        }
    }

    // MARK: - Actions

    private func use(_ candidate: StoredCandidate) {
        busy = true
        failed = false
        let keep: Bool = remember
        Task {
            let ok: Bool = await model.confirm(trackID: item.id, candidate: candidate, remember: keep)
            finish(ok)
        }
    }

    private func save() {
        busy = true
        failed = false
        let keep: Bool = remember
        let artistText: String = artist
        let titleText: String = title
        let albumText: String? = album
        Task {
            let ok: Bool = await model.edit(
                trackID: item.id, artist: artistText, title: titleText, album: albumText, remember: keep)
            finish(ok)
        }
    }

    private func applyFolder() {
        busy = true
        failed = false
        let artistText: String = artist
        let titleText: String = title
        let albumText: String? = album
        Task {
            let changed: Int = await model.applyToFolder(
                trackID: item.id, artist: artistText, title: titleText, album: albumText)
            finish(changed > 0)
        }
    }

    private func finish(_ ok: Bool) {
        busy = false
        if ok {
            dismiss()
        } else {
            failed = true
        }
    }
}

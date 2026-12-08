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

    private var canSave: Bool {
        return !busy && !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        List {
            headerSection
            if !candidates.isEmpty {
                proposalsSection
            }
            manualSection
            if failed {
                Section {
                    Text("Salvataggio non riuscito. Riprova.")
                        .font(.subheadline)
                        .foregroundStyle(theme.textPrimary)
                        .accessibilityIdentifier("review.error")
                        .listRowBackground(theme.surface)
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("Da rivedere")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("review.detail")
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
                        Text(ReviewText.duration(ms: ms))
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
            ForEach(candidates.indices, id: \.self) { (index: Int) in
                candidateRow(candidates[index])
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

    /// Section titles in the theme's secondary text colour (the system header grey is below 4.5:1 on Crema).
    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(theme.textSecondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private func durationText(_ delta: Int) -> String {
        if delta <= 1 { return String(localized: "stessa durata") }
        return String(localized: "durata diversa di \(delta) s")
    }

    private var manualSection: some View {
        Section {
            TextField("Artista", text: $artist)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
                .listRowBackground(theme.surface)
                .accessibilityIdentifier("review.artist")
            TextField("Titolo", text: $title)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
                .listRowBackground(theme.surface)
                .accessibilityIdentifier("review.title")
            TextField("Album (facoltativo)", text: $album)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
                .listRowBackground(theme.surface)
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
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.accent)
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

    private func candidateRow(_ candidate: StoredCandidate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .font(.headline)
                    .foregroundStyle(theme.textPrimary)
                Text(candidate.artist)
                    .font(.subheadline)
                    .foregroundStyle(theme.textPrimary)
                if let line: String = albumLine(candidate) {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(theme.textSecondary)
                }
                HStack(spacing: 8) {
                    Text(ReviewText.percentText(candidate.score))
                    if let delta: Int = durationDelta(candidate) {
                        Text("·").accessibilityHidden(true)
                        Text(durationText(delta))
                    }
                }
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spoken(candidate)))

            Button {
                use(candidate)
            } label: {
                Text("Usa questa")
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.bordered)
            .tint(theme.accent)
            .disabled(busy)
            .accessibilityLabel(Text("Usa questa: \(candidate.title), \(candidate.artist)"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    // MARK: - Text

    private func albumLine(_ candidate: StoredCandidate) -> String? {
        var parts: [String] = []
        if let album: String = candidate.album, !album.isEmpty { parts.append(album) }
        if let year: Int = candidate.year { parts.append(String(year)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whole seconds between the candidate length and the track duration, when both are known.
    private func durationDelta(_ candidate: StoredCandidate) -> Int? {
        guard let own: Int = item.durationMs, let other: Int = candidate.lengthMs else { return nil }
        return Int((Double(abs(own - other)) / 1000).rounded())
    }

    private func spoken(_ candidate: StoredCandidate) -> String {
        var parts: [String] = [candidate.title, candidate.artist]
        if let line: String = albumLine(candidate) { parts.append(line) }
        parts.append(String(localized: "corrispondenza") + " " + ReviewText.percentText(candidate.score))
        if let delta: Int = durationDelta(candidate) {
            parts.append(durationText(delta))
        }
        return parts.joined(separator: ", ")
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

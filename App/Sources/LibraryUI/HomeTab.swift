import SwiftUI

/// Home (SPEC 6, ADR 0032): import and "Da rivedere" at the top, "Riproduci in shuffle", "Appena aggiunti", then the
/// track list with the A-Z index. Search field in the navigation bar.
struct HomeTab: View {
    @Environment(\.theme) private var theme
    @State private var importModel: ImportSectionModel = ImportSectionModel()
    @State private var recent: [TrackRow] = []

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        NavigationStack {
            SearchScope {
                TrackListScaffold(
                    model: TrackListModel.shared,
                    emptyDescription: "Usa Importa qui sopra per aggiungere i tuoi brani."
                ) {
                    ImportSectionView(model: importModel)
                    HomeHeader(model: TrackListModel.shared, recent: recent)
                }
            }
            .navigationTitle("Home")
        }
        .task(id: revision) {
            if let rows: [TrackRow] = try? await LibraryData.recent(limit: 20) {
                recent = rows
            }
        }
    }
}

/// Shuffle button, "Appena aggiunti" strip and the "Brani" title, as list sections.
private struct HomeHeader: View {
    let model: TrackListModel
    let recent: [TrackRow]
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    /// The A-Z strip is on screen (same rule as `TrackListScaffold`): the cards stop short of it.
    private var stripShown: Bool {
        return model.sort.hasIndex && model.state == .loaded && !voiceOver && model.stripTargets.count > 1
    }

    var body: some View {
        Section {
            Button {
                Task { await PlayerModel.shared.shuffleLibrary() }
            } label: {
                Label("Riproduci in shuffle", systemImage: "shuffle")
            }
            .buttonStyle(LibraryButtonStyle(prominent: true))
            .disabled(model.state == .empty)
            .accessibilityIdentifier("home.shuffle")
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
        }
        if !recent.isEmpty && model.state != .empty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(recent) { (row: TrackRow) in
                            PlayableTrackButton(
                                row: row, identifier: "home.recent.\(row.id)", inList: false, rows: { recent }
                            ) {
                                StripCard(
                                    file: row.coverFile, palette: nil, title: row.title, subtitle: row.artist, size: 120)
                            }
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, stripShown ? 22 + 8 : 16)
                }
                // The list's mini-vinyl margins must not reach this nested scroll view.
                .contentMargins(.vertical, 0, for: .scrollContent)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
                .accessibilityIdentifier("home.recent")
            } header: {
                Text("Appena aggiunti")
                    .brandFont(.sectionHeader)
                    .foregroundStyle(theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.background)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        if model.state == .loaded {
            Text("Brani")
                .brandFont(.sectionHeader)
                .foregroundStyle(theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
        }
    }
}

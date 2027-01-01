import SonanceCore
import SwiftUI

/// Home (SPEC 6, ADR 0032): the signing warning when due, what an import has to say and "Da rivedere" at the top,
/// "Riproduci in shuffle", "Appena aggiunti", then the track list with the A-Z index. The mark and the name stand at the top
/// left, on the row of the three buttons ("Importa" is the last one), with the search field under them.
struct HomeTab: View {
    @State private var importModel: ImportSectionModel = ImportSectionModel()
    @State private var recent: [TrackRow] = []
    @State private var addsFromLink: Bool = false
    @State private var picker: ImportPickerRequest = ImportPickerRequest()

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        NavigationStack {
            SearchScope {
                TrackListScaffold(
                    model: TrackListModel.shared,
                    emptyDescription: "Tocca il pulsante in alto a destra per importare i tuoi brani.",
                    importMenu: ImportMenu(
                        onPick: { (kind: ImportPickerKind) in picker.ask(kind) },
                        onAddFromLink: { addsFromLink = true })
                ) {
                    SigningNoticeSection()
                    ImportSectionView(model: importModel)
                    HomeHeader(model: TrackListModel.shared, recent: recent)
                }
            }
            .endsAboveTabBar()
            // The bar shows the mark and the name (`TrackListScaffold`), not the title: it keeps it for the back buttons of
            // pushed pages and puts nothing in its place (an empty principal item).
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true)
                }
            }
        }
        .sheet(isPresented: $addsFromLink) { MailboxSheet() }
        .importPicker($picker, model: importModel)
        .modifier(SigningNoticeClock())
        .task(id: revision) {
            if let rows: [TrackRow] = try? await LibraryData.recent(limit: 20) {
                recent = rows
            }
        }
    }
}

/// The mark and the name of the app, in Home's navigation bar. It stops growing at XXXL.
struct HomeWordmark: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: CGFloat(Spacing.s)) {
            BrandMarkView(size: 32)
            Text(verbatim: "Sonance")
                .brandFont(.wordmark)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
        }
        .fixedSize()
        // The bar keeps its items 6 points inside the page margin: the mark stands on the edge of the field and the rows.
        .offset(x: -6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Shuffle button, "Appena aggiunti" strip and the "Brani" title, as list sections.
private struct HomeHeader: View {
    let model: TrackListModel
    let recent: [TrackRow]
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            Button {
                Task { await PlayerModel.shared.shuffleLibrary() }
            } label: {
                Label("Riproduci in shuffle", glyph: .shuffle, isFirm: true)
            }
            .buttonStyle(LibraryButtonStyle(prominent: true))
            .disabled(model.state == .empty || model.state == .error)
            .accessibilityIdentifier("home.shuffle")
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
        }
        if !recent.isEmpty && model.state != .empty {
            // An ordinary row: a list pins the headers of its sections, and nothing on this page stays behind.
            Section {
                SectionHeader("Appena aggiunti")
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(recent) { (row: TrackRow) in
                            PlayableTrackButton(
                                row: row, identifier: "home.recent.\(row.id)", inList: false, rows: { recent }
                            ) {
                                StripCard(
                                    file: row.coverFile, palette: nil, title: row.fullTitle, subtitle: row.artist, size: 120)
                            }
                        }
                    }
                    .padding(.horizontal, CGFloat(PageMetrics.margin))
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
                .accessibilityIdentifier("home.recent")
            }
        }
        if model.state == .loaded {
            SectionHeader("Brani")
                // The first letter stands close under it.
                .listRowInsets(.bottom, 0)
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
        }
    }
}

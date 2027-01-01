import SonanceCore
import SwiftUI
import UIKit

/// A page the stack of "Scopri" pushes.
enum DiscoverDestination: Hashable {
    case shelf(DiscoverGenre)
    case record(DiscoverSummary)

    func hash(into hasher: inout Hasher) {
        switch self {
        case .shelf(let genre):
            hasher.combine(0)
            hasher.combine(genre)
        case .record(let summary):
            hasher.combine(1)
            hasher.combine(summary.id)
        }
    }
}

/// The "Scopri" tab (slice 8.1, ADR 0051): draw a record, the shelves by genre, the search. Opening it asks nothing.
struct DiscoverTab: View {
    @State private var draw: DiscoverDrawModel = DiscoverDrawModel(environment: DiscoverEnvironment.app)
    @State private var search: DiscoverSearchModel = DiscoverSearchModel(environment: DiscoverEnvironment.app)
    /// Every push of this stack is a `DiscoverDestination`, so the player's title can replace it.
    @State private var path: [DiscoverDestination] = []
    private let router: DiscoverRouter = DiscoverRouter.shared
    @Environment(\.theme) private var theme
    private var access: DiscoverState = DiscoverState()

    var body: some View {
        NavigationStack(path: $path) {
            content
                .background(theme.background)
                .endsAboveTabBar()
                .navigationTitle("Scopri")
                .navigationDestination(for: DiscoverDestination.self) { (destination: DiscoverDestination) in
                    switch destination {
                    case .shelf(let genre): DiscoverShelfView(genre: genre).id(genre)
                    case .record(let summary): DiscoverRecordView(summary: summary).id(summary.id)
                    }
                }
        }
        .onChange(of: router.requestedRecord) { (_: DiscoverSummary?, requested: DiscoverSummary?) in
            guard let requested: DiscoverSummary = requested else { return }
            router.requestedRecord = nil
            guard path.last != .record(requested) else { return }
            // The player still covers the tab: no push to see.
            var transaction: Transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { path = [.record(requested)] }
        }
        .onChange(of: router.draws) { (_: Int, _: Int) in
            search.text = ""
            path = []
            draw.draw()
        }
    }

    private var content: some View {
        let isOffline: Bool = access.availability == .offline
        return ZStack {
            // The page stays underneath the results, so its scroll position survives.
            page(isOffline: isOffline)
                .opacity(search.isShowing ? 0 : 1)
                .allowsHitTesting(!search.isShowing)
                .accessibilityHidden(search.isShowing)
            if search.isShowing {
                DiscoverResultsView(model: search, isOffline: isOffline)
            }
        }
        // Under the title, as in the library (`SearchScope`): a bottom field would lie under the tab bar.
        .searchable(
            text: Binding<String>(get: { search.text }, set: { (value: String) in search.text = value }),
            placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Artista, titolo o genere"))
        .onSubmit(of: .search) { search.submit() }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private func page(isOffline: Bool) -> some View {
        if isOffline && draw.shown == nil {
            DiscoverFullNotice(glyph: .offline) {
                DiscoverNotice(text: DiscoverText.problem(.offline), identifier: "discover.offline")
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DiscoverDrawCard(model: draw, isOffline: isOffline)
                    SectionHeader("Scaffali")
                    DiscoverGenreGrid()
                }
                .padding(CGFloat(PageMetrics.margin))
            }
            .reportsScrollToShell()
        }
    }
}

/// A sentence, with a button when there is something to do.
struct DiscoverNotice: View {
    let text: LocalizedStringKey
    let identifier: String
    var button: LocalizedStringKey? = nil
    var buttonIdentifier: String = "discover.retry"
    var action: @MainActor () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier(identifier)
            if let button: LocalizedStringKey = button {
                CardButton(title: button, action: action)
                    .accessibilityIdentifier(buttonIdentifier)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A notice in the middle of a page, scrollable when the largest text sizes make it taller than the screen.
struct DiscoverFullNotice<Content: View>: View {
    let glyph: Glyph
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .vertical) {
            notice
                .frame(maxHeight: .infinity)
            ScrollView { notice }
                .reportsScrollToShell()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background)
    }

    private var notice: some View {
        VStack(spacing: 16) {
            TextGlyph(glyph, size: 48, relativeTo: .largeTitle)
                .foregroundStyle(theme.textSecondary)
            content
        }
        .padding(24)
    }
}

/// "Pesca un disco": the record drawn, the button and the genre.
private struct DiscoverDrawCard: View {
    let model: DiscoverDrawModel
    let isOffline: Bool

    @State private var isSlow: Bool = false
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            record
            notices
            controls
        }
        .cardContainer()
        .animation(reduceMotion ? nil : .easeOut(duration: MotionToken.quick), value: model.draws)
        .task(id: model.isDrawing) {
            isSlow = false
            guard model.isDrawing else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { isSlow = true }
        }
        .onChange(of: model.draws) { (_: Int, _: Int) in
            guard let drawn: DiscoverSummary = model.shown else { return }
            UIAccessibility.post(
                notification: .announcement,
                argument: String(localized: "Hai pescato \(drawn.title) di \(drawn.artist)"))
        }
        .onChange(of: model.problem) { (_: DiscoverProblem?, problem: DiscoverProblem?) in
            if let problem: DiscoverProblem = problem {
                UIAccessibility.post(notification: .announcement, argument: DiscoverText.spoken(problem))
            }
        }
    }

    @ViewBuilder private var record: some View {
        if let drawn: DiscoverSummary = model.shown {
            NavigationLink(value: DiscoverDestination.record(drawn)) {
                DiscoverDrawnRecord(record: drawn)
            }
            .buttonStyle(.plain)
            .opacity(model.isDrawing ? 0.45 : 1)
            .accessibilityIdentifier("discover.drawn")
            .id(drawn.id)
            .transition(.opacity)
        } else {
            BlankVinyl(palette: nil)
                .frame(width: 160, height: 160)
                .opacity(model.isDrawing ? 0.45 : 1)
            Text("Un disco a caso tra quelli liberi di Internet Archive.")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var notices: some View {
        if isOffline {
            DiscoverNotice(text: DiscoverText.problem(.offline), identifier: "discover.offline")
        } else if model.problem == .busy {
            // The button below tries again.
            DiscoverNotice(text: DiscoverText.problem(.busy), identifier: "discover.busy")
        } else if model.problem == .nothing {
            DiscoverNotice(text: "Nessun disco trovato. Riprova o cambia genere.", identifier: "discover.empty")
        }
        if model.isDrawing && isSlow {
            DiscoverNotice(text: "L'archivio a volte è lento: ci vuole un momento.", identifier: "discover.slow")
        }
    }

    private var controls: some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            drawButton
            genreMenu
        }
    }

    @ViewBuilder private var drawButton: some View {
        if model.isDrawing {
            ProgressView()
                .tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityLabel(Text("Sto pescando un disco"))
        } else {
            let title: LocalizedStringKey = model.shown == nil ? "Pesca un disco" : "Pescane un altro"
            Button {
                model.draw()
            } label: {
                Text(title)
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(LibraryButtonStyle(prominent: true))
            .disabled(isOffline)
            .accessibilityIdentifier("discover.draw")
        }
    }

    private var genreMenu: some View {
        let name: String = model.genre.map { (genre: DiscoverGenre) -> String in
            DiscoverText.genre(genre)
        } ?? String(localized: "Tutti i generi")
        // Drawn as the quiet `LibraryButtonStyle`, which a menu's label cannot take.
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: CGFloat(Radius.control), style: .continuous)
        return Menu {
            Picker("Genere", selection: Binding<DiscoverGenre?>(
                get: { model.genre }, set: { (value: DiscoverGenre?) in model.choose(value) })) {
                Text("Tutti i generi").tag(DiscoverGenre?.none)
                ForEach(DiscoverGenre.allCases, id: \.self) { (genre: DiscoverGenre) in
                    Text(DiscoverText.genre(genre)).tag(DiscoverGenre?.some(genre))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(name)
                TextGlyph(.upDown, size: 18)
            }
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, CGFloat(Spacing.s))
            .frame(minHeight: 48)
            .background(theme.surface, in: shape)
            .overlay {
                shape.strokeBorder(theme.accent.opacity(0.6), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Genere"))
        .accessibilityValue(Text(name))
        .accessibilityIdentifier("discover.genreMenu")
    }
}

/// The cover with its vinyl half out behind it, in the colour of the cover.
private struct DiscoverDrawnRecord: View {
    let record: DiscoverSummary
    private let side: CGFloat = 160

    @State private var thumbnail: UIImage? = nil
    @State private var palette: PressingPalette? = nil
    @Environment(\.theme) private var theme

    init(record: DiscoverSummary) {
        self.record = record
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .leading) {
                BlankVinyl(palette: palette)
                    .frame(width: side, height: side)
                    .offset(x: side / 2)
                DiscoverPicture(id: record.id, points: side) { (image: UIImage) in thumbnail = image }
            }
            .frame(width: side * 1.5, height: side, alignment: .leading)
            Text(verbatim: record.title)
                .brandFont(.sectionHeader)
                .foregroundStyle(theme.textPrimary)
            Text(verbatim: record.artist)
                .font(.headline)
                .foregroundStyle(theme.textSecondary)
            if let year: Int = record.year {
                Text(verbatim: String(year))
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .task(id: thumbnail) {
            guard let image: UIImage = thumbnail else { return }
            let found: PressingPalette? = await Task.detached(priority: .utility) { () -> PressingPalette? in
                return DiscoverPictures.palette(of: image)
            }.value
            if !Task.isCancelled { palette = found }
        }
    }
}

/// The sixteen genres. Tiles only: nothing is asked until one is opened.
private struct DiscoverGenreGrid: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns: [GridItem] = Array(
            repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(DiscoverGenre.allCases, id: \.self) { (genre: DiscoverGenre) in
                NavigationLink(value: DiscoverDestination.shelf(genre)) {
                    Text(DiscoverText.genre(genre))
                        .font(.headline)
                        .foregroundStyle(theme.textPrimary)
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discover.shelf.\(genre.rawValue)")
            }
        }
    }
}

/// The results over the page. The next page is asked when the last row appears.
private struct DiscoverResultsView: View {
    let model: DiscoverSearchModel
    let isOffline: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        List {
            ForEach(model.records) { (record: DiscoverSummary) in
                NavigationLink(value: DiscoverDestination.record(record)) {
                    DisclosureRow { DiscoverRow(record: record) }
                }
                .houseDisclosure()
                .listRowBackground(theme.background)
                .listRowSeparatorTint(theme.separator)
                // Nothing stands above the first row: no line either.
                .listRowSeparator(record.id == model.records.first?.id ? .hidden : .automatic, edges: .top)
                .accessibilityIdentifier("discover.record.\(record.id)")
                .onAppear {
                    if record.id == model.records.last?.id { model.loadMore() }
                }
            }
            footer
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
        }
        .libraryList(identifier: "discover.results")
        .onAppear { model.comeBack() }
        .onDisappear { model.leave() }
        // The network came back under a search that was waiting for it.
        .onChange(of: isOffline) { (_: Bool, offline: Bool) in
            if !offline && model.problem == .offline { model.resume() }
        }
    }

    @ViewBuilder private var footer: some View {
        if model.isLoading {
            ProgressView()
                .tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel(Text("Cerco nell'archivio"))
        } else if isOffline && (model.records.isEmpty || model.nextPage != nil) {
            DiscoverNotice(text: DiscoverText.problem(.offline), identifier: "discover.offline")
        } else if let problem: DiscoverProblem = model.problem {
            DiscoverNotice(
                text: DiscoverText.problem(problem), identifier: "discover.busy", button: "Riprova",
                action: { model.resume() })
        } else if model.isPaused {
            Button("Continua a cercare") { model.resume() }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityIdentifier("discover.more")
        } else if model.records.isEmpty && model.nextPage == nil {
            DiscoverNotice(text: DiscoverText.problem(.nothing), identifier: "discover.empty")
        }
    }
}

/// A result: picture, title, artist and year; one above the other at the accessibility sizes.
private struct DiscoverRow: View {
    let record: DiscoverSummary
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            DiscoverPicture(id: record.id, points: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.title)
                    .foregroundStyle(theme.textPrimary)
                Text(verbatim: record.year.map { (year: Int) -> String in "\(record.artist) · \(year)" } ?? record.artist)
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

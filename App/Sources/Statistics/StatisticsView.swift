import SonanceCore
import SwiftUI

/// Ascolti → Mostra tutto (ADR 0049): what was heard in a period, as numbers, a chart and three rankings. Computed from the
/// listening events at every read; the tab that owns the model reads again after a listen, while somebody can see it.
struct StatisticsView: View {
    private enum Ranking: Hashable {
        case tracks
        case artists
        case albums
    }

    /// Rows of a ranking before "Mostra tutto".
    private static let shortLength: Int = 5

    @Environment(\.theme) private var theme
    let model: StatisticsModel
    @State private var expanded: Set<Ranking> = []

    init(model: StatisticsModel) {
        self.model = model
    }

    /// "1 h 12 min"; nothing heard is "0 min", less than a minute is "1 min".
    static func time(ms: Int64) -> String {
        return ms <= 0 ? UnitText.glued("0 min") : LibraryText.total(ms: Int(clamping: ms))
    }

    var body: some View {
        let margin: CGFloat = CGFloat(PageMetrics.margin)
        ScrollView {
            VStack(alignment: .leading, spacing: CGFloat(Spacing.m)) {
                PeriodChips(
                    selection: model.period, identifier: "statistics.period", margin: margin,
                    choose: { (period: ListeningPeriod) in model.period = period })
                VStack(alignment: .leading, spacing: CGFloat(Spacing.m)) {
                    if model.failed {
                        LibraryErrorView(retry: { model.reload() })
                            .cardContainer()
                    } else if let page: StatisticsPage = model.page {
                        content(page)
                    } else {
                        ProgressView()
                            .tint(theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(.horizontal, margin)
            }
            .padding(.vertical, CGFloat(Spacing.s))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .reportsScrollToShell()
        .background(theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statistics.page")
        .navigationTitle("Statistiche")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func content(_ page: StatisticsPage) -> some View {
        if page.isEmpty {
            emptyNotice(page)
        } else {
            VStack(alignment: .leading, spacing: CGFloat(Spacing.l)) {
                StatisticsTotals(page: page)
                if page.heardMs > 0 {
                    ListeningChart(bars: page.bars, unit: page.unit)
                        // Another period is another chart: no bar of the old one moves into it.
                        .id(page.period)
                }
            }
            .cardContainer()
            trackRanking(page.tracks)
            artistRanking(page.artists)
            albumRanking(page.albums)
        }
        if let firstPlay: Int64 = page.firstPlay {
            Text(verbatim: StatisticsText.since(firstPlay))
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, CGFloat(Spacing.s))
                .accessibilityIdentifier("statistics.since")
        }
    }

    // MARK: - Empty

    private func emptyNotice(_ page: StatisticsPage) -> some View {
        VStack(spacing: 8) {
            GlyphView(.listens, size: 36)
                .foregroundStyle(theme.textSecondary)
            Group {
                if page.firstPlay == nil {
                    Text("Ancora nessun ascolto")
                } else {
                    Text("Nessun ascolto in questo periodo")
                }
            }
            .font(.headline)
            .foregroundStyle(theme.textPrimary)
            Group {
                if page.firstPlay == nil {
                    Text("Ascolta un brano per almeno 30 secondi: comparirà qui.")
                } else {
                    Text("Scegli un periodo più lungo.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("statistics.empty")
    }

    // MARK: - Rankings

    private func shown<Item>(_ items: [Item], _ ranking: Ranking) -> [Item] {
        return expanded.contains(ranking) ? items : Array(items.prefix(StatisticsView.shortLength))
    }

    @ViewBuilder private func trackRanking(_ tracks: [StatisticsPage.Track]) -> some View {
        if !tracks.isEmpty {
            let visible: [StatisticsPage.Track] = shown(tracks, .tracks)
            let rows: [TrackRow] = visible.map { (track: StatisticsPage.Track) -> TrackRow in track.row }
            RankingCard(title: "Brani più ascoltati") {
                ForEach(Array(visible.enumerated()), id: \.element.id) { (place: Int, track: StatisticsPage.Track) in
                    PlayableTrackButton(
                        row: track.row, identifier: "statistics.track.\(track.id)", inList: false,
                        detail: RankText.spoken(listens: track.listens, heardMs: track.heardMs), rows: { rows }
                    ) {
                        RankRow(
                            place: place + 1, subtitle: LibraryText.subtitle(track.row),
                            listens: track.listens, heardMs: track.heardMs
                        ) {
                            CoverThumbnail(file: track.row.coverFile, palette: track.row.palette, points: 44)
                                .overlay { PlayingCoverOverlay(trackID: track.id, file: track.row.coverFile, points: 44) }
                        } title: {
                            PlayingTitle(trackID: track.id, title: track.row.title, version: track.row.version, color: theme.textPrimary)
                        }
                    }
                }
                expandButton(.tracks, count: tracks.count, identifier: "statistics.tracks.all")
            }
        }
    }

    @ViewBuilder private func artistRanking(_ artists: [StatisticsPage.Artist]) -> some View {
        if !artists.isEmpty {
            let visible: [StatisticsPage.Artist] = shown(artists, .artists)
            RankingCard(title: "Artisti più ascoltati") {
                ForEach(Array(visible.enumerated()), id: \.element.id) { (place: Int, artist: StatisticsPage.Artist) in
                    NavigationLink(value: LibraryDestination.artist(artist.row)) {
                        RankRow(
                            place: place + 1, subtitle: nil,
                            listens: artist.listens, heardMs: artist.heardMs, opensPage: true
                        ) {
                            ArtistAvatar(name: artist.row.name, file: artist.row.imageFile, size: 44)
                        } title: {
                            rankTitle(artist.row.name)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: RankText.spoken(
                            [artist.row.name], listens: artist.listens, heardMs: artist.heardMs)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("statistics.artist.\(artist.id)")
                }
                expandButton(.artists, count: artists.count, identifier: "statistics.artists.all")
            }
        }
    }

    @ViewBuilder private func albumRanking(_ albums: [StatisticsPage.Album]) -> some View {
        if !albums.isEmpty {
            let visible: [StatisticsPage.Album] = shown(albums, .albums)
            RankingCard(title: "Album più ascoltati") {
                ForEach(Array(visible.enumerated()), id: \.element.id) { (place: Int, album: StatisticsPage.Album) in
                    NavigationLink(value: LibraryDestination.album(album.tile)) {
                        RankRow(
                            place: place + 1, subtitle: album.tile.artist,
                            listens: album.listens, heardMs: album.heardMs, opensPage: true
                        ) {
                            CoverThumbnail(file: album.tile.coverFile, palette: album.tile.palette, points: 44)
                        } title: {
                            rankTitle(album.tile.title)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: RankText.spoken(
                            [album.tile.title, album.tile.artist ?? ""], listens: album.listens,
                            heardMs: album.heardMs)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("statistics.album.\(album.id)")
                }
                expandButton(.albums, count: albums.count, identifier: "statistics.albums.all")
            }
        }
    }

    private func rankTitle(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.body)
            .foregroundStyle(theme.textPrimary)
            .lineLimit(2)
    }

    @ViewBuilder private func expandButton(_ ranking: Ranking, count: Int, identifier: String) -> some View {
        if count > StatisticsView.shortLength {
            let isExpanded: Bool = expanded.contains(ranking)
            Button {
                expanded = isExpanded ? expanded.subtracting([ranking]) : expanded.union([ranking])
            } label: {
                Text(isExpanded ? "Mostra meno" : "Mostra tutto")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .endsCard()
            .accessibilityIdentifier(identifier)
        }
    }
}

// MARK: - Parts

/// One ranking: its title and its rows on a card.
private struct RankingCard<Rows: View>: View {
    let title: LocalizedStringKey
    let rows: Rows

    init(title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(Spacing.s)) {
            SectionHeader(title)
            rows
        }
        .cardContainer()
    }
}

/// Time heard, listens and different tracks: side by side when they fit, one under the other at the large text sizes.
private struct StatisticsTotals: View {
    let page: StatisticsPage
    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) { numbers }
            VStack(alignment: .leading, spacing: 12) { numbers }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statistics.totals")
    }

    @ViewBuilder private var numbers: some View {
        number(
            StatisticsView.time(ms: page.heardMs), spoken: StatisticsText.spokenTime(ms: page.heardMs),
            label: "Tempo di ascolto")
        number(page.listens.formatted(), spoken: page.listens.formatted(), label: "Ascolti")
        number(page.distinctTracks.formatted(), spoken: page.distinctTracks.formatted(), label: "Brani diversi")
    }

    private func number(_ value: String, spoken: String, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .brandFont(.rankNumeral)
                .foregroundStyle(theme.textPrimary)
                .rollsNumber(value)
            Text(label)
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: spoken))
    }
}

/// A row of a ranking: place, picture, title, who it is by, how much it was heard.
private struct RankRow<Picture: View, Title: View>: View {
    let place: Int
    let subtitle: String?
    let listens: Int
    let heardMs: Int64
    let opensPage: Bool
    let picture: Picture
    let title: Title
    @Environment(\.theme) private var theme

    init(
        place: Int, subtitle: String?, listens: Int, heardMs: Int64, opensPage: Bool = false,
        @ViewBuilder picture: () -> Picture, @ViewBuilder title: () -> Title
    ) {
        self.place = place
        self.subtitle = subtitle
        self.listens = listens
        self.heardMs = heardMs
        self.opensPage = opensPage
        self.picture = picture()
        self.title = title()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: String(place))
                .brandFont(.rankNumeral)
                .foregroundStyle(theme.accent)
                .fixedSize()
                .frame(minWidth: 22)
            picture
            VStack(alignment: .leading, spacing: 2) {
                title
                if let subtitle: String = subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
                DotPair(first: StatisticsText.listens(listens), second: StatisticsView.time(ms: heardMs))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
                    .rollsNumber(RankText.shown(listens: listens, heardMs: heardMs))
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if opensPage {
                GlyphView(.chevronForward, size: 16)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

@MainActor
enum RankText {
    /// "12 ascolti · 40 min".
    static func shown(listens: Int, heardMs: Int64) -> String {
        return StatisticsText.listens(listens) + " · " + StatisticsView.time(ms: heardMs)
    }

    /// The names that are there, then the listens and the time in words.
    static func spoken(_ names: [String] = [], listens: Int, heardMs: Int64) -> String {
        var parts: [String] = names.filter { (name: String) -> Bool in !name.isEmpty }
        parts.append(StatisticsText.listens(listens))
        parts.append(StatisticsText.spokenTime(ms: heardMs))
        return parts.joined(separator: ", ")
    }
}

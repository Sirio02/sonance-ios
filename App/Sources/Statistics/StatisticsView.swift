import SonanceCore
import SwiftUI
import UIKit

/// Impostazioni → Statistiche (ADR 0049): what was heard in a period, as numbers, a chart and three rankings. Computed
/// from the listening events at every read; it reads again by itself after a listen, while somebody can see it.
struct StatisticsView: View {
    private enum Ranking: Hashable {
        case tracks
        case artists
        case albums
    }

    /// Rows of a ranking before "Mostra tutti".
    private static let shortLength: Int = 5

    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    @State private var model: StatisticsModel = StatisticsModel()
    @State private var expanded: Set<Ranking> = []

    init() {}

    /// "1 h 12 min"; nothing heard is "0 min", less than a minute is "1 min".
    static func time(ms: Int64) -> String {
        return ms <= 0 ? "0 min" : LibraryText.total(ms: Int(clamping: ms))
    }

    var body: some View {
        let revisions: String = "\(LibraryHost.shared.revision).\(PlaylistLibrary.shared.revision)"
        let key: String = "\(model.period.rawValue).\(revisions).\(model.attempt)"
        List {
            periodPicker
            if model.failed {
                LibraryErrorView(retry: { model.reload() })
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            } else if let page: StatisticsPage = model.page {
                content(page)
            } else {
                ProgressView()
                    .tint(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
        }
        .libraryList(identifier: "statistics.page")
        .navigationTitle("Statistiche")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(key).\(isTabVisible)") {
            if isTabVisible { await model.load(key: key) }
        }
        // Midnight, another time zone, a clock set by hand: the periods move. UIKit posts it on the main thread.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) {
            (_: Notification) in
            model.reload()
        }
    }

    private var periodPicker: some View {
        Picker("Periodo", selection: $model.period) {
            Text("7 giorni").tag(ListeningPeriod.week)
            Text("Mese").tag(ListeningPeriod.month)
            Text("Anno").tag(ListeningPeriod.year)
            Text("Sempre").tag(ListeningPeriod.always)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
        .accessibilityIdentifier("statistics.period")
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
    }

    @ViewBuilder private func content(_ page: StatisticsPage) -> some View {
        if page.isEmpty {
            emptyNotice(page)
        } else {
            StatisticsTotals(page: page)
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
            if page.heardMs > 0 {
                ListeningChart(bars: page.bars, unit: page.unit)
                    // Another period is another chart: no bar of the old one moves into it.
                    .id(page.period)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
            yearRecord(page)
            trackRanking(page.tracks)
            artistRanking(page.artists)
            albumRanking(page.albums)
        }
        if let firstPlay: Int64 = page.firstPlay {
            Text(verbatim: StatisticsText.since(firstPlay))
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
                .accessibilityIdentifier("statistics.since")
        }
    }

    // MARK: - Record of the year (ADR 0049 #4)

    /// Only with "Anno", from 10 listens.
    @ViewBuilder private func yearRecord(_ page: StatisticsPage) -> some View {
        if page.period == .year && page.listens >= 10 {
            YearRecordView(record: YearRecord(page, year: Calendar.current.component(.year, from: Date.now)))
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
        }
    }

    // MARK: - Empty

    private func emptyNotice(_ page: StatisticsPage) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar")
                .font(.largeTitle)
                .foregroundStyle(theme.textSecondary)
                .accessibilityHidden(true)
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
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
    }

    // MARK: - Rankings

    private func shown<Item>(_ items: [Item], _ ranking: Ranking) -> [Item] {
        return expanded.contains(ranking) ? items : Array(items.prefix(StatisticsView.shortLength))
    }

    @ViewBuilder private func trackRanking(_ tracks: [StatisticsPage.Track]) -> some View {
        if !tracks.isEmpty {
            let visible: [StatisticsPage.Track] = shown(tracks, .tracks)
            let rows: [TrackRow] = visible.map { (track: StatisticsPage.Track) -> TrackRow in track.row }
            Section {
                ForEach(Array(visible.enumerated()), id: \.element.id) { (place: Int, track: StatisticsPage.Track) in
                    PlayableTrackButton(
                        row: track.row, identifier: "statistics.track.\(track.id)",
                        detail: RankText.spoken(listens: track.listens, heardMs: track.heardMs), rows: { rows }
                    ) {
                        RankRow(
                            place: place + 1, subtitle: LibraryText.subtitle(track.row),
                            plays: RankText.shown(listens: track.listens, heardMs: track.heardMs)
                        ) {
                            CoverThumbnail(file: track.row.coverFile, palette: track.row.palette, points: 44)
                                .overlay { PlayingCoverOverlay(trackID: track.id) }
                        } title: {
                            PlayingTitle(trackID: track.id, title: track.row.title, color: theme.textPrimary)
                        }
                    }
                }
                expandButton(.tracks, count: tracks.count, identifier: "statistics.tracks.all")
            } header: {
                SectionTitle(text: "Brani più ascoltati")
            }
        }
    }

    @ViewBuilder private func artistRanking(_ artists: [StatisticsPage.Artist]) -> some View {
        if !artists.isEmpty {
            let visible: [StatisticsPage.Artist] = shown(artists, .artists)
            Section {
                ForEach(Array(visible.enumerated()), id: \.element.id) { (place: Int, artist: StatisticsPage.Artist) in
                    NavigationLink(value: LibraryDestination.artist(artist.row)) {
                        RankRow(
                            place: place + 1, subtitle: nil,
                            plays: RankText.shown(listens: artist.listens, heardMs: artist.heardMs)
                        ) {
                            ArtistAvatar(name: artist.row.name, file: artist.row.imageFile, size: 44)
                        } title: {
                            rankTitle(artist.row.name)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: RankText.spoken(
                            [artist.row.name], listens: artist.listens, heardMs: artist.heardMs)))
                    }
                    .listRowBackground(theme.background)
                    .listRowSeparatorTint(theme.separator)
                    .accessibilityIdentifier("statistics.artist.\(artist.id)")
                }
                expandButton(.artists, count: artists.count, identifier: "statistics.artists.all")
            } header: {
                SectionTitle(text: "Artisti più ascoltati")
            }
        }
    }

    @ViewBuilder private func albumRanking(_ albums: [StatisticsPage.Album]) -> some View {
        if !albums.isEmpty {
            let visible: [StatisticsPage.Album] = shown(albums, .albums)
            Section {
                ForEach(Array(visible.enumerated()), id: \.element.id) { (place: Int, album: StatisticsPage.Album) in
                    NavigationLink(value: LibraryDestination.album(album.tile)) {
                        RankRow(
                            place: place + 1, subtitle: album.tile.artist,
                            plays: RankText.shown(listens: album.listens, heardMs: album.heardMs)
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
                    .listRowBackground(theme.background)
                    .listRowSeparatorTint(theme.separator)
                    .accessibilityIdentifier("statistics.album.\(album.id)")
                }
                expandButton(.albums, count: albums.count, identifier: "statistics.albums.all")
            } header: {
                SectionTitle(text: "Album più ascoltati")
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
                Text(isExpanded ? "Mostra meno" : "Mostra tutti")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
            .accessibilityIdentifier(identifier)
        }
    }
}

// MARK: - Parts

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
        .padding(.vertical, 4)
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
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(theme.textPrimary)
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
    let plays: String
    let picture: Picture
    let title: Title
    @Environment(\.theme) private var theme

    init(
        place: Int, subtitle: String?, plays: String, @ViewBuilder picture: () -> Picture,
        @ViewBuilder title: () -> Title
    ) {
        self.place = place
        self.subtitle = subtitle
        self.plays = plays
        self.picture = picture()
        self.title = title()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: String(place))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(theme.textSecondary)
                .fixedSize()
                .frame(minWidth: 22, alignment: .trailing)
            picture
            VStack(alignment: .leading, spacing: 2) {
                title
                if let subtitle: String = subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
                Text(verbatim: plays)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

@MainActor
private enum RankText {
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

import SonanceCore
import SwiftUI

/// "Hai ascoltato": the time heard as the big number of the page, the listens, and the chart. Without a single play it says
/// how it fills up, beside a record at rest; an empty chart is never drawn. `page` is nil until the first read.
struct HeardCard: View {
    let page: StatisticsPage?
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let chartHeight: CGFloat = 132
    private static let recordSide: CGFloat = 84

    /// Nothing was ever heard, in any period.
    private var isFirstTime: Bool {
        guard let page: StatisticsPage = page else { return false }
        return page.isEmpty && page.firstPlay == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(Spacing.l)) {
            HStack(alignment: .center, spacing: CGFloat(Spacing.l)) {
                summary
                if isFirstTime && !typeSize.isAccessibilitySize {
                    BlankVinyl(palette: nil)
                        .frame(width: HeardCard.recordSide, height: HeardCard.recordSide)
                }
            }
            if let page: StatisticsPage = page, page.heardMs > 0 {
                ListeningChart(bars: page.bars, unit: page.unit, height: HeardCard.chartHeight)
                    // Another period is another chart: no bar of the old one moves into it.
                    .id(page.period)
            }
        }
        .cardContainer()
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: CGFloat(Spacing.xs)) {
            Text("Hai ascoltato")
                .font(.caption2.weight(.bold))
                .tracking(1.2)
                .textCase(.uppercase)
                .foregroundStyle(theme.textSecondary)
            number
            detailLine
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .rollsNumber(detail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Hai ascoltato"))
        .accessibilityValue(Text(verbatim: spoken))
        .accessibilityAddTraits(.isHeader)
        .accessibilityHidden(page == nil)
        .accessibilityIdentifier("listens.heard")
    }

    /// Its place is kept before the first read, so nothing moves when it comes. The digits roll to another period.
    private var number: some View {
        let time: String = StatisticsView.time(ms: page?.heardMs ?? 0)
        return Text(verbatim: time)
            .tracking(-1)
            .brandFont(.bigNumber)
            .foregroundStyle(theme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .rollsNumber(time)
            .opacity(page == nil ? 0 : 1)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// `detail` on the page: its two counts break into two lines without the "·".
    @ViewBuilder private var detailLine: some View {
        if let page: StatisticsPage = page, !page.isEmpty, !isFirstTime {
            DotPair(
                first: StatisticsText.listens(page.listens), second: StatisticsText.distinctTracks(page.distinctTracks))
        } else {
            Text(verbatim: detail)
        }
    }

    private var detail: String {
        guard let page: StatisticsPage = page else { return " " }
        if isFirstTime { return String(localized: "Metti un disco: qui comparirà quello che ascolti.") }
        if page.isEmpty { return String(localized: "Nessun ascolto in questo periodo") }
        return StatisticsText.listens(page.listens) + " · " + StatisticsText.distinctTracks(page.distinctTracks)
    }

    private var spoken: String {
        return StatisticsText.spokenTime(ms: page?.heardMs ?? 0) + ". " + detail
    }
}

/// The three tracks heard most in the period, and the way to the whole statistics. A tap plays the ranking from there.
struct TopTracksCard: View {
    let tracks: [StatisticsPage.Track]
    @Environment(\.theme) private var theme

    private static let length: Int = 3

    var body: some View {
        let shown: [StatisticsPage.Track] = Array(tracks.prefix(TopTracksCard.length))
        let rows: [TrackRow] = tracks.map { (track: StatisticsPage.Track) -> TrackRow in track.row }
        VStack(alignment: .leading, spacing: CGFloat(Spacing.xs)) {
            SectionHeader("I più ascoltati")
            ForEach(Array(shown.enumerated()), id: \.element.id) { (place: Int, track: StatisticsPage.Track) in
                PlayableTrackButton(
                    row: track.row, identifier: "listens.track.\(track.id)", inList: false,
                    detail: RankText.spoken(listens: track.listens, heardMs: track.heardMs), rows: { rows }
                ) {
                    TopTrackRow(place: place + 1, track: track)
                }
            }
            NavigationLink(value: ListensPage.statistics) {
                HStack(spacing: CGFloat(Spacing.s)) {
                    Text("Mostra tutto")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    GlyphView(.chevronForward, size: 16)
                }
                .foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .endsCard()
            .accessibilityIdentifier("listens.statistics")
        }
        .cardContainer()
    }
}

/// Rank, cover, title and artist, plays at the right; the plays go under the artist at the accessibility sizes.
private struct TopTrackRow: View {
    let place: Int
    let track: StatisticsPage.Track
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge: Bool = typeSize.isAccessibilitySize
        HStack(spacing: CGFloat(Spacing.m)) {
            Text(verbatim: String(place))
                .brandFont(.rankNumeral)
                .foregroundStyle(theme.accent)
                .fixedSize()
                .frame(minWidth: 22)
            CoverThumbnail(file: track.row.coverFile, palette: track.row.palette, points: 40)
                .overlay { PlayingCoverOverlay(trackID: track.id, file: track.row.coverFile, points: 40) }
            VStack(alignment: .leading, spacing: 2) {
                PlayingTitle(trackID: track.id, title: track.row.title, version: track.row.version, color: theme.textPrimary)
                Text(verbatim: LibraryText.artist(track.row))
                    .font(.footnote)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                if isLarge { plays }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isLarge { plays.fixedSize() }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    private var plays: some View {
        Text(verbatim: StatisticsText.listens(track.listens))
            .font(.footnote.monospacedDigit())
            .foregroundStyle(theme.textSecondary)
            .rollsNumber(StatisticsText.listens(track.listens))
    }
}

/// The door to the record of the year: the disc itself, small. Only when the year has one (`YearRecord.minimumListens`).
struct YearRecordCard: View {
    let record: YearRecord
    @Environment(\.theme) private var theme
    @State private var picture: StillImage? = nil

    private static let side: CGFloat = 64
    /// 3 pixels per point.
    private static let pixels: Int = 192

    var body: some View {
        NavigationLink(value: ListensPage.yearRecord) {
            HStack(spacing: CGFloat(Spacing.l)) {
                disc
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: YearRecordText.title(record))
                        .brandFont(.sectionHeader)
                        .foregroundStyle(theme.textPrimary)
                    DotPair(first: YearRecordText.listens(record), second: YearRecordText.time(record))
                        .font(.subheadline)
                        .foregroundStyle(theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                GlyphView(.chevronForward, size: 16)
                    .foregroundStyle(theme.accent)
            }
            .cardContainer()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("listens.year")
        .task(id: record) {
            let drawn: StillImage? = await StillDisc.yearPicture(record, pixels: YearRecordCard.pixels)
            if !Task.isCancelled { picture = drawn }
        }
    }

    private var disc: some View {
        ZStack {
            Circle().fill(theme.background).padding(1)
            if let picture: StillImage = picture {
                Image(decorative: picture.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: YearRecordCard.side, height: YearRecordCard.side)
        .accessibilityHidden(true)
    }
}

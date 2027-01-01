import Foundation
import Observation
import SonanceCore
import SonanceData

/// One bar of the chart: the time heard in a day, a month or a year.
struct StatisticsBar: Identifiable, Sendable, Equatable {
    /// Its place in the chart, as the category of the axis.
    let id: String
    /// "mercoledì 23 dicembre", "dicembre 2026", "2026".
    let name: String
    /// The text under the bar; nil where it would not fit.
    let axis: String?
    let heardMs: Int64
    /// Its time has not come yet: an empty place in the chart, not something to read out.
    let isFuture: Bool
}

/// What the statistics page shows for a period (ADR 0049).
struct StatisticsPage: Sendable, Equatable {
    struct Track: Identifiable, Sendable, Equatable {
        let row: TrackRow
        let listens: Int
        let heardMs: Int64
        var id: Int64 { return row.id }
    }

    struct Artist: Identifiable, Sendable, Equatable {
        let row: ArtistRow
        let listens: Int
        let heardMs: Int64
        var id: Int64 { return row.id }
    }

    struct Album: Identifiable, Sendable, Equatable {
        let tile: AlbumTile
        let listens: Int
        let heardMs: Int64
        var id: Int64 { return tile.id }
    }

    let period: ListeningPeriod
    /// How long a bar is.
    let unit: ListeningRange.Unit
    let bars: [StatisticsBar]
    let listens: Int
    let heardMs: Int64
    let distinctTracks: Int
    /// The rankings, most listened first, at most `StatisticsData.rankingLength`.
    let tracks: [Track]
    let artists: [Artist]
    let albums: [Album]
    /// The oldest event, whatever the period; nil when nothing was ever heard.
    let firstPlay: Int64?

    var isEmpty: Bool { return listens == 0 && heardMs == 0 }
}

extension YearRecord {
    /// The page of a year as its record: the most listened albums give the colours.
    init(_ page: StatisticsPage, year: Int) {
        self.init(
            year: year,
            slices: page.albums.prefix(YearRecordLayout.maximumSlices).map { (album: StatisticsPage.Album) -> Slice in
                Slice(palette: album.tile.palette, weight: Double(album.listens), title: album.tile.title)
            },
            listens: page.listens, hours: Double(page.heardMs) / 3_600_000, topTrack: page.tracks.first?.row.title,
            topArtist: page.artists.first?.row.name)
    }

    /// A year with fewer listens has no record yet (ADR 0049 #4).
    static let minimumListens: Int = 10
}

/// The state of Ascolti and of its statistics page: the period chosen and what was last read. The last page stays on screen
/// while the next one is read.
@MainActor
@Observable
final class StatisticsModel {
    var period: ListeningPeriod = .week
    private(set) var page: StatisticsPage? = nil
    private(set) var failed: Bool = false
    /// Bumped by "Riprova" and by a new day: part of the load task's id.
    private(set) var attempt: Int = 0
    /// The current year, whatever the period: its record has a card of its own.
    private var yearPage: StatisticsPage? = nil
    @ObservationIgnored private var loadedKey: String? = nil
    @ObservationIgnored private var loadedYearKey: String? = nil

    /// The record of the current year; nil while there are too few listens.
    var yearRecord: YearRecord? {
        guard let page: StatisticsPage = yearPage, page.listens >= YearRecord.minimumListens else { return nil }
        return YearRecord(page, year: Calendar.current.component(.year, from: Date.now))
    }

    func reload() { attempt &+= 1 }

    /// `revision`: of what the numbers are made of; nothing is read again for the same one.
    func load(revision: String) async {
        let wanted: ListeningPeriod = period
        let readings: String = "\(revision).\(attempt)"
        guard await loadPage(wanted, key: "\(wanted.rawValue).\(readings)") else { return }
        await loadYear(key: readings)
    }

    /// False when the page on screen is not the one wanted.
    private func loadPage(_ wanted: ListeningPeriod, key: String) async -> Bool {
        guard loadedKey != key else {
            failed = false  // back to the period on screen, after another one that could not be read
            return true
        }
        // Recognition changes the library about once a second: a burst of changes is one read.
        if page?.period == wanted {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return false }
        }
        do {
            let read: StatisticsPage = try await StatisticsData.page(wanted)
            if Task.isCancelled { return false }
            if page != read { page = read }
            failed = false
            loadedKey = key
            return true
        } catch LibraryDataError.notReady {
            failed = false  // the database is opening again after a failure
            return false
        } catch {
            // The numbers of this period stay when only their refresh failed.
            if !Task.isCancelled { failed = page?.period != wanted }
            return false
        }
    }

    /// The year after the page, never instead of it: what the user asked for comes first.
    private func loadYear(key: String) async {
        guard loadedYearKey != key else { return }
        var read: StatisticsPage? = page?.period == ListeningPeriod.year ? page : nil
        if read == nil { read = try? await StatisticsData.page(.year) }
        guard let year: StatisticsPage = read, !Task.isCancelled else { return }
        if yearPage != year { yearPage = year }
        loadedYearKey = key
    }
}

/// Reads a page: the store, or the invented history of the demo library.
@MainActor
enum StatisticsData {
    static let rankingLength: Int = 20

    /// The record of the year and the player must show one colour for an album: a tile whose palette is missing or was
    /// pressed by the rules of an earlier build (`PressingPalette.isOutdated`) is read from its cover now, off the main
    /// actor, and stored, as the player does at the first play. Once per album, twenty albums at most.
    private static func pressed(_ tile: AlbumTile, store: LibraryStore) async -> AlbumTile {
        guard PressingPalette.needsComputing(tile.palette), let file: String = tile.coverFile else { return tile }
        let computed: PressingPalette? = await Task.detached(priority: .utility) { () -> PressingPalette? in
            CoverImage.palette(file: file)
        }.value
        guard let palette: PressingPalette = computed else { return tile }
        do {
            try await store.setPalette(albumID: tile.id, palette)
        } catch {
            DiagLog.log("statistics: album palette not stored (\((error as NSError).code))")
        }
        return AlbumTile(
            id: tile.id, title: tile.title, artist: tile.artist, year: tile.year, trackCount: tile.trackCount,
            coverFile: file, palette: palette)
    }

    static func page(_ period: ListeningPeriod) async throws -> StatisticsPage {
        let now: Int64 = LibraryClock.nowMilliseconds()
        let calendar: Calendar = Calendar.current
        if LibraryDemo.mode != nil { return StatisticsDemo.page(period, now: now, calendar: calendar) }
        guard let store: LibraryStore = LibraryHost.shared.store else { throw LibraryDataError.noStore }
        let firstPlay: Int64? = try await store.firstPlayAt()
        let range: ListeningRange = ListeningPeriodRules.range(
            period, now: now, firstPlay: firstPlay, calendar: calendar)
        let stats: ListeningStats = try await store.listeningStats(
            from: range.from, to: range.to, buckets: range.buckets, limit: rankingLength)
        // The rows open their pages: these need the whole tile (track count, photo). One read by ID each, 40 at most.
        var artists: [StatisticsPage.Artist] = []
        for plays: ArtistPlays in stats.artists {
            guard let record: ArtistRecord = try await store.artist(id: plays.artistID) else { continue }
            artists.append(
                StatisticsPage.Artist(row: ArtistRow(record), listens: plays.listens, heardMs: plays.heardMs))
        }
        var albums: [StatisticsPage.Album] = []
        for plays: AlbumPlays in stats.albums {
            guard let record: AlbumRecord = try await store.album(id: plays.albumID) else { continue }
            let tile: AlbumTile = await pressed(AlbumTile(record), store: store)
            albums.append(StatisticsPage.Album(tile: tile, listens: plays.listens, heardMs: plays.heardMs))
        }
        let tracks: [StatisticsPage.Track] = stats.tracks.map { (plays: TrackPlays) -> StatisticsPage.Track in
            StatisticsPage.Track(row: TrackRow(plays.track), listens: plays.listens, heardMs: plays.heardMs)
        }
        return StatisticsPage(
            period: period, unit: range.unit,
            bars: StatisticsText.bars(range, period: period, series: stats.series, now: now, calendar: calendar),
            listens: stats.listens, heardMs: stats.heardMs, distinctTracks: stats.distinctTracks, tracks: tracks,
            artists: artists, albums: albums, firstPlay: firstPlay)
    }
}

/// An invented listening history for UI tests and screenshots (`-library.demo 1`), ending today; none for `empty`.
@MainActor
enum StatisticsDemo {
    /// Minutes heard per day, repeated.
    private static let minutes: [Int64] = [42, 0, 75, 18, 96, 31, 64, 12, 53]
    private static let trackIDs: [Int64] = [
        3, 14, 41, 27, 6, 33, 52, 19, 1, 60, 8, 22, 45, 11, 58, 36, 2, 29, 17, 50,
    ]
    private static let artistIDs: [Int64] = [2, 1, 5, 3, 4]
    private static let albumIDs: [Int64] = [1, 2, 5, 3, 6, 4]

    static func page(_ period: ListeningPeriod, now: Int64, calendar: Calendar) -> StatisticsPage {
        let isFull: Bool = LibraryDemo.mode == .full
        let firstPlay: Int64? = isFull ? now - 400 * 86_400_000 : nil
        let range: ListeningRange = ListeningPeriodRules.range(
            period, now: now, firstPlay: firstPlay, calendar: calendar)
        let days: Int64 = range.unit == .day ? 1 : (range.unit == .month ? 22 : 260)
        let series: [Int64] = range.buckets.enumerated().map { (index: Int, start: Int64) -> Int64 in
            if !isFull || start > now { return 0 }
            return minutes[index % minutes.count] * 60_000 * days
        }
        let heardMs: Int64 = series.reduce(0, +)
        let listens: Int = Int(heardMs / 210_000)

        /// Fewer and fewer listens down a ranking whose first has `top`.
        func listensAt(_ place: Int, top: Int) -> Int { return max(top * 6 / (6 + place), 1) }
        func heardAt(_ place: Int, top: Int) -> Int64 { return Int64(listensAt(place, top: top)) * 205_000 }

        let trackRows: [TrackRow] = isFull ? LibraryDemo.rows(ids: trackIDs) : []
        let artistRows: [ArtistRow] = artistIDs.compactMap { (id: Int64) -> ArtistRow? in
            LibraryDemo.artistRows().first { (row: ArtistRow) -> Bool in row.id == id }
        }
        let albumTiles: [AlbumTile] = albumIDs.compactMap { (id: Int64) -> AlbumTile? in
            LibraryDemo.albumTiles().first { (tile: AlbumTile) -> Bool in tile.id == id }
        }
        let topTrack: Int = listens / 12
        let topOther: Int = listens / 4
        return StatisticsPage(
            period: period, unit: range.unit,
            bars: StatisticsText.bars(range, period: period, series: series, now: now, calendar: calendar),
            listens: listens, heardMs: heardMs, distinctTracks: isFull ? 34 : 0,
            tracks: trackRows.enumerated().map { (place: Int, row: TrackRow) -> StatisticsPage.Track in
                StatisticsPage.Track(
                    row: row, listens: listensAt(place, top: topTrack), heardMs: heardAt(place, top: topTrack))
            },
            artists: artistRows.enumerated().map { (place: Int, row: ArtistRow) -> StatisticsPage.Artist in
                StatisticsPage.Artist(
                    row: row, listens: listensAt(place, top: topOther), heardMs: heardAt(place, top: topOther))
            },
            albums: albumTiles.enumerated().map { (place: Int, tile: AlbumTile) -> StatisticsPage.Album in
                StatisticsPage.Album(
                    tile: tile, listens: listensAt(place, top: topOther), heardMs: heardAt(place, top: topOther))
            },
            firstPlay: firstPlay)
    }
}

/// The words of the statistics page.
enum StatisticsText {
    static func listens(_ count: Int) -> String {
        return UnitText.glued(String(localized: "\(count) ascolti"))
    }

    static func distinctTracks(_ count: Int) -> String {
        return UnitText.glued(String(localized: "\(count) brani diversi"))
    }

    /// Hours and minutes in words, for VoiceOver: the same whole minutes as the text on screen (`StatisticsView.time`).
    static func spokenTime(ms: Int64) -> String {
        let minutes: Int64 = ms <= 0 ? 0 : max(ms / 60_000, 1)
        let format: Duration.UnitsFormatStyle = Duration.UnitsFormatStyle(
            allowedUnits: [.hours, .minutes], width: .wide)
        return Duration.seconds(minutes * 60).formatted(format)
    }

    /// The day the counting started: nothing before it is known.
    static func since(_ firstPlay: Int64) -> String {
        let day: String = date(firstPlay).formatted(date: .long, time: .omitted)
        return String(localized: "Inizio del conteggio degli ascolti: \(day).")
    }

    /// The bars with their names, and the texts under those that have room for one.
    static func bars(
        _ range: ListeningRange, period: ListeningPeriod, series: [Int64], now: Int64, calendar: Calendar
    ) -> [StatisticsBar] {
        let count: Int = range.buckets.count
        return range.buckets.enumerated().map { (index: Int, start: Int64) -> StatisticsBar in
            StatisticsBar(
                id: String(index), name: name(start, unit: range.unit),
                axis: axis(start, at: index, of: count, unit: range.unit, period: period, calendar: calendar),
                heardMs: index < series.count ? max(series[index], 0) : 0, isFuture: start > now)
        }
    }

    private static func name(_ start: Int64, unit: ListeningRange.Unit) -> String {
        let day: Date = date(start)
        switch unit {
        case .day: return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .month: return day.formatted(.dateTime.month(.wide).year())
        case .year: return day.formatted(.dateTime.year())
        }
    }

    private static func axis(
        _ start: Int64, at index: Int, of count: Int, unit: ListeningRange.Unit, period: ListeningPeriod,
        calendar: Calendar
    ) -> String? {
        let day: Date = date(start)
        switch unit {
        case .day:
            if period == .week { return day.formatted(.dateTime.weekday(.abbreviated)) }
            let number: Int = calendar.component(.day, from: day)
            return number % 7 == 1 ? String(number) : nil  // 1, 8, 15, 22, 29
        case .month:
            if period == .year { return day.formatted(.dateTime.month(.narrow)) }
            if index % step(count, labels: 4) != 0 { return nil }
            return day.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
        case .year:
            return index % step(count, labels: 5) == 0 ? day.formatted(.dateTime.year()) : nil
        }
    }

    /// One text every so many bars: at most `labels` of them.
    private static func step(_ count: Int, labels: Int) -> Int {
        return max((count + labels - 1) / labels, 1)
    }

    private static func date(_ milliseconds: Int64) -> Date {
        return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }
}

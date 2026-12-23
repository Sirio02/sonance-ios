import SonanceCore
import XCTest

/// The rules of the automatic playlists (ADR 0048 #5).
final class AutoPlaylistTests: XCTestCase {
    private let day: Int64 = 86_400_000
    private let now: Int64 = 1_800_000_000_000
    private let yearStart: Int64 = 1_790_000_000_000

    private func fact(
        _ id: Int64, artist: Int64? = nil, added: Int64 = 0, rating: Int = 0, ratedAt: Int64? = nil
    ) -> TrackFacts {
        return TrackFacts(trackID: id, artistID: artist, addedAt: added, rating: rating, ratedAt: ratedAt)
    }

    private func listen(_ id: Int64, _ time: Int64) -> PlayEvent {
        return PlayEvent(trackID: id, startedAt: time, isListen: true)
    }

    private func skip(_ id: Int64, _ time: Int64) -> PlayEvent {
        return PlayEvent(trackID: id, startedAt: time, isListen: false)
    }

    private func list(_ playlist: AutoPlaylist, _ tracks: [TrackFacts], _ events: [PlayEvent] = []) -> [Int64] {
        return AutoPlaylistRules.trackIDs(playlist, tracks: tracks, events: events, now: now, yearStart: yearStart)
    }

    // MARK: - All the lists

    func testTheCasesKeepTheirOrder() {
        let expected: [AutoPlaylist] = [
            .recentlyPlayed, .mostPlayed, .favorites, .thisYear, .favoriteArtists, .recentlyAdded, .neverPlayed,
        ]
        XCTAssertEqual(AutoPlaylist.allCases, expected)
    }

    func testAnEmptyLibraryGivesEmptyLists() {
        for playlist: AutoPlaylist in AutoPlaylist.allCases {
            XCTAssertEqual(list(playlist, [], [listen(1, now)]), [], playlist.rawValue)
        }
    }

    func testEventsOfUnknownTracksAreIgnored() {
        let events: [PlayEvent] = [listen(99, now), skip(98, now)]
        let tracks: [TrackFacts] = [fact(1, artist: 1)]
        for playlist: AutoPlaylist in AutoPlaylist.allCases {
            let expected: [Int64] = playlist == .recentlyAdded || playlist == .neverPlayed ? [1] : []
            XCTAssertEqual(list(playlist, tracks, events), expected, playlist.rawValue)
        }
    }

    func testATrackListedTwiceAppearsOnce() {
        XCTAssertEqual(list(.recentlyAdded, [fact(1), fact(1), fact(2)]), [2, 1])
    }

    func testExtremeTimesDoNotTrap() {
        let tracks: [TrackFacts] = [fact(1, artist: 1, added: Int64.max), fact(2, artist: 2, added: Int64.min)]
        let events: [PlayEvent] = [listen(1, Int64.min), listen(2, Int64.max)]
        for playlist: AutoPlaylist in AutoPlaylist.allCases {
            let ids: [Int64] = AutoPlaylistRules.trackIDs(
                playlist, tracks: tracks, events: events, now: Int64.max, yearStart: Int64.min)
            XCTAssertLessThanOrEqual(ids.count, 2)
        }
    }

    // MARK: - Recently played

    func testRecentlyPlayedIsByLastListen() {
        let tracks: [TrackFacts] = [fact(1), fact(2, rating: -1), fact(3), fact(4)]
        let events: [PlayEvent] = [
            listen(1, 100), listen(2, 300), listen(3, 200), listen(1, 250), skip(4, 900), skip(3, 900),
        ]
        XCTAssertEqual(list(.recentlyPlayed, tracks, events), [2, 1, 3], "a skip is no listen; a fact does not sink")
    }

    func testRecentlyPlayedBreaksTiesByNewestTrackAndStopsAtFifty() {
        let tracks: [TrackFacts] = (1...60).map { (id: Int64) -> TrackFacts in fact(id) }
        let events: [PlayEvent] = (1...60).map { (id: Int64) -> PlayEvent in listen(id, 500) }
        let expected: [Int64] = Array((11...60).reversed())
        XCTAssertEqual(list(.recentlyPlayed, tracks, events), expected)
    }

    // MARK: - Most played

    func testMostPlayedIsByListensThenNewestThenTrack() {
        let tracks: [TrackFacts] = [fact(5), fact(4), fact(3), fact(2), fact(1)]
        let events: [PlayEvent] = [
            listen(1, 10), listen(2, 20), listen(3, 5), listen(3, 6), listen(4, 20), skip(5, 30),
        ]
        XCTAssertEqual(list(.mostPlayed, tracks, events), [3, 2, 4, 1])
    }

    func testDislikedTracksSinkBeforeTheLimit() {
        var tracks: [TrackFacts] = (1...50).map { (id: Int64) -> TrackFacts in fact(id) }
        var events: [PlayEvent] = (1...50).map { (id: Int64) -> PlayEvent in listen(id, 10) }
        tracks.append(fact(51, rating: -1))
        events += [listen(51, 20), listen(51, 30)]
        let full: [Int64] = list(.mostPlayed, tracks, events)
        XCTAssertEqual(full.count, 50)
        XCTAssertFalse(full.contains(51), "the most listened track, but disliked: the others fill the list")
        let short: [Int64] = list(.mostPlayed, Array(tracks.suffix(2)), events)
        XCTAssertEqual(short, [50, 51], "it is last, not out")
    }

    // MARK: - Favorites

    func testFavoritesAreTheLikedOnesByNewestLike() {
        let tracks: [TrackFacts] = [
            fact(1, rating: 1, ratedAt: 100), fact(2, rating: 1, ratedAt: 300), fact(3, rating: -1, ratedAt: 400),
            fact(4, rating: 0, ratedAt: 500), fact(5, rating: 1, ratedAt: 300), fact(6, rating: 1),
        ]
        XCTAssertEqual(list(.favorites, tracks), [5, 2, 1, 6])
    }

    func testFavoritesStopAtFiveHundred() {
        let tracks: [TrackFacts] = (1...600).map { (id: Int64) -> TrackFacts in fact(id, rating: 1, ratedAt: id) }
        let ids: [Int64] = list(.favorites, tracks)
        XCTAssertEqual(ids.count, 500)
        XCTAssertEqual(ids.first, 600)
    }

    // MARK: - This year

    func testTheYearStartsAtItsFirstInstant() {
        let tracks: [TrackFacts] = [fact(1), fact(2), fact(3), fact(4, rating: -1)]
        let events: [PlayEvent] = [
            listen(1, yearStart), listen(2, yearStart - 1), listen(2, yearStart - 2),
            listen(3, yearStart - 1), listen(3, yearStart + 1), listen(3, yearStart + 2),
            listen(4, yearStart + 1), listen(4, yearStart + 2), listen(4, yearStart + 3),
        ]
        XCTAssertEqual(list(.thisYear, tracks, events), [3, 1, 4])
        XCTAssertEqual(list(.mostPlayed, tracks, events), [3, 2, 1, 4], "the other list counts every year")
    }

    // MARK: - Favorite artists

    func testArtistsAreByScoreAndTheirTracksByListens() {
        let tracks: [TrackFacts] = [
            fact(1, artist: 10), fact(2, artist: 10), fact(3, artist: 20), fact(4, artist: 20, rating: -1),
            fact(5, artist: 30), fact(6),
        ]
        let events: [PlayEvent] = [
            listen(1, now), listen(2, now), listen(2, now), listen(2, now),  // artist 10: 4
            listen(3, now), listen(3, now), listen(3, now),  // artist 20: 3 - 2 = 1
            listen(6, now),  // no artist
        ]
        XCTAssertEqual(list(.favoriteArtists, tracks, events), [2, 1, 3, 4], "the disliked track is last")
    }

    func testALikeCountsTwoAndDoesNotDecay() {
        let tracks: [TrackFacts] = [
            fact(1, artist: 10, rating: 1, ratedAt: 0), fact(2, artist: 20), fact(3, artist: 30),
        ]
        let events: [PlayEvent] = [listen(2, now), listen(3, now), listen(3, now), listen(3, now)]
        XCTAssertEqual(list(.favoriteArtists, tracks, events), [3, 1, 2])
    }

    func testAListenOfNinetyDaysAgoWeighsHalf() {
        let tracks: [TrackFacts] = [fact(1, artist: 10), fact(2, artist: 10)]
        let old: Int64 = now - 90 * day
        XCTAssertEqual(list(.favoriteArtists, tracks, [listen(1, old), skip(2, now)]), [], "0.5 - 0.5 is not above 0")
        XCTAssertEqual(list(.favoriteArtists, tracks, [listen(1, old + day), skip(2, now)]), [1, 2])
        XCTAssertEqual(list(.favoriteArtists, tracks, [listen(1, old - day), skip(2, now)]), [])
        XCTAssertEqual(list(.favoriteArtists, tracks, [listen(1, old), skip(2, old)]), [1, 2], "a skip fades as well")
    }

    func testAListenInTheFutureCountsAsOne() {
        let tracks: [TrackFacts] = [fact(1, artist: 10), fact(2, artist: 20)]
        let events: [PlayEvent] = [listen(1, now + 900 * day), listen(2, now), listen(2, now)]
        XCTAssertEqual(list(.favoriteArtists, tracks, events), [2, 1])
    }

    func testSkipsLowerAnArtist() {
        let tracks: [TrackFacts] = [fact(1, artist: 10), fact(2, artist: 20)]
        let listens: [PlayEvent] = [listen(1, now), listen(1, now), listen(1, now), listen(2, now), listen(2, now)]
        XCTAssertEqual(list(.favoriteArtists, tracks, listens), [1, 2])
        let skips: [PlayEvent] = [skip(1, now), skip(1, now), skip(1, now)]
        XCTAssertEqual(list(.favoriteArtists, tracks, listens + skips), [2, 1])
    }

    func testAnArtistWithoutAPositiveScoreIsLeftOut() {
        let tracks: [TrackFacts] = [
            fact(1, artist: 10), fact(2, artist: 20, rating: -1), fact(3, artist: 30), fact(4, artist: 40),
        ]
        let events: [PlayEvent] = [listen(2, now), listen(2, now), skip(3, now), listen(4, now)]
        XCTAssertEqual(list(.favoriteArtists, tracks, events), [4])
    }

    func testFiveArtistsAndTiesByArtist() {
        let tracks: [TrackFacts] = (1...7).map { (id: Int64) -> TrackFacts in fact(id, artist: 100 - id) }
        let events: [PlayEvent] = (1...7).map { (id: Int64) -> PlayEvent in listen(id, now) }
        XCTAssertEqual(list(.favoriteArtists, tracks, events), [7, 6, 5, 4, 3])
    }

    // MARK: - Added and never played

    func testRecentlyAddedIsByImportTime() {
        let tracks: [TrackFacts] = [fact(1, added: 5), fact(2, added: 9, rating: -1), fact(3, added: 5), fact(4, added: 1)]
        XCTAssertEqual(list(.recentlyAdded, tracks), [2, 3, 1, 4])
        let many: [TrackFacts] = (1...70).map { (id: Int64) -> TrackFacts in fact(id, added: id) }
        XCTAssertEqual(list(.recentlyAdded, many).count, 50)
    }

    func testNeverPlayedKeepsTheSkippedAndSinksTheDisliked() {
        let tracks: [TrackFacts] = [
            fact(1, added: 1), fact(2, added: 2), fact(3, added: 3), fact(4, added: 4, rating: -1), fact(5, added: 3),
        ]
        XCTAssertEqual(list(.neverPlayed, tracks, [listen(2, now), skip(3, now)]), [5, 3, 1, 4])
        let many: [TrackFacts] = (1...150).map { (id: Int64) -> TrackFacts in fact(id, added: id) }
        XCTAssertEqual(list(.neverPlayed, many).count, 100)
    }
}

import Foundation
import XCTest
import SonanceCore
import SonanceData

/// "Modifica dati" on any track (slice 6.6, ADR 0047). Every name is invented.
final class TrackCorrectionTests: XCTestCase {
    private func add(
        _ store: LibraryStore, _ hash: String, title: String = "Brano", artists: [String] = ["Banda Uno"],
        album: String? = "Porto", albumArtist: String? = nil, state: RecognitionState = .autoAccepted(score: 0.9, source: "mb_s")
    ) async throws -> TrackRecord {
        return try await store.insertTrack(
            NewTrack(
                contentHash: hash, fileExtension: "m4a", byteSize: 10, title: title,
                artists: artists.enumerated().map { (item: (offset: Int, element: String)) -> ArtistCredit in
                    ArtistCredit(name: item.element, role: item.offset == 0 ? .primary : .featured)
                },
                album: album.map { (name: String) -> AlbumRef in AlbumRef(title: name, artist: albumArtist) }, year: 1999,
                recognition: state, recordingMBID: "rec-" + hash))
    }

    private func names(_ track: TrackRecord) -> [String] {
        return track.artists.map { (artist: TrackArtist) -> String in artist.name }
    }

    private func roles(_ track: TrackRecord) -> [ArtistRole] {
        return track.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }
    }

    private func proposal(
        title: String = "Molo", artist: String = "Orsa", album: String? = "Riva", albumArtist: String? = nil,
        source: CatalogSource = .musicBrainzFielded
    ) -> StoredCandidate {
        return StoredCandidate(
            rank: 0, source: source.rawValue, title: title, artist: artist, allArtists: [artist, "Faro"], album: album,
            albumArtist: albumArtist, year: 2011, recordingMBID: "rec-new", releaseGroupMBID: "rg-new", score: 0.9,
            guests: ["Faro"])
    }

    private func albumTitles(_ store: LibraryStore) async throws -> [String] {
        let albums: [AlbumRecord] = try await store.albums()
        return albums.map { (album: AlbumRecord) -> String in album.title }
    }

    private func artistNames(_ store: LibraryStore) async throws -> [String] {
        let artists: [ArtistRecord] = try await store.artists()
        return artists.map { (artist: ArtistRecord) -> String in artist.name }
    }

    func testARecognizedTrackTakesWhatTheUserTyped() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        let done: TrackRecord = try await store.correctTrack(
            trackID: track.id,
            TrackCorrection(title: "  Molo ", version: "Live", artists: ["Orsa", " ", "Faro"], album: "Riva"))
        XCTAssertEqual(done.title, "Molo")
        XCTAssertEqual(done.version, "Live")
        XCTAssertEqual(names(done), ["Orsa", "Faro"])
        XCTAssertEqual(roles(done), [.primary, .primary], "names alone are all main artists")
        XCTAssertEqual(done.albumTitle, "Riva")
        XCTAssertEqual(done.recognition, .userConfirmed)
        XCTAssertNil(done.recordingMBID, "it was the recording of another song")
        let titles: [String] = try await albumTitles(store)
        XCTAssertEqual(titles, ["Riva"])
        let artists: [String] = try await artistNames(store)
        XCTAssertEqual(artists, ["Faro", "Orsa"])
        let found: [TrackRecord] = try await store.search("molo orsa", limit: 5)
        XCTAssertEqual(found.count, 1)
        let stale: [TrackRecord] = try await store.search("banda", limit: 5)
        XCTAssertTrue(stale.isEmpty)
        let counts: RecognitionCounts = try await store.recognitionCounts(now: 0)
        XCTAssertEqual(counts.confirmedBy, [.typed: 1])
    }

    func testOnlyTheAlbumChangesAndTheRecordingStays() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        let done: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Banda Uno"], album: "Riva"))
        XCTAssertEqual(done.recordingMBID, "rec-a")
        let none: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Banda Uno"], album: " "))
        XCTAssertNil(none.albumID)
        let titles: [String] = try await albumTitles(store)
        XCTAssertEqual(titles, [])
    }

    func testTheCoverFollowsTheOnlyTrackOfAnAlbum() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        try await store.setAlbumCover(albumID: try XCTUnwrap(track.albumID), fileName: "c.jpg")
        let renamed: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Banda Uno"], album: "Porti"))
        XCTAssertEqual(renamed.coverFile, "c.jpg")
        // The wrong artist leaves the library: the album was theirs only because of this track.
        let artist: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Orsa"], album: "Porti"))
        XCTAssertEqual(artist.coverFile, "c.jpg")
        let artists: [String] = try await artistNames(store)
        XCTAssertEqual(artists, ["Orsa"])
        // Another song altogether: not this cover.
        let other: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Altro", artists: ["Faro"], album: "Riva"))
        XCTAssertNil(other.coverFile)
    }

    func testATrackThatLeavesAnAlbumTakesNoCoverAndTheOthersStay() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        let other: TrackRecord = try await add(store, "b", title: "Secondo")
        try await store.setAlbumCover(albumID: try XCTUnwrap(track.albumID), fileName: "c.jpg")
        let guest: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Orsa"], album: "Porto"))
        XCTAssertEqual(guest.albumID, other.albumID, "one track by somebody else does not leave the album")
        let moved: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Orsa"], album: "Riva"))
        XCTAssertNil(moved.coverFile)
        let stays: TrackRecord? = try await store.track(id: other.id)
        XCTAssertEqual(stays?.albumTitle, "Porto")
        XCTAssertEqual(stays?.coverFile, "c.jpg")
    }

    func testAnotherSpellingChangesForAllTheTracks() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", artists: ["guè"], album: "porto")
        let other: TrackRecord = try await add(store, "b", artists: ["guè"], album: "porto")
        _ = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Gué"], album: "Porto"))
        let read: TrackRecord? = try await store.track(id: other.id)
        let second: TrackRecord = try XCTUnwrap(read)
        XCTAssertEqual(names(second), ["Gué"])
        XCTAssertEqual(second.albumTitle, "Porto")
        XCTAssertEqual(second.albumID, track.albumID)
    }

    func testANameNewToTheTrackTakesTheSpellingOfTheLibrary() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        _ = try await add(store, "b", artists: ["Orsa Minore"], album: nil)
        let done: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Banda Uno", "orsa minore"], album: "Porto"))
        XCTAssertEqual(names(done), ["Banda Uno", "Orsa Minore"])
    }

    func testACompilationKeepsItsAlbumArtist() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", album: "Estate", albumArtist: "Artisti Vari")
        _ = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Brano", artists: ["Banda Uno"], album: "Estate 2004"))
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String? in album.albumArtistName }, ["Artisti Vari"])
        XCTAssertEqual(albums.first?.title, "Estate 2004")
    }

    func testNothingIsWrittenWithoutATitleOrAnArtist() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        for typed: TrackCorrection in [
            TrackCorrection(title: " ", artists: ["Orsa"]), TrackCorrection(title: "Molo", artists: [" "]),
        ] {
            do {
                _ = try await store.correctTrack(trackID: track.id, typed)
                XCTFail("refused")
            } catch {
                XCTAssertEqual(error as? LibraryError, .emptyMetadata)
            }
        }
        do {
            _ = try await store.correctTrack(trackID: 999, TrackCorrection(title: "Molo", artists: ["Orsa"]))
            XCTFail("unknown track")
        } catch {
            XCTAssertEqual(error as? LibraryError, .notFound)
        }
        let same: TrackRecord? = try await store.track(id: track.id)
        XCTAssertEqual(same, track)
    }

    func testTheAlbumLeavesTheWrongArtistWithTheirLastTrack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let first: TrackRecord = try await add(store, "a")
        let second: TrackRecord = try await add(store, "b", title: "Secondo")
        try await store.setAlbumCover(albumID: try XCTUnwrap(first.albumID), fileName: "c.jpg")
        _ = try await store.correctTrack(
            trackID: first.id, TrackCorrection(title: "Brano", artists: ["Orsa"], album: "Porto"))
        let half: [String] = try await artistNames(store)
        XCTAssertEqual(half, ["Banda Uno", "Orsa"])
        let done: TrackRecord = try await store.correctTrack(
            trackID: second.id, TrackCorrection(title: "Secondo", artists: ["Orsa"], album: "Porto"))
        let artists: [String] = try await artistNames(store)
        XCTAssertEqual(artists, ["Orsa"])
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> Int in album.trackCount }, [2])
        XCTAssertEqual(albums.first?.albumArtistName, "Orsa")
        XCTAssertEqual(done.coverFile, "c.jpg")
    }

    func testAnAlbumTheLibraryHadKeepsItsLook() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let single: TrackRecord = try await add(store, "a", album: "Molo")
        _ = try await add(store, "b", title: "Secondo", album: "Riva")
        try await store.setAlbumCover(albumID: try XCTUnwrap(single.albumID), fileName: "c.jpg")
        let moved: TrackRecord = try await store.correctTrack(
            trackID: single.id, TrackCorrection(title: "Brano", artists: ["Banda Uno"], album: "Riva"))
        XCTAssertNil(moved.coverFile)
        let titles: [String] = try await albumTitles(store)
        XCTAssertEqual(titles, ["Riva"])
    }

    func testAFieldLeftAloneKeepsWhatArrivedMeanwhile() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", album: nil, state: .tagged)
        let opened: TrackCorrection = TrackCorrection(track)
        _ = try await store.applyEnrichment(trackID: track.id, fill: EnrichmentFill(albumTitle: "Riva"))
        var typed: TrackCorrection = opened
        typed.title = "Molo"
        let done: TrackRecord = try await store.correctTrack(trackID: track.id, typed, opened: opened)
        XCTAssertEqual(done.title, "Molo")
        XCTAssertEqual(done.albumTitle, "Riva")
    }

    func testALateEnrichmentDoesNotUndoTheCorrection() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", album: nil, state: .tagged)
        let edited: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Molo", artists: ["Orsa"]))
        let late: TrackRecord? = try await store.applyEnrichment(
            trackID: track.id, fill: EnrichmentFill(recordingMBID: "rec-old", albumTitle: "Riva"))
        XCTAssertNil(late)
        let now: TrackRecord? = try await store.track(id: track.id)
        XCTAssertEqual(now, edited)
    }

    func testTheLyricsOfTheWrongSongGo() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        // Before migration 12 nobody noted the song.
        _ = try await store.storeLyrics(trackID: track.id, kind: .synced, synced: "[00:01.00]la", plain: "la", askedAt: 5)
        _ = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "brano", artists: ["Banda Uno"], album: "Riva"))
        let kept: TrackLyricsRecord? = try await store.lyrics(trackID: track.id)
        XCTAssertNotNil(kept, "the same song")
        _ = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Molo", artists: ["Banda Uno"], album: "Riva"))
        let gone: TrackLyricsRecord? = try await store.lyrics(trackID: track.id)
        XCTAssertNil(gone)
    }

    // MARK: - Roles and proposals (ADR 0066)

    func testTheRolesAreWrittenAndTheFirstIsAlwaysTheMainArtist() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", album: nil)
        let done: TrackRecord = try await store.correctTrack(
            trackID: track.id,
            TrackCorrection(title: "Brano", artists: [
                ArtistCredit(name: " ", role: .featured), ArtistCredit(name: "Orsa", role: .producer),
                ArtistCredit(name: "Faro", role: .featured), ArtistCredit(name: "Orsa", role: .producer),
                ArtistCredit(name: "Vela", role: .primary), ArtistCredit(name: "orsa", role: .featured),
            ]))
        XCTAssertEqual(names(done), ["Orsa", "Faro", "Orsa", "Vela"], "once as performer, once as producer")
        XCTAssertEqual(roles(done), [.primary, .featured, .producer, .primary])
        XCTAssertEqual(done.artistKey, "orsa")
        XCTAssertEqual(TrackCorrection(done).artists[2], ArtistCredit(name: "Orsa", role: .producer))
    }

    func testOnlyARoleChanged() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", artists: ["Banda Uno", "Faro"])
        let opened: TrackCorrection = TrackCorrection(track)
        var typed: TrackCorrection = opened
        typed.artists[1].role = .producer
        XCTAssertNotEqual(typed, opened)
        let done: TrackRecord = try await store.correctTrack(trackID: track.id, typed, opened: opened)
        XCTAssertEqual(roles(done), [.primary, .producer])
        XCTAssertEqual(done.recordingMBID, "rec-a", "the same song")
        XCTAssertEqual(done.albumID, track.albumID)
        // Roles left alone keep what the track holds now.
        let later: TrackRecord = try await store.correctTrack(trackID: track.id, opened, opened: opened)
        XCTAssertEqual(roles(later), [.primary, .producer])
    }

    func testAProposalBringsItsRecordingReleaseGroupAndYear() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(
            NewTrack(contentHash: "a", fileExtension: "m4a", byteSize: 10, title: "Senza nome", artists: []))
        let candidate: StoredCandidate = proposal(title: "Molo (feat. Vela)")
        let match: AppliedMatch = AppliedMatch(candidate)
        XCTAssertEqual(match.title, "Molo")
        let done: TrackRecord = try await store.correctTrack(
            trackID: raw.id, TrackCorrection(title: "molo", artists: match.artists, album: "RIVA"), catalog: candidate)
        XCTAssertEqual(done.title, "molo", "what the user typed")
        XCTAssertEqual(names(done), ["Orsa", "Faro", "Vela"])
        XCTAssertEqual(roles(done), [.primary, .featured, .featured])
        XCTAssertEqual(done.recordingMBID, "rec-new")
        XCTAssertEqual(done.releaseGroupMBID, "rg-new")
        XCTAssertEqual(done.year, 2011)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> Int? in album.year }, [2011])
        XCTAssertEqual(albums.first?.albumArtistName, "Orsa")
        XCTAssertEqual(done.recognition, .userConfirmed)
    }

    func testAProposalDoesNotReplaceTheGroupOfTheAlbumTheTrackStaysOn() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await store.insertTrack(
            NewTrack(
                contentHash: "a", fileExtension: "m4a", byteSize: 10, title: "Molo", artists: [ArtistCredit(name: "Orsa")],
                album: AlbumRef(title: "Riva"), year: 1999, releaseGroupMBID: "rg-old"))
        let done: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(track), catalog: proposal())
        XCTAssertEqual(done.recordingMBID, "rec-new")
        XCTAssertEqual(done.releaseGroupMBID, "rg-old")
        XCTAssertEqual(done.year, 1999, "a year that is there stays, as in every match")
    }

    func testAProposalChangedAfterwardsIsIgnored() async throws {
        for typed: TrackCorrection in [
            TrackCorrection(title: "Molo 2", artists: ["Orsa", "Faro"], album: "Riva"),
            TrackCorrection(title: "Molo", artists: ["Vela", "Orsa"], album: "Riva"),
            TrackCorrection(title: "Molo", artists: ["Orsa"], album: "Altra riva"),
            TrackCorrection(title: "Molo", artists: ["Orsa"]),
        ] {
            let store: LibraryStore = try LibraryStore.inMemory()
            let track: TrackRecord = try await add(store, "a")
            let done: TrackRecord = try await store.correctTrack(trackID: track.id, typed, catalog: proposal())
            XCTAssertNil(done.recordingMBID, typed.title)
            XCTAssertNil(done.releaseGroupMBID)
            XCTAssertEqual(done.year, 1999)
        }
    }

    func testAProposalOfITunesGivesNoIdentifiersAndNoYear() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(
            NewTrack(contentHash: "a", fileExtension: "m4a", byteSize: 10, title: "Senza nome", artists: []))
        let done: TrackRecord = try await store.correctTrack(
            trackID: raw.id, TrackCorrection(title: "Molo", artists: ["Orsa"], album: "Riva"),
            catalog: proposal(source: .iTunes))
        XCTAssertEqual(done.title, "Molo")
        XCTAssertEqual(done.albumTitle, "Riva")
        XCTAssertNil(done.recordingMBID)
        XCTAssertNil(done.releaseGroupMBID)
        XCTAssertNil(done.year)
    }

    /// It says nothing about the album: the one in the form is good, and gets no release group from it.
    func testAProposalWithoutAnAlbumLeavesTheAlbumToTheUser() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a")
        let other: TrackRecord = try await add(store, "b", title: "Secondo")
        let done: TrackRecord = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Molo", artists: ["Orsa"]), catalog: proposal(album: nil))
        XCTAssertNil(done.albumID)
        XCTAssertEqual(done.recordingMBID, "rec-new")
        let stays: TrackRecord? = try await store.track(id: other.id)
        XCTAssertNil(stays?.releaseGroupMBID)
        let second: TrackRecord = try await store.correctTrack(
            trackID: other.id, TrackCorrection(title: "Molo", artists: ["Orsa"], album: "Porto"), catalog: proposal(album: nil))
        XCTAssertEqual(second.albumTitle, "Porto")
        XCTAssertEqual(second.recordingMBID, "rec-new")
        XCTAssertNil(second.releaseGroupMBID)
    }

    func testTheCoverFollowsAProposalUntilItsOwnIsHere() async throws {
        for file: String in ["rg-old.jpg", "embedded.jpg"] {
            let store: LibraryStore = try LibraryStore.inMemory()
            let track: TrackRecord = try await store.insertTrack(
                NewTrack(
                    contentHash: "a", fileExtension: "m4a", byteSize: 10, title: "Molo", artists: [ArtistCredit(name: "Orsa")],
                    album: AlbumRef(title: "Porto"), releaseGroupMBID: "rg-old"))
            try await store.setAlbumCover(albumID: try XCTUnwrap(track.albumID), fileName: file)
            let done: TrackRecord = try await store.correctTrack(
                trackID: track.id, TrackCorrection(title: "Molo", artists: ["Orsa"], album: "Riva"),
                catalog: proposal(albumArtist: "Artisti Vari"))
            XCTAssertEqual(done.releaseGroupMBID, "rg-new")
            XCTAssertEqual(done.coverFile, file)
            let albums: [AlbumRecord] = try await store.albums()
            XCTAssertEqual(albums.map { (album: AlbumRecord) -> String? in album.albumArtistName }, ["Artisti Vari"])
        }
    }

    /// A lookup that was running when the user saved writes nothing.
    func testALateRecognitionDoesNotUndoTheCorrection() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", state: .pending)
        _ = try await store.correctTrack(trackID: track.id, TrackCorrection(title: "Molo", artists: ["Orsa"]))
        let wrote: Bool = try await store.applyRecognitionIfPending(
            trackID: track.id, state: .autoAccepted(score: 0.9, source: "mb_s"),
            match: AppliedMatch(title: "Sbagliato"), candidates: [])
        XCTAssertFalse(wrote)
    }
}

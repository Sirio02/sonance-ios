import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Migration 9 and the artists' photos (slice 6.2). Every name is invented.
final class ArtistImageStoreTests: XCTestCase {
    private func add(
        _ store: LibraryStore, _ hash: String, artists: [String], recording: String? = nil, group: String? = nil,
        state: RecognitionState = .tagged
    ) async throws -> TrackRecord {
        return try await store.insertTrack(
            NewTrack(
                contentHash: hash, fileExtension: "m4a", byteSize: 10, title: "Brano " + hash,
                artists: artists.map { (name: String) -> ArtistCredit in ArtistCredit(name: name) },
                album: group.map { (_: String) -> AlbumRef in AlbumRef(title: "Porto") }, recognition: state,
                recordingMBID: recording,
                releaseGroupMBID: group))
    }

    /// The catalogue credits a recording to who performs it: one they only produced says nothing about them (ADR 0066 #5).
    func testAProducedRecordingIsNoEvidence() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        for (hash, credits): (String, [ArtistCredit]) in [
            ("b", [ArtistCredit(name: "Orsa"), ArtistCredit(name: "Banda Uno", role: .featured)]),
            ("a", [ArtistCredit(name: "Banda Uno"), ArtistCredit(name: "Orsa", role: .producer)]),
        ] {
            _ = try await store.insertTrack(
                NewTrack(
                    contentHash: hash, fileExtension: "m4a", byteSize: 10, title: "Brano", artists: credits,
                    recognition: .tagged, recordingMBID: "rec-" + hash))
        }
        let orsaID: Int64 = try await artistID(store, "Orsa")
        let orsa: ArtistEvidence = try await store.artistEvidence(artistID: orsaID, limit: 5)
        XCTAssertEqual(orsa.recordings, ["rec-b"])
        let bandaID: Int64 = try await artistID(store, "Banda Uno")
        let banda: ArtistEvidence = try await store.artistEvidence(artistID: bandaID, limit: 5)
        XCTAssertEqual(banda.recordings, ["rec-a", "rec-b"], "alone on the second track: a producer beside them does not count")
    }

    private func artistID(_ store: LibraryStore, _ name: String) async throws -> Int64 {
        let found: [ArtistRecord] = try await store.searchArtists(name, limit: 5)
        return try XCTUnwrap(found.first { (record: ArtistRecord) -> Bool in record.name == name }).id
    }

    private let photo: ArtistImageRecord = ArtistImageRecord(
        artistMBID: "mb-1", fileName: "artist-1.jpg", author: "Ada", license: "CC BY 4.0", pageURL: "https://x", askedAt: 50)

    func testAPhotoIsReadBackAndShownInTheLists() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(store, "a", artists: ["Banda Uno"])
        let id: Int64 = try await artistID(store, "Banda Uno")
        let before: ArtistImageRecord? = try await store.artistImage(artistID: id)
        XCTAssertNil(before)
        let stored: Bool = try await store.storeArtistImage(artistID: id, photo)
        XCTAssertTrue(stored)
        let read: ArtistImageRecord? = try await store.artistImage(artistID: id)
        XCTAssertEqual(read, photo)
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (artist: ArtistRecord) -> String? in artist.imageFile }, ["artist-1.jpg"])
        let files: Set<String> = try await store.artistImageFiles()
        XCTAssertEqual(files, ["artist-1.jpg"])
        let nobody: Bool = try await store.storeArtistImage(artistID: 999, photo)
        XCTAssertFalse(nobody)
    }

    func testAMissKeepsThePhotoUnlessItsFileIsGone() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(store, "a", artists: ["Banda Uno"])
        let id: Int64 = try await artistID(store, "Banda Uno")
        _ = try await store.storeArtistImage(artistID: id, photo)
        _ = try await store.storeArtistImage(artistID: id, ArtistImageRecord(artistMBID: "mb-1", askedAt: 90))
        let kept: ArtistImageRecord? = try await store.artistImage(artistID: id)
        XCTAssertEqual(kept?.fileName, "artist-1.jpg")
        XCTAssertEqual(kept?.askedAt, 90)
        let miss: ArtistImageRecord = ArtistImageRecord(artistMBID: nil, askedAt: 95)
        _ = try await store.storeArtistImage(artistID: id, miss, keepingPhoto: false)
        let gone: ArtistImageRecord? = try await store.artistImage(artistID: id)
        XCTAssertEqual(gone, miss)
        let counts: ArtistImageCounts = try await store.artistImageCounts()
        XCTAssertEqual(counts, ArtistImageCounts(asked: 1, found: 0, unidentified: 1))
    }

    func testAnotherArtistOrNobodyTakesThePhotoAway() async throws {
        for other: String? in ["mb-2", nil] {
            let store: LibraryStore = try LibraryStore.inMemory()
            _ = try await add(store, "a", artists: ["Banda Uno"])
            let id: Int64 = try await artistID(store, "Banda Uno")
            _ = try await store.storeArtistImage(artistID: id, photo)
            _ = try await store.storeArtistImage(artistID: id, ArtistImageRecord(artistMBID: other, askedAt: 90))
            let read: ArtistImageRecord? = try await store.artistImage(artistID: id)
            XCTAssertEqual(read, ArtistImageRecord(artistMBID: other, askedAt: 90), "a namesake's photo must not stay")
        }
    }

    func testAnIdentityCheckMovesOnlyItsOwnDate() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(store, "a", artists: ["Banda Uno"])
        let id: Int64 = try await artistID(store, "Banda Uno")
        _ = try await store.storeArtistImage(artistID: id, photo)
        try await store.noteArtistIdentified(artistID: id, at: 80)
        let read: ArtistImageRecord? = try await store.artistImage(artistID: id)
        XCTAssertEqual(read?.askedAt, 50)
        XCTAssertEqual(read?.identifiedAt, 80)
        XCTAssertEqual(read?.fileName, "artist-1.jpg")
    }

    func testTheUsersChoiceWinsAndGoesBackToTheAutomaticPhoto() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(store, "a", artists: ["Banda Uno"])
        let id: Int64 = try await artistID(store, "Banda Uno")
        _ = try await store.storeArtistImage(artistID: id, photo)
        for (choice, shown): (ArtistPhotoChoice?, String?) in [
            (.own(fileName: "own-artist-1.jpg"), "own-artist-1.jpg"), (.hidden, nil), (nil, "artist-1.jpg"),
        ] {
            let stored: Bool = try await store.setArtistPhotoChoice(artistID: id, choice, at: 1)
            XCTAssertTrue(stored)
            let read: ArtistPhotoChoice? = try await store.artistPhotoChoice(artistID: id)
            XCTAssertEqual(read, choice)
            let artist: ArtistRecord? = try await store.artist(id: id)
            XCTAssertEqual(artist?.imageFile, shown)
        }
        let gone: Bool = try await store.setArtistPhotoChoice(artistID: 999, .hidden, at: 1)
        XCTAssertFalse(gone)
    }

    /// Recognition corrects a spelling: the photo follows. Another artist never inherits it.
    func testTheUsersPhotoFollowsANewSpellingOnly() async throws {
        for (renamed, follows): (String, Bool) in [("The Lanterne", true), ("Orsa Minore", false), ("Lanterne Latina", false)] {
            let store: LibraryStore = try LibraryStore.inMemory()
            _ = try await add(store, "a", artists: ["Lanterne"])
            _ = try await add(store, "b", artists: ["Lanterne"])
            let old: Int64 = try await artistID(store, "Lanterne")
            _ = try await store.setArtistPhotoChoice(artistID: old, .own(fileName: "own-artist-1.jpg"), at: 1)
            let tracks: [TrackRecord] = try await store.tracks(sort: .title, after: nil, limit: 10).rows
            XCTAssertEqual(tracks.count, 2)
            for (index, track): (Int, TrackRecord) in tracks.enumerated() {
                _ = try await store.updateMetadata(
                    trackID: track.id, title: track.title, version: nil,
                    artists: [ArtistCredit(name: renamed, role: .primary)], album: nil, year: nil)
                if index == 0 {
                    let kept: ArtistPhotoChoice? = try await store.artistPhotoChoice(artistID: old)
                    XCTAssertNotNil(kept, "the old name still has a track")
                }
            }
            let new: Int64 = try await artistID(store, renamed)
            let choice: ArtistPhotoChoice? = try await store.artistPhotoChoice(artistID: new)
            let expected: ArtistPhotoChoice? = follows ? ArtistPhotoChoice.own(fileName: "own-artist-1.jpg") : nil
            XCTAssertEqual(choice, expected, renamed)
        }
    }

    /// The first track was corrected to the new spelling, the last one to somebody else.
    func testTheUsersPhotoFindsASpellingMadeBefore() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let first: TrackRecord = try await add(store, "a", artists: ["Lanterne"])
        let last: TrackRecord = try await add(store, "b", artists: ["Lanterne"])
        let old: Int64 = try await artistID(store, "Lanterne")
        _ = try await store.setArtistPhotoChoice(artistID: old, .own(fileName: "own-artist-1.jpg"), at: 1)
        for (track, name): (TrackRecord, String) in [(first, "The Lanterne"), (last, "Orsa Minore")] {
            _ = try await store.updateMetadata(
                trackID: track.id, title: track.title, version: nil, artists: [ArtistCredit(name: name, role: .primary)],
                album: nil, year: nil)
        }
        let heir: Int64 = try await artistID(store, "The Lanterne")
        let choice: ArtistPhotoChoice? = try await store.artistPhotoChoice(artistID: heir)
        XCTAssertEqual(choice, ArtistPhotoChoice.own(fileName: "own-artist-1.jpg"))
        let dropped: Int = try await store.dropOwnArtistPhotos(fileNames: ["own-artist-1.jpg", "own-artist-9.jpg"])
        XCTAssertEqual(dropped, 1)
        let none: ArtistPhotoChoice? = try await store.artistPhotoChoice(artistID: heir)
        XCTAssertNil(none)
    }

    func testANewAutomaticAnswerLeavesTheUsersPhoto() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(store, "a", artists: ["Banda Uno"])
        let id: Int64 = try await artistID(store, "Banda Uno")
        _ = try await store.setArtistPhotoChoice(artistID: id, .own(fileName: "own-artist-1.jpg"), at: 1)
        _ = try await store.storeArtistImage(artistID: id, photo)
        let artist: ArtistRecord? = try await store.artist(id: id)
        XCTAssertEqual(artist?.imageFile, "own-artist-1.jpg")
        let files: [String] = try await store.ownArtistPhotoFiles()
        XCTAssertEqual(files, ["own-artist-1.jpg"])
    }

    func testADoubtfulMatchIsNoEvidence() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(
            store, "a", artists: ["Banda Uno"], recording: "rec-doubt", group: "rg-doubt",
            state: .toVerify(score: 0.6, source: "musicbrainz"))
        let id: Int64 = try await artistID(store, "Banda Uno")
        let none: ArtistEvidence = try await store.artistEvidence(artistID: id, limit: 3)
        XCTAssertEqual(none, ArtistEvidence(recordings: [], releaseGroups: [], changedAt: nil))
        _ = try await add(store, "b", artists: ["Banda Uno"], recording: "rec-sure")
        let sure: ArtistEvidence = try await store.artistEvidence(artistID: id, limit: 3)
        XCTAssertEqual(sure.recordings, ["rec-sure"])
    }

    func testTheEvidenceIsWhatWasRecognizedWithSoloTracksFirst() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await add(store, "a", artists: ["Banda Uno", "Neon Corsari"], recording: "rec-duet")
        let solo: TrackRecord = try await add(store, "b", artists: ["Banda Uno"], recording: "rec-solo", group: "rg-1")
        _ = try await add(store, "c", artists: ["Banda Uno"])
        _ = try await add(store, "d", artists: ["Orsa Minore"])
        let known: ArtistEvidence = try await store.artistEvidence(
            artistID: try await artistID(store, "Banda Uno"), limit: 3)
        XCTAssertEqual(known.recordings, ["rec-solo", "rec-duet"])
        XCTAssertEqual(known.releaseGroups, ["rg-1"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(known.changedAt), solo.updatedAt)
        let unknown: ArtistEvidence = try await store.artistEvidence(
            artistID: try await artistID(store, "Orsa Minore"), limit: 3)
        XCTAssertEqual(unknown, ArtistEvidence(recordings: [], releaseGroups: [], changedAt: nil))
    }

    func testTheAnswerGoesAwayWithTheArtist() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", artists: ["Banda Uno"])
        _ = try await store.storeArtistImage(artistID: try await artistID(store, "Banda Uno"), photo)
        _ = try await store.deleteTrack(id: track.id)
        let counts: ArtistImageCounts = try await store.artistImageCounts()
        XCTAssertEqual(counts.asked, 0)
    }
}

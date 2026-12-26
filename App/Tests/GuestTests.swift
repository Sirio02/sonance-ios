import Foundation
import SonanceCore
import UIKit
import XCTest
@testable import Sonance

/// Answers when the test says so. Files are named after the track.
actor GuestFetcherFake: GuestFetcher {
    private(set) var asked: [String] = []
    private var answers: [String: GuestFetchResult] = [:]

    func answer(_ name: String, _ result: GuestFetchResult?) { answers[name] = result }

    func fetch(
        _ url: URL, to destination: URL, limit: Int64,
        progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void
    ) async -> GuestFetchResult {
        let name: String = url.lastPathComponent
        asked.append(name)
        while answers[name] == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        guard let result: GuestFetchResult = answers[name], !Task.isCancelled else { return .later(after: nil) }
        if result == .done {
            progress(4, 4)
            try? FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data([1, 2, 3, 4]).write(to: destination)
        }
        return result
    }
}

private actor WriteLog {
    private(set) var count: Int = 0
    func add() { count += 1 }
}

/// Slice 8.2 (ADR 0052): the tracks of "Scopri" are downloaded, awaited by the player, and leave no trace. No test here
/// lets a file reach the player: that would create the engine (see `PlayerModel.warmUpAllowed`).
@MainActor
final class GuestTests: XCTestCase {
    private var root: URL = URL.temporaryDirectory

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeShelf(
        _ fetcher: GuestFetcherFake, late: Double = 60, limit: Int64 = 1_000, isAllowed: Bool = true
    ) -> GuestShelf {
        return GuestShelf(
            fetcher: fetcher, root: root, lateSeconds: late, limit: limit, isAllowed: { () -> Bool in isAllowed },
            waitToRetry: { (_: Int) async -> Bool in !Task.isCancelled })
    }

    private func record(_ id: String = "porto", tracks: Int = 3) throws -> DiscoverRecord {
        let license: CreativeCommonsLicense = try XCTUnwrap(
            CreativeCommonsLicense(url: "https://creativecommons.org/licenses/by/4.0/"))
        return DiscoverRecord(
            summary: DiscoverSummary(id: id, title: "Porto", artist: "Marea Alta", license: license),
            tracks: (1...tracks).map { (number: Int) -> DiscoverTrack in
                DiscoverTrack(
                    fileName: "\(number).mp3", title: "Brano \(number)", artist: "Marea Alta", number: number,
                    seconds: 200, bytes: 4)
            },
            coverFileName: nil)
    }

    private func eventually(
        _ message: String, _ isTrue: @MainActor () async -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<400 {
            if await isTrue() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail(message, file: file, line: line)
    }

    // MARK: Downloads

    func testATrackArrivesAndIsFoundAgain() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        let shelf: GuestShelf = makeShelf(fetcher)
        let rows: [TrackRow] = shelf.rows(of: try record())
        XCTAssertTrue(rows.allSatisfy(\.isGuest))
        XCTAssertEqual(rows.first?.durationMs, 200_000)
        let id: Int64 = rows[0].id
        var arrived: [Int64] = []
        shelf.onArrived = { (id: Int64) in arrived.append(id) }
        XCTAssertEqual(shelf.state(of: id), .absent)
        XCTAssertNil(shelf.fileURL(of: id))
        shelf.want(id)
        XCTAssertEqual(shelf.state(of: id), .arriving(fraction: nil, isLate: false))
        await fetcher.answer("1.mp3", .done)
        await eventually("the track did not arrive") { shelf.state(of: id) == .ready }
        XCTAssertEqual(arrived, [id])
        XCTAssertNotNil(shelf.fileURL(of: id))
        XCTAssertEqual(shelf.summary(of: id)?.id, "porto")

        let again: GuestShelf = makeShelf(fetcher)
        let found: Int64 = again.rows(of: try record())[0].id
        XCTAssertEqual(again.state(of: found), .ready, "left from another time")
    }

    func testARefusedTrackIsTriedThreeTimesThenOnlyWhenAsked() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .later(after: nil))
        let shelf: GuestShelf = makeShelf(fetcher)
        let id: Int64 = shelf.rows(of: try record())[0].id
        shelf.want(id)
        await eventually("not refused") { shelf.state(of: id) == .refused }
        var asked: [String] = await fetcher.asked
        XCTAssertEqual(asked.count, GuestRules.attempts)
        await fetcher.answer("1.mp3", nil)
        shelf.retry(id)
        XCTAssertEqual(shelf.running, id)
        await eventually("not asked again") { await fetcher.asked.count == GuestRules.attempts + 1 }
        await fetcher.answer("1.mp3", .gone)
        await eventually("not gone") { shelf.state(of: id) == .gone }
        XCTAssertTrue(shelf.isGone(id))
        shelf.retry(id)
        asked = await fetcher.asked
        XCTAssertEqual(asked.count, GuestRules.attempts + 1, "a missing file is not asked again")
    }

    func testTheTappedTrackTakesThePlaceOfTheOneBroughtAhead() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        let shelf: GuestShelf = makeShelf(fetcher)
        let ids: [Int64] = shelf.rows(of: try record()).map(\.id)
        shelf.preload(ids[0])
        XCTAssertEqual(shelf.running, ids[0])
        shelf.want(ids[2])
        XCTAssertEqual(shelf.running, ids[2])
        shelf.want(nil)
        XCTAssertEqual(shelf.running, ids[0], "the page is still open")
        shelf.endPreload(ids[1])
        XCTAssertEqual(shelf.running, ids[0], "another page's track")
        shelf.endPreload(ids[0])
        XCTAssertNil(shelf.running)
    }

    func testATrackBroughtAheadIsTriedOnce() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .later(after: nil))
        let shelf: GuestShelf = makeShelf(fetcher)
        let id: Int64 = shelf.rows(of: try record())[0].id
        shelf.preload(id)
        await eventually("not refused") { shelf.state(of: id) == .refused }
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, ["1.mp3"])
    }

    func testASlowSiteIsSaid() async throws {
        let shelf: GuestShelf = makeShelf(GuestFetcherFake(), late: 0.05)
        let id: Int64 = shelf.rows(of: try record())[0].id
        shelf.want(id)
        await eventually("not late") { shelf.state(of: id) == .arriving(fraction: nil, isLate: true) }
    }

    func testWithTheSourceOffNothingIsAsked() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        let shelf: GuestShelf = makeShelf(fetcher, isAllowed: false)
        let id: Int64 = shelf.rows(of: try record())[0].id
        shelf.want(id)
        XCTAssertEqual(shelf.state(of: id), .refused)
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, [])
    }

    func testWhatTheAnswerMeans() {
        func result(_ status: Int?, isMoved: Bool = false, isTooBig: Bool = false, after: String? = nil) -> GuestFetchResult {
            return GuestSessionFetcher.result(status: status, isTooBig: isTooBig, isMoved: isMoved, retryAfter: after)
        }
        XCTAssertEqual(result(200, isMoved: true), .done)
        XCTAssertEqual(result(200), .later(after: nil), "cut short")
        XCTAssertEqual(result(200, isTooBig: true), .gone)
        XCTAssertEqual(result(404), .gone)
        XCTAssertEqual(result(nil), .later(after: nil))
        XCTAssertEqual(result(503), .later(after: 60))
        XCTAssertEqual(result(429, after: "5"), .later(after: 5))
        XCTAssertEqual(result(500, after: "nan"), .later(after: nil))
    }

    // MARK: The temporary folder

    func testTheFolderStaysWithinItsLimitAndEmptiesOnRequest() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        let shelf: GuestShelf = makeShelf(fetcher, limit: 8)  // two files of 4 bytes
        let ids: [Int64] = shelf.rows(of: try record()).map(\.id)
        for id: Int64 in ids {
            shelf.want(id)
            await eventually("not here") { shelf.state(of: id) == .ready }
            try? await Task.sleep(for: .milliseconds(20))  // a later date for the next one
        }
        await eventually("the oldest did not go") { shelf.state(of: ids[0]) == .absent }
        XCTAssertEqual(shelf.state(of: ids[1]), .ready)
        shelf.want(nil)
        shelf.inUse = { () -> Set<Int64> in [ids[2]] }
        await shelf.empty()
        XCTAssertEqual(shelf.state(of: ids[1]), .absent)
        XCTAssertEqual(shelf.state(of: ids[2]), .ready, "on the disc")
        let bytes: Int64 = await shelf.bytes()
        XCTAssertEqual(bytes, 4)
    }

    func testThePictureOfTheDiscIsStored() throws {
        let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20), format: format)
            .image { (context: UIGraphicsImageRendererContext) in
                UIColor.orange.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            }
        let name: String = GuestFiles.coverName(recordID: "porto", isLarge: false)
        XCTAssertNotEqual(name, GuestFiles.coverName(recordID: "porto", isLarge: true))
        XCTAssertTrue(name.hasPrefix(GuestFiles.coverPrefix))
        XCTAssertTrue(GuestFiles.write(try XCTUnwrap(image.cgImage), name: name, in: root))
        XCTAssertNotNil(UIImage(contentsOfFile: GuestFiles.url(name, in: root).path(percentEncoded: false)))
    }

    func testNoBackupCarriesTheFolder() throws {
        let library: String = try XCTUnwrap(LibraryLayout.current).root.standardizedFileURL.path(percentEncoded: false)
        XCTAssertFalse(GuestFiles.folder.standardizedFileURL.path(percentEncoded: false).hasPrefix(library))
    }

    // MARK: The player waits

    func testThePlayerWaitsForAGuestAndPauseHoldsIt() async throws {
        let shelf: GuestShelf = makeShelf(GuestFetcherFake())
        let player: PlayerModel = PlayerModel(guests: shelf)
        let rows: [TrackRow] = shelf.rows(of: try record())
        player.playGuests(rows, startAt: 0)
        await eventually("not awaited") { player.awaitedGuestID == rows[0].id }
        XCTAssertEqual(player.nowPlaying?.id, rows[0].id, "on the disc at once")
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(player.wantsSound)
        XCTAssertFalse(player.acceptsHand)
        XCTAssertNil(player.libraryTrackID)
        XCTAssertEqual(shelf.demand.wanted, rows[0].id)

        player.toggle()
        XCTAssertFalse(player.wantsSound)
        XCTAssertEqual(player.awaitedGuestID, rows[0].id)
        XCTAssertNil(shelf.demand.wanted)
        XCTAssertEqual(shelf.running, rows[0].id, "a paused track still arrives")

        player.toggle()
        XCTAssertTrue(player.wantsSound)
        await eventually("not wanted again") { shelf.demand.wanted == rows[0].id }

        player.next()
        await eventually("the next one is not awaited") { player.awaitedGuestID == rows[1].id }
        XCTAssertTrue(player.wantsSound)
        XCTAssertEqual(shelf.running, rows[1].id)
        player.pause()
    }

    /// Slice 9.1 (ADR 0056). A guest plays, so that no file reaches the engine.
    func testDeletedTracksLeaveTheQueueAndTheRestGoesOn() async throws {
        let shelf: GuestShelf = makeShelf(GuestFetcherFake())
        let player: PlayerModel = PlayerModel(guests: shelf)
        let rows: [TrackRow] = shelf.rows(of: try record())
        player.playGuests(rows, startAt: 0)
        await eventually("not awaited") { player.awaitedGuestID == rows[0].id }
        let own: [TrackRow] = [5, 6].map { (id: Int64) -> TrackRow in
            TrackRow(id: id, title: "Brano", artist: nil, sortKey: "brano")
        }
        player.addToQueue(own + [own[0]])
        XCTAssertEqual(player.queue.entries.count, rows.count + 3)
        player.tracksDeleted([5, 77])
        XCTAssertEqual(
            player.queue.entries.map { (entry: QueueEntry) -> Int64 in entry.trackID },
            rows.map { (row: TrackRow) -> Int64 in row.id } + [6])
        XCTAssertEqual(player.nowPlaying?.id, rows[0].id)
        XCTAssertTrue(player.wantsSound)
        player.pause()
    }

    func testAGuestTheSiteNoLongerHasIsSkipped() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .gone)
        let shelf: GuestShelf = makeShelf(fetcher)
        let player: PlayerModel = PlayerModel(guests: shelf)
        let rows: [TrackRow] = shelf.rows(of: try record())
        player.playGuests(rows, startAt: 0)
        await eventually("not skipped") { player.awaitedGuestID == rows[1].id }
        XCTAssertTrue(player.wantsSound)
        player.pause()
    }

    func testARefusedTrackShowsPlayAndPlayAsksAgain() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .later(after: nil))
        let shelf: GuestShelf = makeShelf(fetcher)
        let player: PlayerModel = PlayerModel(guests: shelf)
        let rows: [TrackRow] = shelf.rows(of: try record())
        player.playGuests(rows, startAt: 0)
        await eventually("not refused") { shelf.state(of: rows[0].id) == .refused }
        XCTAssertEqual(player.awaitedGuestID, rows[0].id)
        XCTAssertFalse(player.wantsSound, "the button shows play")
        XCTAssertNil(shelf.demand.wanted, "a refused track does not hold back the others")
        await fetcher.answer("1.mp3", nil)
        shelf.preload(rows[0].id)
        XCTAssertEqual(shelf.running, rows[0].id, "its page is open again")
        XCTAssertFalse(player.wantsSound, "it comes, but only a tap starts it")
        player.retryGuest(rows[0].id)
        XCTAssertTrue(player.wantsSound)
        player.toggle()
        player.toggle()
        XCTAssertTrue(player.wantsSound)
        await eventually("not asked again") { shelf.running == rows[0].id }
        player.pause()
    }

    func testARecordStartsFromTheFirstTrackTheSiteStillHas() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .gone)
        let shelf: GuestShelf = makeShelf(fetcher)
        let player: PlayerModel = PlayerModel(guests: shelf)
        let rows: [TrackRow] = shelf.rows(of: try record())
        shelf.preload(rows[0].id)
        await eventually("not gone") { shelf.isGone(rows[0].id) }
        player.playGuests(rows, startAt: 0)
        await eventually("not awaited") { player.awaitedGuestID == rows[1].id }
        player.pause()
    }

    /// ADR 0053 #9: the record is added while it plays.
    func testAQueueOfGuestsGoesOnFromTheLibrary() async throws {
        let shelf: GuestShelf = makeShelf(GuestFetcherFake())
        let player: PlayerModel = PlayerModel(guests: shelf)
        let rows: [TrackRow] = shelf.rows(of: try record())
        player.playGuests(rows, startAt: 0)
        await eventually("not awaited") { player.awaitedGuestID == rows[0].id }

        let layout: LibraryLayout = try XCTUnwrap(LibraryLayout.current)
        try layout.prepareDirectories()
        let hash: String = String(repeating: "0", count: 56) + "8a53beef"
        let audio: URL = layout.audioURL(contentHash: hash, fileExtension: "mp3")
        try Data([0]).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }
        func own(_ id: Int64, hash: String) -> TrackRow {
            return TrackRow(id: id, title: "Brano", artist: nil, sortKey: "", contentHash: hash, fileExtension: "mp3")
        }
        let missing: String = String(repeating: "0", count: 56) + "8a53dead"
        shelf.onOwned?([
            rows[0].id: own(900_001, hash: hash), rows[2].id: own(900_003, hash: missing),
        ])
        XCTAssertEqual(player.queue.entries.map(\.trackID), rows.map(\.id), "on the disc, unknown, without its file")
        player.next()
        XCTAssertEqual(player.queue.entries.map(\.trackID), [900_001, rows[1].id, rows[2].id], "off the disc")
        shelf.onOwned?([rows[2].id: own(900_003, hash: hash)])
        XCTAssertEqual(player.queue.entries.map(\.trackID), [900_001, rows[1].id, 900_003])
        await eventually("the second is not awaited") { player.awaitedGuestID == rows[1].id }
        player.pause()
    }

    // MARK: No trace

    func testAGuestLeavesNoTrace() async throws {
        let shelf: GuestShelf = makeShelf(GuestFetcherFake())
        let row: TrackRow = shelf.rows(of: try record())[0]

        let log: WriteLog = WriteLog()
        let ratings: TrackRatings = TrackRatings(writer: { (_: Int64, _: Int) in await log.add() })
        ratings.toggleLike(row.id)
        ratings.toggleDislike(row.id)
        await ratings.settle()
        XCTAssertFalse(ratings.isLiked(row.id) || ratings.isDisliked(row.id))
        let writes: Int = await log.count
        XCTAssertEqual(writes, 0, "likes")

        let picker: PlaylistPicker = PlaylistPicker()
        picker.open([row.id])
        XCTAssertNil(picker.request, "playlists")
        picker.open([row.id, 4])
        XCTAssertEqual(picker.request?.trackIDs, [4])

        let lyrics: LyricsModel = LyricsModel()
        await lyrics.show(row, next: nil)
        guard case .guest = lyrics.content else { return XCTFail("lyrics") }

        let listens: Int? = await PatinaSource.listens(of: row.id)
        XCTAssertEqual(listens, 0, "wear of the disc")
        let gains: [Int64: Float] = await LoudnessCoordinator.shared.gains(for: [row.id])
        XCTAssertTrue(gains.isEmpty, "even volume")

        var queue: PlaybackQueue = PlaybackQueue()
        queue.replace(with: [PlayerModel.queueTrack(row)], startAt: 0)
        XCTAssertTrue(queue.hasGuests, "a queue that is not stored")
        let recorder: ListenRecorder = ListenRecorder()
        recorder.follow(queue.current, duration: 200)
        XCTAssertNil(recorder.countedTrackID, "listens")
    }
}

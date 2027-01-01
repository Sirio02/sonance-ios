import Foundation
import SonanceCore
import SonanceFixtures
import XCTest
@testable import Sonance

/// What the keeper asked of the library, without a library.
@MainActor
private final class LibraryFake {
    var owned: [String: TrackRow] = [:]
    var imports: [[Int]] = []
    /// false: the import stops half way and leaves the folder.
    var finishes: Bool = true
    var hasPicture: Bool = true
    /// Places whose file is not good.
    var refuses: Set<Int> = []
    /// The user stops the import: the folder goes, nothing was judged.
    var isStopped: Bool = false
    /// The site does not answer about the cover until this is false.
    var isPictureSlow: Bool = false
    private(set) var pictureAsks: Int = 0

    private func picture() async -> Bool {
        pictureAsks += 1
        while isPictureSlow && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        return hasPicture && !Task.isCancelled
    }

    var library: DiscoverLibrary {
        return DiscoverLibrary(
            owned: { (_: DiscoverRecord) async -> [String: TrackRow]? in self.owned },
            savePicture: { (_: DiscoverRecord, _: URL) async -> Bool in await self.picture() },
            importRecord: { (kept: KeptRecord, folder: URL) async -> Set<Int> in
                self.imports.append(kept.places.filter { (place: Int) -> Bool in kept.hasTrack(place, in: folder) })
                guard self.finishes else { return [] }
                if self.isStopped {
                    try? FileManager.default.removeItem(at: folder)
                    return []
                }
                for place: Int in kept.places where !self.refuses.contains(place) {
                    self.owned[kept.record.tracks[place].fileName] = TrackRow(
                        id: Int64(place + 1), title: "", artist: nil, sortKey: "")
                }
                try? FileManager.default.removeItem(at: folder)
                return self.refuses
            })
    }
}

/// Slice 8.3 (ADR 0053): a record is downloaded whole, survives a relaunch, and enters the library once. Names are invented.
@MainActor
final class DiscoverKeeperTests: XCTestCase {
    private var base: URL = URL.temporaryDirectory
    private var root: URL { return base.appending(path: "library/Discover", directoryHint: .isDirectory) }
    private var isMetered: Bool = false
    private var free: Int64? = nil
    private var isFreeSlow: Bool = false
    private var freeAsks: Int = 0
    private var isInFront: Bool = false
    private var isAllowed: Bool = true
    /// The one of the last keeper made.
    private var shelf: GuestShelf? = nil

    override func setUp() async throws {
        base = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func record(_ id: String = "porto", tracks: Int = 3, ext: String = "mp3") throws -> DiscoverRecord {
        let license: CreativeCommonsLicense = try XCTUnwrap(
            CreativeCommonsLicense(url: "https://creativecommons.org/licenses/by/4.0/"))
        return DiscoverRecord(
            summary: DiscoverSummary(id: id, title: "Porto", artist: "Marea Alta", year: 2012, license: license),
            tracks: (1...tracks).map { (number: Int) -> DiscoverTrack in
                DiscoverTrack(
                    fileName: "\(number).\(ext)", title: "Brano \(number)", artist: number == 3 ? "Ospite" : "Marea Alta",
                    number: number, seconds: 200, bytes: 4)
            },
            coverFileName: nil)
    }

    private func makeKeeper(_ fetcher: GuestFetcherFake, _ fake: LibraryFake, cache: String = "cache") -> DiscoverKeeper {
        let shelf: GuestShelf = GuestShelf(
            fetcher: fetcher, root: base.appending(path: cache, directoryHint: .isDirectory), lateSeconds: 60, limit: 1_000,
            isAllowed: { () -> Bool in true }, waitToRetry: { (_: Int) async -> Bool in !Task.isCancelled })
        self.shelf = shelf
        return DiscoverKeeper(
            shelf: shelf, root: root, library: fake.library, isMetered: { () -> Bool in self.isMetered },
            isAllowed: { () -> Bool in self.isAllowed }, freeBytes: { (_: URL) async -> Int64? in await self.readFree() },
            isInFront: { () -> Bool in self.isInFront })
    }

    private func readFree() async -> Int64? {
        freeAsks += 1
        while isFreeSlow { try? await Task.sleep(for: .milliseconds(5)) }
        return free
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

    private func folders() -> [String] {
        return (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
    }

    // MARK: - Downloads

    func testARecordComesWholeAndLeavesNoFolder() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        let fake: LibraryFake = LibraryFake()
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        let porto: DiscoverRecord = try record()
        var told: [Int64: TrackRow] = [:]
        shelf?.onOwned = { (rows: [Int64: TrackRow]) in told = rows }
        keeper.add(porto, allowsMetered: false)
        keeper.add(porto, allowsMetered: false)
        XCTAssertEqual(keeper.jobs.count, 1, "a second tap adds nothing")
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports, [[0, 1, 2]])
        XCTAssertEqual(folders(), [])
        XCTAssertEqual(keeper.missingPlaces(of: porto), [])
        let guests: [Int64] = try XCTUnwrap(shelf).rows(of: porto).map(\.id)
        XCTAssertEqual(guests.map { (id: Int64) -> Int64? in told[id]?.id }, [1, 2, 3], "the player is told")
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, ["1.mp3", "2.mp3", "3.mp3"])
        keeper.add(porto, allowsMetered: false)
        XCTAssertTrue(keeper.jobs.isEmpty, "it is all in the library")
    }

    func testOnlyTheMissingTracksAreBrought() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("2.mp3", .done)
        await fetcher.answer("3.mp3", .gone)
        let fake: LibraryFake = LibraryFake()
        fake.owned = ["1.mp3": TrackRow(id: 1, title: "", artist: nil, sortKey: "")]
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        let porto: DiscoverRecord = try record()
        await keeper.refresh(porto)
        XCTAssertEqual(keeper.missingPlaces(of: porto), [1, 2])
        keeper.add(porto, allowsMetered: false)
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports, [[1]], "the site no longer has the third")
    }

    func testARelaunchGoesOnFromTheFirstMissingTrack() async throws {
        let first: GuestFetcherFake = GuestFetcherFake()
        await first.answer("1.mp3", .done)
        let fake: LibraryFake = LibraryFake()
        let before: DiscoverKeeper = makeKeeper(first, fake)
        before.add(try record(), allowsMetered: false)
        await eventually("the first track is not here") { before.jobs.first?.arrived == [0] }

        let second: GuestFetcherFake = GuestFetcherFake()
        await second.answer("2.mp3", .done)
        await second.answer("3.mp3", .done)
        // The system emptied the temporary folder meanwhile.
        let after: DiscoverKeeper = makeKeeper(second, fake, cache: "other")
        await after.start()
        await eventually("not added") { after.jobs.isEmpty && fake.imports.count == 1 }
        let asked: [String] = await second.asked
        XCTAssertEqual(asked, ["2.mp3", "3.mp3"])
        XCTAssertEqual(fake.imports, [[0, 1, 2]])
        before.cancel("porto")
    }

    func testCancelLeavesNothing() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .done)
        let fake: LibraryFake = LibraryFake()
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        keeper.add(try record(), allowsMetered: false)
        await eventually("the first track is not here") { keeper.jobs.first?.arrived == [0] }
        keeper.cancel("porto")
        XCTAssertTrue(keeper.jobs.isEmpty)
        XCTAssertEqual(folders(), [])
        XCTAssertEqual(fake.imports, [])
    }

    func testANewAttemptHasAFolderOfItsOwn() async throws {
        let keeper: DiscoverKeeper = makeKeeper(GuestFetcherFake(), LibraryFake())
        keeper.add(try record(), allowsMetered: false)
        let first: [String] = folders()
        XCTAssertEqual(first.count, 1)
        keeper.cancel("porto")
        keeper.add(try record(), allowsMetered: false)
        XCTAssertEqual(folders().count, 1)
        XCTAssertNotEqual(folders(), first)
        keeper.cancel("porto")
    }

    func testTwoFoldersOfOneRecordMakeOneImport() async throws {
        let porto: DiscoverRecord = try record(ext: "wav")
        _ = try fill(porto, places: [0, 1, 2])
        _ = try fill(porto, places: [0, 1, 2])
        XCTAssertEqual(folders().count, 2)
        let fake: LibraryFake = LibraryFake()
        let keeper: DiscoverKeeper = makeKeeper(GuestFetcherFake(), fake)
        await keeper.start()
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports, [[0, 1, 2]])
        XCTAssertEqual(folders(), [])
    }

    func testTheCoverIsAskedOnceAndTheRecordCanBeGivenUpMeanwhile() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        let fake: LibraryFake = LibraryFake()
        fake.isPictureSlow = true
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        keeper.add(try record(), allowsMetered: false)
        await eventually("it does not wait for the cover") { keeper.jobs.first?.phase == .picture }
        keeper.step()
        XCTAssertEqual(fake.pictureAsks, 1)
        keeper.cancel("porto")
        XCTAssertTrue(keeper.jobs.isEmpty)
        fake.isPictureSlow = false
        keeper.add(try record(), allowsMetered: false)
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports, [[0, 1, 2]], "only the second attempt")
        XCTAssertEqual(fake.pictureAsks, 2)
        XCTAssertEqual(folders(), [])
    }

    func testWithoutWiFiItWaitsForAYes() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        let fake: LibraryFake = LibraryFake()
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        keeper.add(try record(), allowsMetered: false)
        await eventually("not downloading") { keeper.jobs.first?.phase == .downloading }
        isMetered = true
        keeper.step()
        XCTAssertEqual(keeper.jobs.first?.phase, .waitingForWiFi)
        isMetered = false
        keeper.step()
        await eventually("Wi-Fi is back") { keeper.jobs.first?.phase == .downloading }
        isMetered = true
        keeper.step()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        keeper.allowMetered("porto")
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports.count, 1)
    }

    func testARefusalWaitsForATap() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .later(after: nil))
        let fake: LibraryFake = LibraryFake()
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        keeper.add(try record(tracks: 1), allowsMetered: false)
        await eventually("not refused") { keeper.jobs.first?.phase == .refused }
        await fetcher.answer("1.mp3", .done)
        keeper.retry("porto")
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports, [[0]])
    }

    func testAFullPhoneIsSaidBeforeAnythingIsAsked() async throws {
        free = 1_000
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        let keeper: DiscoverKeeper = makeKeeper(fetcher, LibraryFake())
        keeper.add(try record(), allowsMetered: false)
        await eventually("not said at once") { keeper.jobs.first?.phase == .noSpace }
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, [])
        // Three tracks of 4 bytes, two of them here: room for the import too.
        free = DiscoverKeeper.spareBytes + 24
        await fetcher.answer("1.mp3", .done)
        keeper.retry("porto")
        await eventually("not here") { keeper.jobs.first?.arrived == [0] }
        XCTAssertEqual(keeper.jobs.first?.phase, .downloading)
        free = DiscoverKeeper.spareBytes + 15
        await fetcher.answer("2.mp3", .done)
        await eventually("not said") { keeper.jobs.first?.phase == .noSpace }
        keeper.cancel("porto")
    }

    func testTheFreeSpaceIsReadOnceForEachStep() async throws {
        isFreeSlow = true
        let keeper: DiscoverKeeper = makeKeeper(GuestFetcherFake(), LibraryFake())
        keeper.add(try record(), allowsMetered: false)
        keeper.add(try record("faro"), allowsMetered: false)
        keeper.step()
        await eventually("not asked") { self.freeAsks > 0 }
        XCTAssertEqual(freeAsks, 1, "one reading at a time")
        XCTAssertEqual(keeper.jobs.map(\.phase), [.waiting, .waiting], "nothing starts before the answer")
        // Given up during the reading: the answer serves the next record.
        keeper.cancel("porto")
        isFreeSlow = false
        await eventually("not going on") { keeper.jobs.first?.phase == .downloading }
        XCTAssertEqual(keeper.jobs.map(\.id), ["faro"])
        keeper.cancel("faro")
    }

    /// F8 of the review of 8.3: the same bytes were handed in again at every tap.
    func testARefusedFileIsDownloadedOnceMoreThenLeftOut() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        let fake: LibraryFake = LibraryFake()
        fake.refuses = [1]
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        let porto: DiscoverRecord = try record()
        keeper.add(porto, allowsMetered: false)
        await eventually("not ended") { keeper.jobs.isEmpty }
        XCTAssertEqual(keeper.missingPlaces(of: porto), [1], "it can be asked for once more")
        await fetcher.answer("2.mp3", .done)
        keeper.add(porto, allowsMetered: false)
        await eventually("not ended again") { keeper.jobs.isEmpty }
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, ["1.mp3", "2.mp3", "3.mp3", "2.mp3"], "a new download, not the same file")
        XCTAssertEqual(fake.imports, [[0, 1, 2], [1]])
        XCTAssertEqual(keeper.missingPlaces(of: porto), [])
    }

    /// Two stops made the record impossible to add (review of 9.0).
    func testAStoppedImportIsNotARefusal() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        let fake: LibraryFake = LibraryFake()
        fake.isStopped = true
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        let porto: DiscoverRecord = try record()
        for _: Int in 1...3 {
            keeper.add(porto, allowsMetered: false)
            await eventually("not ended") { keeper.jobs.isEmpty }
        }
        XCTAssertEqual(keeper.missingPlaces(of: porto), [0, 1, 2])
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, ["1.mp3", "2.mp3", "3.mp3"], "good files stay for the next try")
    }

    /// While it is on the disc the file stays, so another try proves nothing about a new download.
    func testARefusedFileInUseStaysAndDoesNotCount() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        for number: Int in 1...3 { await fetcher.answer("\(number).mp3", .done) }
        let fake: LibraryFake = LibraryFake()
        fake.refuses = [1]
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        let porto: DiscoverRecord = try record()
        let playing: Int64 = try XCTUnwrap(shelf).rows(of: porto)[1].id
        shelf?.inUse = { () -> Set<Int64> in [playing] }
        for _: Int in 1...3 {
            keeper.add(porto, allowsMetered: false)
            await eventually("not ended") { keeper.jobs.isEmpty }
        }
        XCTAssertEqual(keeper.missingPlaces(of: porto), [1], "it can still be asked for")
        let asked: [String] = await fetcher.asked
        XCTAssertEqual(asked, ["1.mp3", "2.mp3", "3.mp3"])
    }

    func testARecordThatWaitsSurvivesARelaunch() async throws {
        isMetered = true
        let before: DiscoverKeeper = makeKeeper(GuestFetcherFake(), LibraryFake())
        before.add(try record(), allowsMetered: false)
        before.add(try record("faro"), allowsMetered: false)
        XCTAssertEqual(before.jobs.map(\.phase), [.waitingForWiFi, .waitingForWiFi])
        let after: DiscoverKeeper = makeKeeper(GuestFetcherFake(), LibraryFake(), cache: "other")
        await after.start()
        XCTAssertEqual(Set(after.jobs.map(\.id)), ["porto", "faro"])
    }

    func testTheCoverIsWaitedForOnce() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .done)
        let fake: LibraryFake = LibraryFake()
        fake.hasPicture = false
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        keeper.add(try record(tracks: 1), allowsMetered: false)
        await eventually("not held") { keeper.jobs.first?.phase == .refused }
        XCTAssertEqual(fake.imports, [])
        keeper.retry("porto")
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports, [[0]])
    }

    func testTheSourceSwitchedOffAndOnGoesOn() async throws {
        let keeper: DiscoverKeeper = makeKeeper(GuestFetcherFake(), LibraryFake())
        await keeper.start()
        keeper.add(try record(), allowsMetered: false)
        isAllowed = false
        UserDefaults.standard.set(true, forKey: "keeper.tests")
        await eventually("still downloading") { keeper.jobs.first?.phase == .waiting }
        isAllowed = true
        UserDefaults.standard.removeObject(forKey: "keeper.tests")
        await eventually("not going on") { keeper.jobs.first?.phase == .downloading }
        keeper.cancel("porto")
    }

    func testAnImportCutShortIsAskedAgainAtOnceInFront() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .done)
        let fake: LibraryFake = LibraryFake()
        fake.finishes = false
        isInFront = true
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        keeper.add(try record(tracks: 1), allowsMetered: false)
        await eventually("not suspended") { keeper.jobs.first?.phase == .suspended }
        XCTAssertEqual(fake.imports.count, 2)
        keeper.cancel("porto")
        XCTAssertEqual(folders(), [])
    }

    func testAnImportCutShortGoesOnWhenTheAppIsBack() async throws {
        let fetcher: GuestFetcherFake = GuestFetcherFake()
        await fetcher.answer("1.mp3", .done)
        let fake: LibraryFake = LibraryFake()
        fake.finishes = false
        let keeper: DiscoverKeeper = makeKeeper(fetcher, fake)
        await keeper.start()
        keeper.add(try record(tracks: 1), allowsMetered: false)
        await eventually("not suspended") { keeper.jobs.first?.phase == .suspended }
        fake.finishes = true
        keeper.sceneDidBecomeActive()
        await eventually("not added") { keeper.jobs.isEmpty }
        XCTAssertEqual(fake.imports.count, 2)
    }

    // MARK: - Into the library

    private func fill(_ record: DiscoverRecord, places: [Int], salt: Int = 0) throws -> URL {
        let folder: URL = root.appending(
            path: KeptRecord.newFolderName(recordID: record.summary.id), directoryHint: .isDirectory)
        let kept: KeptRecord = KeptRecord(record: record, places: places, allowsMetered: false)
        try kept.write(to: folder)
        for place: Int in places {
            var tags = FixtureTags.wavInfo
            tags.title = "Etichetta sbagliata"
            let channels: [[Int16]] = FixtureSignal.channels(sampleCount: 22_050 + place + salt, channelCount: 2)
            let bytes: [UInt8] = try XCTUnwrap(WAVWriter.build(channels: channels, info: tags))
            try Data(bytes).write(to: kept.trackURL(place, in: folder))
        }
        return folder
    }

    private func makeImporter() throws -> Importer {
        return try Importer.standalone(
            root: base.appending(path: "library", directoryHint: .isDirectory),
            documentsRoot: base.appending(path: "documents", directoryHint: .isDirectory), documentsMinimumAge: 0)
    }

    func testTheRecordsWordsWinOverTheTagsAndTwoImportsMakeNoDoubles() async throws {
        let importer: Importer = try makeImporter()
        let porto: DiscoverRecord = try record(ext: "wav")
        for _ in 0..<2 {
            let folder: URL = try fill(porto, places: [0, 1, 2])
            _ = await importer.importRecord(folder: folder)
            XCTAssertEqual(folders(), [], "the folder is still there")
        }
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.map(\.title).sorted(), ["Brano 1", "Brano 2", "Brano 3"])
        XCTAssertEqual(Set(tracks.map(\.albumTitle)), ["Porto"])
        XCTAssertEqual(tracks.first { (track: ImportedTrackInfo) -> Bool in track.title == "Brano 3" }?.artists, ["Ospite"])
        let albums: [ImportedAlbumInfo] = await importer.libraryAlbums()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.albumArtist, "Marea Alta")
        let origins: [String: String] = await importer.libraryOrigins()
        XCTAssertEqual(origins["Brano 1"], "porto|1.wav|Marea Alta|\(porto.summary.license.url)")
        XCTAssertEqual(origins.count, 3)
    }

    /// With the real importer: the keeper's fake cannot tell what the import calls a file (review of 9.1).
    func testAFileThatIsNoGoodIsNamedByItsPlace() async throws {
        let importer: Importer = try makeImporter()
        let porto: DiscoverRecord = try record(ext: "wav")
        let folder: URL = try fill(porto, places: [0, 1, 2])
        let kept: KeptRecord = try XCTUnwrap(KeptRecord.read(from: folder))
        try Data("not audio at all".utf8).write(to: kept.trackURL(1, in: folder))
        let result: ImportEnqueueResult = await importer.importRecord(folder: folder)
        XCTAssertEqual(result.refusedPaths.compactMap(kept.place(ofImportPath:)), [1])
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.map(\.title).sorted(), ["Brano 1", "Brano 3"])
    }

    func testAFileTheLibraryHadKeepsItsNameAndLearnsItsOrigin() async throws {
        let importer: Importer = try makeImporter()
        let porto: DiscoverRecord = try record(tracks: 1, ext: "wav")
        let folder: URL = try fill(porto, places: [0])
        let own: URL = base.appending(path: "own.wav", directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: folder.appending(path: "0.wav", directoryHint: .notDirectory), to: own)
        _ = await importer.importFiles([own])
        await importer.waitUntilIdle()
        _ = await importer.importRecord(folder: folder)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.map(\.title), ["Etichetta sbagliata"])
        let origins: [String: String] = await importer.libraryOrigins()
        XCTAssertEqual(origins.count, 1)
    }

    /// The import stopped on an error, the user gave the record up, the app came back in front.
    func testARecordGivenUpAfterAFailedImportFillsNoInbox() async throws {
        let importer: Importer = try makeImporter()
        let folder: URL = try fill(try record(ext: "wav"), places: [0, 1, 2])
        // A file where `Staging/` should be: the storage is not ready, the batch stays queued.
        let staging: URL = base.appending(path: "library/Staging", directoryHint: .notDirectory)
        try FileManager.default.removeItem(at: staging)
        try Data([0]).write(to: staging)
        _ = await importer.importRecord(folder: folder)
        XCTAssertTrue(KeptRecord.exists(in: folder), "the folder waits for another try")
        let queued: Int = try await importer.store.unfinishedImportBatches().count
        XCTAssertEqual(queued, 1)

        try FileManager.default.removeItem(at: staging)
        try FileManager.default.removeItem(at: folder)
        await importer.enteredBackground()
        await importer.resumeUnfinished()
        await importer.waitUntilIdle()
        let left: Int = try await importer.store.unfinishedImportBatches().count
        XCTAssertEqual(left, 0)
        let failed: Int = await importer.failedInboxCount()
        XCTAssertEqual(failed, 0)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertTrue(tracks.isEmpty)
    }

    func testAFolderThatIsGoneFillsNoInbox() async throws {
        let importer: Importer = try makeImporter()
        let folder: URL = base.appending(path: "nowhere", directoryHint: .isDirectory)
        let result: ImportEnqueueResult = await importer.importRecord(folder: folder)
        XCTAssertTrue(result.listingFailed)
        let failed: Int = await importer.failedInboxCount()
        XCTAssertEqual(failed, 0)
        XCTAssertNil(DiscoverImportSource.resume(bookmark: Data("../porto".utf8), root: root))
        XCTAssertNil(DiscoverImportSource.resume(bookmark: Data("abc123".utf8), root: root))
    }
}

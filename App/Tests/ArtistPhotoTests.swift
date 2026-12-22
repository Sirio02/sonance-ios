import Foundation
import SonanceCore
import SonanceData
import XCTest
@testable import Sonance

/// The files of the artists' photos (slice 6.2).
final class ArtistPhotoTests: XCTestCase {
    func testOnlyOldFilesNobodyPointsAtArePruned() throws {
        let root: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout: LibraryLayout = LibraryLayout(root: root)
        layout.prepareArtistsDirectory()
        for name: String in ["artist-kept.jpg", "artist-old.jpg"] {
            try Data([1]).write(to: layout.artistImageURL(fileName: name))
        }
        XCTAssertEqual(layout.pruneArtistImages(keeping: ["artist-kept.jpg"]), 0, "just written: its row may be on the way")
        let later: Date = Date().addingTimeInterval(7_200)
        XCTAssertEqual(layout.pruneArtistImages(keeping: ["artist-kept.jpg"], now: later), 1)
        let left: [String] = try FileManager.default.contentsOfDirectory(
            atPath: layout.artistsDirectory.path(percentEncoded: false))
        XCTAssertEqual(left, ["artist-kept.jpg"])
    }

    /// An album opened in airplane mode must fill itself in when the network comes back.
    @MainActor
    func testAWaitEndsWhenTheNetworkComesBack() async {
        let network: Connectivity = Connectivity(monitoring: false)
        network.isOnline = false
        let waiting: Task<Bool, Never> = Task { await network.waitToRetry(attempt: 3, tick: 0.01) }
        try? await Task.sleep(for: .seconds(0.1))
        network.isOnline = true
        let started: ContinuousClock.Instant = ContinuousClock.now
        let retries: Bool = await waiting.value
        XCTAssertTrue(retries)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5), "not the whole minute of the fourth try")
        network.isOnline = false
        let closed: Task<Bool, Never> = Task { await network.waitToRetry(attempt: 0, tick: 0.01) }
        closed.cancel()
        let stopped: Bool = await closed.value
        XCTAssertFalse(stopped, "the page was closed")
    }

    func testWhatAStoredAnswerMeans() {
        let photo: ArtistImageRecord = ArtistImageRecord(artistMBID: "a", fileName: "artist-a.jpg", askedAt: 1)
        XCTAssertEqual(ArtistCatalog.answer(photo, fileExists: false), .found(fileExists: false))
        XCTAssertEqual(ArtistCatalog.answer(ArtistImageRecord(artistMBID: "a", askedAt: 1), fileExists: false), .noImage)
        XCTAssertEqual(ArtistCatalog.answer(ArtistImageRecord(artistMBID: nil, askedAt: 1), fileExists: false), .unidentified)
    }

    func testThePhotoSwitchNeedsMusicBrainz() throws {
        let suite: String = "artist-photo-\(UUID().uuidString)"
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(RecognitionSettings.current(defaults).useArtistImages)
        defaults.set(false, forKey: RecognitionSettings.musicBrainzKey)
        XCTAssertFalse(RecognitionSettings.current(defaults).useArtistImages)
        defaults.set(true, forKey: RecognitionSettings.musicBrainzKey)
        defaults.set(false, forKey: RecognitionSettings.wikimediaKey)
        XCTAssertFalse(RecognitionSettings.current(defaults).useArtistImages)
    }
}

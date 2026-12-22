import Foundation
import SonanceCore
import SonanceData
import UIKit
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

    /// A photo chosen while the launch clean-up runs is not in its list yet.
    func testAPhotoJustChosenIsNotPrunedWithTheCovers() throws {
        let root: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout: LibraryLayout = LibraryLayout(root: root)
        layout.prepareCoversDirectory()
        try Data([1]).write(to: layout.coverURL(fileName: "own-artist-1-2.jpg"))
        XCTAssertEqual(layout.pruneCovers(keeping: []), 0)
        XCTAssertEqual(layout.pruneCovers(keeping: [], now: Date().addingTimeInterval(7_200)), 1)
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

    /// The framed part is what is saved: the left half of the picture is red, the right half blue.
    func testTheFramedSquareIsWhatIsSaved() throws {
        let context: CGContext = try XCTUnwrap(CGContext(
            data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        let image: UIImage = UIImage(cgImage: try XCTUnwrap(context.makeImage()))
        let crop: PhotoCrop = try XCTUnwrap(PhotoCrop(width: 400, height: 200))
        for (x, isRed): (Double, Bool) in [(0.5, true), (-0.5, false)] {
            let data: Data = try XCTUnwrap(ArtistPhotoFile.jpeg(image, square: crop.square(x: x, y: 0, zoom: 1)))
            let saved: RGBAImage = try XCTUnwrap(ImportCover.thumbnail(from: [UInt8](data), side: 16))
            XCTAssertEqual(saved.width, saved.height)
            let middle: Int = (8 * saved.width + 8) * 4
            XCTAssertEqual(saved.pixels[middle] > 200, isRed)
            XCTAssertEqual(saved.pixels[middle + 2] > 200, !isRed)
        }
    }

    func testAPictureIsFoundInItsFolder() {
        let layout: LibraryLayout = LibraryLayout(root: URL(filePath: "/library", directoryHint: .isDirectory))
        XCTAssertEqual(layout.pictureURL(fileName: "artist-a.jpg"), layout.artistImageURL(fileName: "artist-a.jpg"))
        let own: String = ArtistCatalog.ownPrefix + "1-2.jpg"
        XCTAssertEqual(layout.pictureURL(fileName: own), layout.coverURL(fileName: own))
        XCTAssertTrue(BackupValidator.isSafeFileName(own), "the backup would leave it out")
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

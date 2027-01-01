import XCTest

@testable import SonanceData

final class StorageTests: XCTestCase {
    func testClearingTheCacheKeepsTheLibrary() async throws {
        let folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store: LibraryStore = try LibraryStore(databaseURL: folder.appendingPathComponent("library.sqlite"))
        let hash: String = String(repeating: "a", count: 64)
        let track: TrackRecord = try await store.insertTrack(
            NewTrack(contentHash: hash, fileExtension: "m4a", byteSize: 10, title: "Uno", durationMs: 1000))
        for index: Int in 0..<50 {
            try await store.storeResponse(
                provider: "test", requestKey: "k\(index)", status: .hit, body: Data(repeating: 7, count: 4_000),
                now: 0, ttlMs: 1_000)
        }
        let before: Int = try await store.metadataCacheCount()
        XCTAssertEqual(before, 50)
        let removed: Int = try await store.clearMetadataCache()
        XCTAssertEqual(removed, 50)
        let after: Int = try await store.metadataCacheCount()
        XCTAssertEqual(after, 0)
        // The database was rebuilt: the track and its search row are still there, with the same ID.
        let kept: TrackRecord? = try await store.track(id: track.id)
        XCTAssertEqual(kept?.title, "Uno")
        let names: Set<String> = try await store.audioFileNames()
        XCTAssertEqual(names, [hash + ".m4a"])
        let isKnown: Bool = try await store.hasAudioFile(named: hash + ".m4a")
        XCTAssertTrue(isKnown)
        let isUnknown: Bool = try await store.hasAudioFile(named: String(repeating: "b", count: 64) + ".m4a")
        XCTAssertFalse(isUnknown)
    }
}

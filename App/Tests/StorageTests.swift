import XCTest

@testable import Sonance

final class StorageTests: XCTestCase {
    private let known: String = String(repeating: "a", count: 64) + ".m4a"
    private let unknown: String = String(repeating: "b", count: 64) + ".mp3"

    func testOnlyOldFilesOfOursWithoutATrackAreOrphans() {
        let now: Date = Date(timeIntervalSince1970: 1_000_000)
        let old: Date = now.addingTimeInterval(-7_200)
        func isOrphan(_ name: String, _ changed: Date) -> Bool {
            return LibraryStorage.isOrphan(name: name, changed: changed, inUse: [known], now: now)
        }
        XCTAssertTrue(isOrphan(unknown, old))
        XCTAssertFalse(isOrphan(known, old), "in the library")
        XCTAssertFalse(isOrphan(unknown, now.addingTimeInterval(-60)), "its track may be on the way")
        XCTAssertFalse(isOrphan("note.txt", old), "not a name of ours")
        XCTAssertFalse(isOrphan(String(repeating: "z", count: 64) + ".mp3", old), "not a hash")
        XCTAssertFalse(isOrphan(unknown + ".part", old))
    }

    func testTheFilesOfDeletedTracksGoUnlessSomebodyTakesThemBack() async throws {
        let root: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout: LibraryLayout = LibraryLayout(root: root)
        try layout.prepareDirectories()
        let usedAgain: String = String(repeating: "c", count: 64) + ".flac"
        let touched: String = String(repeating: "d", count: 64) + ".mp3"
        let other: String = String(repeating: "e", count: 64) + ".mp3"
        let start: Date = Date()
        for name: String in [known, unknown, usedAgain, touched, other] {
            let url: URL = layout.audioDirectory.appending(path: name)
            try Data([1]).write(to: url)
            // `touched`: an import has found it here since. The others came in a moment ago, which is no reason to stay.
            let changed: Date = start.addingTimeInterval(name == touched ? 1 : -5)
            try FileManager.default.setAttributes(
                [.modificationDate: changed], ofItemAtPath: url.path(percentEncoded: false))
        }
        let missing: String = String(repeating: "f", count: 64) + ".mp3"
        let removed: Int = await LibraryStorage.removeFiles(
            [known, unknown, usedAgain, touched, missing], layout, unchangedSince: start
        ) { (name: String) in name == usedAgain }
        XCTAssertEqual(removed, 2)
        let left: [String] = try FileManager.default.contentsOfDirectory(
            atPath: layout.audioDirectory.path(percentEncoded: false)).sorted()
        XCTAssertEqual(left, [usedAgain, touched, other].sorted())
    }

    func testCleaningKeepsWhatTheLibraryUsesOrTakesBack() async throws {
        let root: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout: LibraryLayout = LibraryLayout(root: root)
        try layout.prepareDirectories()
        let takenBack: String = String(repeating: "c", count: 64) + ".flac"
        for name: String in [known, unknown, takenBack] {
            let url: URL = layout.audioDirectory.appending(path: name)
            try Data(repeating: 1, count: 1_000).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -7_200)], ofItemAtPath: url.path(percentEncoded: false))
        }
        let before: StorageReport = await LibraryStorage.report(layout, inUse: [known])
        XCTAssertEqual(before.audioFiles, 3)
        XCTAssertEqual(before.audioBytes, 3_000)
        XCTAssertEqual(before.orphanFiles, 2)
        XCTAssertEqual(before.orphanBytes, 2_000)
        let removed: Int = await LibraryStorage.removeOrphans(layout, inUse: [known]) { (name: String) in
            name == takenBack
        }
        XCTAssertEqual(removed, 1)
        // An import that finds its file here gives it a new date while the clean-up is asking about it.
        let path: String = layout.audioDirectory.appending(path: takenBack).path(percentEncoded: false)
        let spared: Int = await LibraryStorage.removeOrphans(layout, inUse: [known]) { (_: String) in
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
            return false
        }
        XCTAssertEqual(spared, 0)
        let left: [String] = try FileManager.default.contentsOfDirectory(
            atPath: layout.audioDirectory.path(percentEncoded: false)).sorted()
        XCTAssertEqual(left, [known, takenBack].sorted())
    }
}

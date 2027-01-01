import AVFoundation
import CryptoKit
import Foundation
import SonanceCore
import SonanceFixtures
import XCTest
@testable import Sonance

/// The import pipeline end to end on the Simulator (slice 4.2, ADR 0030): a synthetic folder, a fake Documents
/// inbox, a test-only library root. The importer owns its own database; these tests read results through its
/// value-returning helpers (`libraryTracks`, `libraryAlbums`, `inboxEntries`, `currentProgress`), never through
/// SonanceData objects (the test bundle links its own copy of that module). Every name below is invented.
final class ImporterTests: XCTestCase {
    private var base: URL!
    private var library: URL!
    private var source: URL!
    private var documents: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonance-importer-tests-\(UUID().uuidString)", isDirectory: true)
        library = base.appendingPathComponent("library", isDirectory: true)
        source = base.appendingPathComponent("source", isDirectory: true)
        documents = base.appendingPathComponent("documents", isDirectory: true)
        for folder: URL in [library!, source!, documents!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() {
        if let base { try? FileManager.default.removeItem(at: base) }
    }

    // MARK: - Fixtures

    private func write(_ bytes: [UInt8], _ relative: String, in folder: URL) throws {
        let url: URL = folder.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
    }

    /// A WAV with LIST/INFO tags (read by our own parser) and a unique body per `salt`.
    private func infoWAV(title: String, artist: String, album: String, salt: Int) throws -> [UInt8] {
        var tags = FixtureTags.wavInfo
        tags.title = title
        tags.artist = artist
        tags.album = album
        let channels: [[Int16]] = FixtureSignal.channels(sampleCount: 22_050 + salt, channelCount: 2)
        guard let bytes: [UInt8] = WAVWriter.build(channels: channels, info: tags) else { throw TestError.fixture }
        return bytes
    }

    private func catalogBytes(_ id: String) throws -> [UInt8] {
        guard let spec = FixtureCatalog.spec(id: id), let bytes: [UInt8] = FixtureCatalog.bytes(for: spec) else {
            throw TestError.fixture
        }
        return bytes
    }

    private func writeAAC(to url: URL, seconds: Double) throws {
        let rate: Double = 44_100
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        let file: AVAudioFile = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames: AVAudioFrameCount = AVAudioFrameCount(rate * seconds)
        guard let buffer: AVAudioPCMBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              let channel: UnsafeMutablePointer<Float> = buffer.floatChannelData?[0]
        else { throw TestError.fixture }
        buffer.frameLength = frames
        for index in 0..<Int(frames) {
            channel[index] = Float(sin(2 * Double.pi * 440 * Double(index) / rate)) * 0.2
        }
        try file.write(from: buffer)
    }

    private func makeImporter() throws -> Importer {
        return try Importer.standalone(
            root: library, documentsRoot: documents, documentsMinimumAge: 0, rescanDelay: .milliseconds(300))
    }

    private func sha256Hex(of url: URL) throws -> String {
        let digest: SHA256.Digest = SHA256.hash(data: try Data(contentsOf: url))
        return digest.map { (byte: UInt8) -> String in String(format: "%02x", byte) }.joined()
    }

    private func exists(_ url: URL) -> Bool {
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private var audioFolder: URL { return library.appendingPathComponent("Audio", isDirectory: true) }

    // MARK: - A folder, end to end

    private func fillSourceFolder() throws -> [UInt8] {
        let first: [UInt8] = try infoWAV(title: "Opening Piece", artist: "Banda Uno", album: "First Record", salt: 1)
        try write(first, "Album One/01 first.wav", in: source)
        try write(try infoWAV(title: "Second Piece", artist: "Banda Uno", album: "First Record", salt: 2),
                  "Album One/02 second.wav", in: source)
        try write(try catalogBytes("wav-untagged"), "Album One/untagged.wav", in: source)
        try write([1, 2, 3], "Album One/cover.png", in: source)            // side file: skipped silently
        try write([0, 5, 0, 7], "Album One/._01 first.wav", in: source)     // AppleDouble: skipped silently
        try write([0, 0, 0, 1], ".DS_Store", in: source)                   // Finder: skipped silently
        try write([], "Album One/empty.m4a", in: source)                   // 0 bytes: Inbox "empty"
        try write(Array("this is not audio at all, only text".utf8), "Album One/broken.m4a", in: source)
        try write(Array("notes".utf8), "Notes/readme.txt", in: source)     // unsupported
        try write([0x4F, 0x67, 0x67, 0x53, 0, 2, 0, 0], "Notes/voice.ogg", in: source)  // unsupported
        try write(try catalogBytes("wav-id3"), "Covered/with cover.wav", in: source)
        try write(try infoWAV(title: "Track A", artist: "Alpha Trio", album: "Night Set", salt: 11), "Mix/a.wav", in: source)
        try write(try infoWAV(title: "Track B", artist: "Beta Quartet", album: "Night Set", salt: 12), "Mix/b.wav", in: source)
        try write(try infoWAV(title: "Track C", artist: "Gamma Duo", album: "Night Set", salt: 13), "Mix/c.wav", in: source)
        try write(first, "Copies/first again.wav", in: source)            // same bytes as "01 first"
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("AAC", isDirectory: true), withIntermediateDirectories: true)
        try writeAAC(to: source.appendingPathComponent("AAC/clip.m4a", isDirectory: false), seconds: 1)
        return first
    }

    func testFolderImportEndToEnd() async throws {
        _ = try fillSourceFolder()
        let importer: Importer = try makeImporter()
        let queued: ImportEnqueueResult = await importer.importFolder(source)
        XCTAssertFalse(queued.listingFailed)
        XCTAssertNotNil(queued.batchID)
        XCTAssertEqual(queued.queued, 11)  // 11 audio candidates; .txt and .ogg are counted as unsupported
        XCTAssertEqual(queued.unsupported, 2)
        XCTAssertEqual(queued.skipped, 1, "only cover.png: hidden files are never listed")
        await importer.waitUntilIdle()

        // Counts.
        let progress: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(progress.phase, ImportProgress.Phase.idle)
        XCTAssertEqual(progress.total, 13)  // 8 imported + 1 duplicate + 4 failed
        XCTAssertEqual(progress.imported, 8)
        XCTAssertEqual(progress.duplicates, 1)
        XCTAssertEqual(progress.failed, 4)
        XCTAssertEqual(progress.queued, 0)
        XCTAssertEqual(progress.failedByReason["empty"], 1)
        XCTAssertEqual(progress.failedByReason["unreadable"], 1)
        XCTAssertEqual(progress.failedByReason["unsupported"], 2)

        // Tracks.
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 8)
        XCTAssertEqual(tracks.filter { (track: ImportedTrackInfo) -> Bool in track.recognition == "tagged" }.count, 6)
        XCTAssertEqual(tracks.filter { (track: ImportedTrackInfo) -> Bool in track.recognition == "pending" }.count, 2)
        let opening: ImportedTrackInfo? = tracks.first { (track: ImportedTrackInfo) -> Bool in track.title == "Opening Piece" }
        XCTAssertEqual(opening?.artists, ["Banda Uno"])
        XCTAssertEqual(opening?.albumTitle, "First Record")
        XCTAssertEqual(opening?.fileExtension, "wav")
        XCTAssertEqual(opening?.sampleRate, 44_100)
        XCTAssertEqual(opening?.channels, 2)
        XCTAssertNotNil(opening?.durationMs)
        let clip: ImportedTrackInfo? = tracks.first { (track: ImportedTrackInfo) -> Bool in track.title == "clip" }
        XCTAssertEqual(clip?.recognition, "pending", "an untagged file keeps its file name as the provisional title")
        XCTAssertEqual(clip?.fileExtension, "m4a")
        XCTAssertEqual(clip?.sourceName, "clip.m4a")

        // Files in Library/Audio are named by their SHA-256 and excluded from backup.
        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: audioFolder.path(percentEncoded: false))
        XCTAssertEqual(Set(names), Set(tracks.map { (track: ImportedTrackInfo) -> String in
            track.contentHash + "." + track.fileExtension
        }))
        XCTAssertEqual(names.count, 8)
        XCTAssertTrue(LibraryLayout.isExcludedFromBackup(audioFolder), "Audio/ is excluded from backup")
        for name: String in names {
            let url: URL = audioFolder.appendingPathComponent(name)
            XCTAssertTrue(LibraryLayout.isExcludedFromBackup(url), "file excluded from backup")
            XCTAssertEqual(name.split(separator: ".").first.map(String.init), try sha256Hex(of: url), "named by its hash")
        }
        let staging: Int = await importer.stagingFileCount()
        XCTAssertEqual(staging, 0)
        XCTAssertTrue(exists(source.appendingPathComponent("Album One/01 first.wav")), "originals of a folder are never touched")

        // Compilation: three artists, same folder and album, no album-artist tag.
        let albums: [ImportedAlbumInfo] = await importer.libraryAlbums()
        let night: ImportedAlbumInfo? = albums.first { (album: ImportedAlbumInfo) -> Bool in album.title == "Night Set" }
        XCTAssertEqual(night?.albumArtist, "Various Artists")
        XCTAssertEqual(night?.trackCount, 3)
        XCTAssertEqual(albums.filter { (album: ImportedAlbumInfo) -> Bool in album.title == "Night Set" }.count, 1)
        let first: ImportedAlbumInfo? = albums.first { (album: ImportedAlbumInfo) -> Bool in album.title == "First Record" }
        XCTAssertEqual(first?.albumArtist, "Banda Uno")
        XCTAssertEqual(first?.trackCount, 2)
        // The embedded cover became the album's pressing palette.
        let covered: ImportedAlbumInfo? = albums.first { (album: ImportedAlbumInfo) -> Bool in album.title == "Sintetico Vol. 1" }
        XCTAssertEqual(covered?.hasPalette, true)
        // ... and the album's cover file: a JPEG in Covers/, excluded from backup (ADR 0032 #5).
        let coverName: String? = covered?.coverFile
        XCTAssertNotNil(coverName)
        if let name: String = coverName {
            XCTAssertTrue(name.hasSuffix("-e.jpg"))
            let coverURL: URL = await importer.coverURL(fileName: name)
            let jpeg: Data = try Data(contentsOf: coverURL)
            XCTAssertEqual(Array(jpeg.prefix(2)), [0xFF, 0xD8], "JPEG start of image")
            XCTAssertTrue(LibraryLayout.isExcludedFromBackup(coverURL))
        }
        XCTAssertNil(first?.coverFile, "no embedded cover, no file")

        // Inbox: reasons, newest first.
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 4)
        let reasons: [String] = inbox.map { (entry: InboxEntry) -> String in entry.reason.rawValue }.sorted()
        XCTAssertEqual(reasons, ["empty", "unreadable", "unsupported", "unsupported"])
        let byName: [String: String] = Dictionary(
            uniqueKeysWithValues: inbox.map { (entry: InboxEntry) -> (String, String) in (entry.fileName, entry.reason.rawValue) })
        XCTAssertEqual(byName["empty.m4a"], "empty")
        XCTAssertEqual(byName["broken.m4a"], "unreadable")
        XCTAssertEqual(byName["readme.txt"], "unsupported")
        XCTAssertEqual(byName["voice.ogg"], "unsupported")

        // Diagnostics text: counts only.
        let stats: ImportSessionStats = await importer.sessionStats()
        XCTAssertEqual(stats.batches, 1)
        XCTAssertTrue(stats.summaryText.hasPrefix("Import: 8 importati · 1 doppioni · 4 in Inbox · "), stats.summaryText)
        for forbidden: String in ["wav", "m4a", "Album", "Banda", "readme"] {
            XCTAssertFalse(stats.summaryText.contains(forbidden), "no names in the summary")
        }
    }

    func testImportingTheSameFolderAgainOnlyCountsDuplicates() async throws {
        _ = try fillSourceFolder()
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let again: ImportEnqueueResult = await importer.importFolder(source)
        XCTAssertEqual(again.queued, 11)
        await importer.waitUntilIdle()

        let progress: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(progress.imported, 0)
        XCTAssertEqual(progress.duplicates, 9, "eight tracks and the copy")
        XCTAssertEqual(progress.failed, 4)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 8)
        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: audioFolder.path(percentEncoded: false))
        XCTAssertEqual(names.count, 8)
        let staging: Int = await importer.stagingFileCount()
        XCTAssertEqual(staging, 0)
    }

    // MARK: - Failures

    func testATruncatedEncodedFileGoesToTheInboxNotTheLibrary() async throws {
        let full: URL = source.appendingPathComponent("whole.m4a")
        try writeAAC(to: full, seconds: 2)
        let bytes: Data = try Data(contentsOf: full)
        try FileManager.default.removeItem(at: full)
        XCTAssertGreaterThan(bytes.count, 4000)
        try Data(bytes.prefix(bytes.count / 2)).write(to: source.appendingPathComponent("cut.m4a"))
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 0)
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 1)
        let reason: String = inbox.first?.reason.rawValue ?? ""
        XCTAssertTrue(["truncated", "unreadable"].contains(reason), reason)
        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: audioFolder.path(percentEncoded: false))
        XCTAssertEqual(names, [])
        let staging: Int = await importer.stagingFileCount()
        XCTAssertEqual(staging, 0)
    }

    func testPickedFilesAndAnOpenedURLImportInPlace() async throws {
        let one: URL = source.appendingPathComponent("one.wav")
        let two: URL = source.appendingPathComponent("two.wav")
        try Data(try infoWAV(title: "Picked One", artist: "Banda Due", album: "Picked Set", salt: 21)).write(to: one)
        try Data(try infoWAV(title: "Picked Two", artist: "Banda Tre", album: "Picked Set", salt: 22)).write(to: two)
        let importer: Importer = try makeImporter()
        let picked: ImportEnqueueResult = await importer.importFiles([one, two])
        XCTAssertEqual(picked.queued, 2)
        await importer.waitUntilIdle()
        let opened: ImportEnqueueResult = await importer.importOpenedURL(one)
        XCTAssertEqual(opened.queued, 1)
        await importer.waitUntilIdle()
        let progress: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(progress.duplicates, 1)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 2)
        XCTAssertTrue(exists(one) && exists(two), "files opened or picked are never moved or deleted")
        // Picked files are never merged into a compilation (their folder is unknown).
        let albums: [ImportedAlbumInfo] = await importer.libraryAlbums()
        XCTAssertEqual(albums.count, 2)
    }

    // MARK: - Documents inbox

    func testDocumentsInboxImportsAndRemovesOriginalsButKeepsTheAppsFolders() async throws {
        let known: [UInt8] = try infoWAV(title: "Already Here", artist: "Banda Uno", album: "Shelf", salt: 31)
        try write(known, "Shelf/known.wav", in: source)
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()

        try write(try infoWAV(title: "Dropped One", artist: "Banda Quattro", album: "Dropbox", salt: 32), "dropped one.wav", in: documents)
        try write(try infoWAV(title: "Dropped Two", artist: "Banda Quattro", album: "Dropbox", salt: 33), "Sub/dropped two.wav", in: documents)
        try write(known, "dup of known.wav", in: documents)
        try write(Array("log".utf8), "Logs/sonance.log", in: documents)
        try write(Array("{}".utf8), "Diagnostics/sentinel.json", in: documents)
        try write(try infoWAV(title: "System Folder", artist: "Nobody", album: "Hidden", salt: 34), "Inbox/system.wav", in: documents)
        try write(Array("bin".utf8), "unknown.ogg", in: documents)

        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(scan.queued, 3)
        XCTAssertEqual(scan.unsupported, 1)
        await importer.waitUntilIdle()

        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 3, "one from the folder, two from the inbox")
        XCTAssertFalse(exists(documents.appendingPathComponent("dropped one.wav")), "ingested originals are deleted")
        XCTAssertFalse(exists(documents.appendingPathComponent("Sub/dropped two.wav")))
        XCTAssertFalse(exists(documents.appendingPathComponent("dup of known.wav")), "a confirmed duplicate is deleted")
        XCTAssertTrue(exists(documents.appendingPathComponent("Logs/sonance.log")))
        XCTAssertTrue(exists(documents.appendingPathComponent("Diagnostics/sentinel.json")))
        XCTAssertTrue(exists(documents.appendingPathComponent("Inbox/system.wav")), "the app's Inbox folder is never scanned")
        XCTAssertTrue(exists(documents.appendingPathComponent("unknown.ogg")), "a rejected file stays")
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.map { (entry: InboxEntry) -> String in entry.reason.rawValue }, ["unsupported"])

        // The next scan queues nothing: the rejected file is known, not a new batch every time.
        let again: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertNil(again.batchID)
        XCTAssertEqual(again.queued + again.unsupported, 0)

        // Dismissing the entry removes the file too.
        guard let entry: InboxEntry = inbox.first else { return XCTFail("inbox entry expected") }
        let dismissed: Bool = await importer.dismissInboxEntry(id: entry.id)
        XCTAssertTrue(dismissed)
        XCTAssertFalse(exists(documents.appendingPathComponent("unknown.ogg")))
        let after: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(after.count, 0)
    }

    // MARK: - Review fixes (slice 4.2)

    func testTwoDocumentsScansAtOnceQueueEveryFileOnce() async throws {
        for index in 0..<6 {
            try write(
                try infoWAV(title: "Twice \(index)", artist: "Banda Sei", album: "Both Scans", salt: 60 + index),
                "twice \(index).wav", in: documents)
        }
        let importer: Importer = try makeImporter()
        async let first: ImportEnqueueResult = importer.scanDocumentsInbox()
        async let second: ImportEnqueueResult = importer.scanDocumentsInbox()
        let one: ImportEnqueueResult = await first
        let two: ImportEnqueueResult = await second
        XCTAssertNotNil(one.batchID)
        XCTAssertEqual(one.batchID, two.batchID, "the second request shares the scan in flight")
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 6)
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 0, "no bogus unreadable entry from a second batch")
        let failedCount: Int = await importer.failedInboxCount()
        XCTAssertEqual(failedCount, 0)
    }

    /// The originals of a group wait for its checkpoint: a scan meanwhile finds files that are in the library already.
    func testScansDuringTheImportNeverQueueAJudgedFileAgain() async throws {
        for index in 0..<40 {
            try write(
                try infoWAV(title: "Waiting \(index)", artist: "Banda Dieci", album: "In Groups", salt: 200 + index),
                "waiting \(index).wav", in: documents)
        }
        let importer: Importer = try makeImporter()
        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(scan.queued, 40)
        for _ in 0..<20 {
            let again: ImportEnqueueResult = await importer.scanDocumentsInbox()
            XCTAssertEqual(again.queued, 0)
        }
        await importer.waitUntilIdle()
        let stats: ImportSessionStats = await importer.sessionStats()
        XCTAssertEqual(stats.imported, 40)
        XCTAssertEqual(stats.duplicates, 0)
        XCTAssertEqual(stats.failed, 0)
        let left: [String] = try FileManager.default.contentsOfDirectory(atPath: documents.path(percentEncoded: false))
        XCTAssertEqual(left, [], "every original is deleted when the drain ends")
    }

    func testACancelledDocumentsBatchIsNotQueuedAgainUntilTheFileChanges() async throws {
        for index in 0..<12 {
            try write(
                try infoWAV(title: "Cancelled \(index)", artist: "Banda Sette", album: "Stopped", salt: 80 + index),
                "cancel \(index).wav", in: documents)
        }
        let importer: Importer = try makeImporter()
        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertNotNil(scan.batchID)
        await importer.cancelAll()
        let remaining: [String] = try FileManager.default.contentsOfDirectory(atPath: documents.path(percentEncoded: false))
            .filter { (name: String) -> Bool in name.hasSuffix(".wav") }
            .sorted()
        guard let changed: String = remaining.first else {
            throw XCTSkip("the whole batch was imported before the cancel arrived")
        }
        let again: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertNil(again.batchID, "files of a cancelled batch are remembered")
        XCTAssertEqual(again.queued, 0)

        // The file changes (a new size): it is queued again.
        let url: URL = documents.appendingPathComponent(changed)
        var bytes: Data = try Data(contentsOf: url)
        bytes.append(contentsOf: [0, 0, 0, 0])
        try bytes.write(to: url)
        let afterChange: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(afterChange.queued, 1)
        await importer.waitUntilIdle()
    }

    func testAnOpenedCopyInTheSystemInboxIsDeletedWhateverTheOutcome() async throws {
        let wav: [UInt8] = try infoWAV(title: "Shared Piece", artist: "Banda Otto", album: "Shared", salt: 100)
        let importer: Importer = try makeImporter()
        // Imported.
        let good: URL = documents.appendingPathComponent("Inbox/shared.wav")
        try write(wav, "Inbox/shared.wav", in: documents)
        _ = await importer.importOpenedURL(good)
        await importer.waitUntilIdle()
        XCTAssertFalse(exists(good))
        // Duplicate of what is stored now.
        let copy: URL = documents.appendingPathComponent("Inbox/again.wav")
        try write(wav, "Inbox/again.wav", in: documents)
        _ = await importer.importOpenedURL(copy)
        await importer.waitUntilIdle()
        XCTAssertFalse(exists(copy))
        // Failed.
        let bad: URL = documents.appendingPathComponent("Inbox/broken.m4a")
        try write(Array("not audio, only text".utf8), "Inbox/broken.m4a", in: documents)
        _ = await importer.importOpenedURL(bad)
        await importer.waitUntilIdle()
        XCTAssertFalse(exists(bad))
        // Unsupported (rejected before the queue).
        let other: URL = documents.appendingPathComponent("Inbox/voice.ogg")
        try write([0x4F, 0x67, 0x67, 0x53, 0, 2, 0, 0], "Inbox/voice.ogg", in: documents)
        let rejected: ImportEnqueueResult = await importer.importOpenedURL(other)
        XCTAssertEqual(rejected.unsupported, 1)
        await importer.waitUntilIdle()
        XCTAssertFalse(exists(other))
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 2, "the rejections are still listed")
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 1)
        // A file opened in place somewhere else is never touched.
        let elsewhere: URL = source.appendingPathComponent("kept.wav")
        try Data(wav).write(to: elsewhere)
        _ = await importer.importOpenedURL(elsewhere)
        await importer.waitUntilIdle()
        XCTAssertTrue(exists(elsewhere))
    }

    func testARescanThatFindsNothingLeavesTheProgressAlone() async throws {
        try write(try infoWAV(title: "Only One", artist: "Banda Nove", album: "Single", salt: 110), "one/only.wav", in: source)
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let before: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(before.phase, .idle)
        XCTAssertEqual(before.sourceKind, .folder)
        XCTAssertNotNil(before.batchID, "the final snapshot keeps its batch")
        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertNil(scan.batchID)
        let after: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(after, before, "no scanning flash, no source overwrite")
        // A folder import that finds nothing puts the previous summary back.
        let empty: URL = base.appendingPathComponent("empty-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let nothing: ImportEnqueueResult = await importer.importFolder(empty)
        XCTAssertNil(nothing.batchID)
        let restored: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(restored, before)
    }

    func testTwoCompilationsWithTheSameTitleInDifferentFoldersStayApart() async throws {
        try write(try infoWAV(title: "A1", artist: "Alpha Trio", album: "Greatest Hits", salt: 120), "Hits One/1.wav", in: source)
        try write(try infoWAV(title: "A2", artist: "Beta Quartet", album: "Greatest Hits", salt: 121), "Hits One/2.wav", in: source)
        try write(try infoWAV(title: "B1", artist: "Gamma Duo", album: "Greatest Hits", salt: 122), "Hits Two/1.wav", in: source)
        try write(try infoWAV(title: "B2", artist: "Delta Band", album: "Greatest Hits", salt: 123), "Hits Two/2.wav", in: source)
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let albums: [ImportedAlbumInfo] = await importer.libraryAlbums()
        XCTAssertEqual(albums.count, 2)
        XCTAssertEqual(albums.map { (album: ImportedAlbumInfo) -> Int in album.trackCount }, [2, 2])
        XCTAssertEqual(albums.map { (album: ImportedAlbumInfo) -> String? in album.albumArtist }, ["Various Artists", "Various Artists"])
    }

    func testAStorageFailureStopsTheBatchAsFailedAndTheNextForegroundRetriesOnce() async throws {
        try write(try infoWAV(title: "Disk One", artist: "Banda Dieci", album: "Full", salt: 130), "Disk/1.wav", in: source)
        try write(try infoWAV(title: "Disk Two", artist: "Banda Dieci", album: "Full", salt: 131), "Disk/2.wav", in: source)
        let importer: Importer = try makeImporter()
        // The Audio folder cannot be created: a regular file sits where it belongs.
        let audio: URL = library.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.removeItem(at: audio)
        try Data([1]).write(to: audio)
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()  // returns: the failure is not retried in a loop
        let failed: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(failed.phase, .failed)
        XCTAssertFalse(failed.isRunning)
        XCTAssertEqual(failed.failure, .storageUnavailable)
        XCTAssertEqual(failed.queued, 2, "nothing was rejected: the files are still queued")
        XCTAssertEqual(failed.total, 2)
        let firstBatch: Int64? = failed.batchID
        XCTAssertNotNil(firstBatch)
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 0)

        // A new batch in the same foreground does not retry the failed one first: it fails on its own.
        let second: URL = base.appendingPathComponent("second", isDirectory: true)
        try write(try infoWAV(title: "Disk Three", artist: "Banda Dieci", album: "Full", salt: 132), "3.wav", in: second)
        let queuedAgain: ImportEnqueueResult = await importer.importFolder(second)
        XCTAssertNotNil(queuedAgain.batchID)
        await importer.waitUntilIdle()
        let failedAgain: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(failedAgain.phase, .failed)
        XCTAssertEqual(failedAgain.batchID, queuedAgain.batchID, "the new batch ran, the failed one was skipped")
        XCTAssertNotEqual(failedAgain.batchID, firstBatch)

        try FileManager.default.removeItem(at: audio)
        // Becoming active without a stay in the background (Control Center, an alert) retries nothing.
        await importer.resumeUnfinished()
        await importer.waitUntilIdle()
        let stillFailed: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(stillFailed.phase, .failed)
        XCTAssertEqual(stillFailed.failureSerial, failedAgain.failureSerial, "no new failure, no retry")
        let none: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(none.count, 0)

        // A real foreground retries both batches once.
        await importer.enteredBackground()
        await importer.resumeUnfinished()
        await importer.waitUntilIdle()
        let done: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(done.phase, .idle)
        XCTAssertNil(done.failure)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 3, "the next foreground retries both batches")
    }

    func testAPausedBatchStaysPausedUntilTheNextForeground() async throws {
        for index in 0..<8 {
            try write(
                try infoWAV(title: "Pause \(index)", artist: "Banda Undici", album: "Hold", salt: 140 + index),
                "Hold/\(index).wav", in: source)
        }
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.pause()
        let paused: ImportProgress = await importer.currentProgress()
        XCTAssertNotEqual(paused.phase, .failed)
        if paused.phase == .paused {
            XCTAssertEqual(paused.sourceKind, .folder)
            XCTAssertNil(paused.failure)
        }
        await importer.resumeUnfinished()
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 8)
    }

    func testFilesStillBeingWrittenAreLeftForALaterRescan() async throws {
        try write(try infoWAV(title: "Fresh", artist: "Banda Dodici", album: "Copying", salt: 150), "fresh.wav", in: documents)
        let importer: Importer = try Importer.standalone(
            root: library, documentsRoot: documents, documentsMinimumAge: 1.5, rescanDelay: .seconds(2))
        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(scan.deferred, 1)
        XCTAssertNil(scan.batchID)
        XCTAssertTrue(exists(documents.appendingPathComponent("fresh.wav")))
        // The delayed rescan (about 2 s) finds the file old enough and imports it.
        var imported: Int = 0
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(500))
            await importer.waitUntilIdle()
            imported = await importer.libraryTracks().count
            if imported == 1 { break }
        }
        XCTAssertEqual(imported, 1)
        XCTAssertFalse(exists(documents.appendingPathComponent("fresh.wav")))
    }

    func testADocumentsFileDatedInTheFutureIsNotDeferredForever() async throws {
        try write(try infoWAV(title: "Ahead", artist: "Banda Quattordici", album: "Clock", salt: 170), "ahead.wav", in: documents)
        let file: URL = documents.appendingPathComponent("ahead.wav")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: file.path)
        let importer: Importer = try Importer.standalone(
            root: library, documentsRoot: documents, documentsMinimumAge: 1.5, rescanDelay: .seconds(2))
        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(scan.deferred, 0)
        XCTAssertEqual(scan.queued, 1)
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 1)
    }

    func testADocumentsFileWhoseSizeChangedAfterTheListingIsDeferredThenPickedUp() async throws {
        try write(try infoWAV(title: "Growing", artist: "Banda Tredici", album: "Copying", salt: 160), "growing.wav", in: documents)
        let file: URL = documents.appendingPathComponent("growing.wav")
        let importer: Importer = try Importer.standalone(
            root: library, documentsRoot: documents, documentsMinimumAge: 0, rescanDelay: .seconds(2))
        let queued: ImportEnqueueResult = await importer.enqueue(GrowingDocumentsSource(root: documents), announce: false)
        XCTAssertEqual(queued.queued, 1)
        await importer.waitUntilIdle()
        // The size on disk is not the listed one: the item left the batch, nothing was rejected or deleted.
        let early: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(early.count, 0)
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 0)
        XCTAssertTrue(exists(file))
        // The delayed rescan (about 2 s, the real Documents source) lists the true size and imports it.
        var imported: Int = 0
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(500))
            await importer.waitUntilIdle()
            imported = await importer.libraryTracks().count
            if imported == 1 { break }
        }
        XCTAssertEqual(imported, 1)
        XCTAssertFalse(exists(file), "ingested original deleted")
    }

    // MARK: - Backups and the corpus file (slice 4.5, ADR 0033)

    func testADuplicateWhoseAudioFileIsMissingIsRelinkedNotCounted() async throws {
        let bytes: [UInt8] = try infoWAV(title: "Relink Me", artist: "Banda Uno", album: "Shelf", salt: 71)
        try write(bytes, "Shelf/relink.wav", in: source)
        let importer: Importer = try makeImporter()
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let first: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(first.count, 1)
        guard let track: ImportedTrackInfo = first.first else { return XCTFail("one track expected") }
        let file: URL = audioFolder.appendingPathComponent("\(track.contentHash).\(track.fileExtension)")
        XCTAssertTrue(exists(file))

        // A backup restored without audio: the track is in the database, its file is not on disk.
        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(exists(file))
        let again: ImportEnqueueResult = await importer.importFolder(source)
        XCTAssertEqual(again.queued, 1)
        await importer.waitUntilIdle()

        XCTAssertTrue(exists(file), "the file is back under the track's name")
        XCTAssertEqual(try sha256Hex(of: file), track.contentHash)
        let progress: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(progress.imported, 1, "a relink counts as imported")
        XCTAssertEqual(progress.duplicates, 0)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 1, "the track itself is not added again")
        let staging: Int = await importer.stagingFileCount()
        XCTAssertEqual(staging, 0)

        // Now the file is there: the same import is a plain duplicate.
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let third: ImportProgress = await importer.currentProgress()
        XCTAssertEqual(third.imported, 0)
        XCTAssertEqual(third.duplicates, 1)
    }

    func testTheDocumentsInboxSkipsBackupFoldersAndTheCorpusFile() async throws {
        let backup: String = "Sonance backup 2026-12-11 14.30"
        try write(try infoWAV(title: "In Backup", artist: "Banda Uno", album: "Shelf", salt: 81), "\(backup)/Audio/aaaa.wav", in: documents)
        try write(Array("{}".utf8), "\(backup)/manifest.json", in: documents)
        try write(Array("sqlite".utf8), "\(backup)/library.sqlite", in: documents)
        try write(try infoWAV(title: "In Backup Two", artist: "Banda Uno", album: "Shelf", salt: 82), "sonance backup (2)/Audio/bbbb.wav", in: documents)
        try write(Array("name\tartists\ttitle\tversion\n".utf8), "sonance-corpus.tsv", in: documents)
        try write(try infoWAV(title: "Dropped", artist: "Banda Due", album: "Dropbox", salt: 83), "dropped.wav", in: documents)
        try write(try infoWAV(title: "Mine", artist: "Banda Tre", album: "My Sonance backup", salt: 84), "My Sonance backup/mine.wav", in: documents)

        let importer: Importer = try makeImporter()
        let scan: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(scan.queued, 2, "the dropped file and a folder that only contains the words later in its name")
        XCTAssertEqual(scan.unsupported, 0, "manifest.json and library.sqlite inside a backup are never even listed")
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 2)
        XCTAssertTrue(exists(documents.appendingPathComponent("\(backup)/Audio/aaaa.wav")), "a backup is never touched")
        XCTAssertTrue(exists(documents.appendingPathComponent("\(backup)/manifest.json")))
        XCTAssertTrue(exists(documents.appendingPathComponent("sonance backup (2)/Audio/bbbb.wav")))
        XCTAssertTrue(exists(documents.appendingPathComponent("sonance-corpus.tsv")), "the corpus file is never deleted")
        let inbox: [InboxEntry] = await importer.inboxEntries()
        XCTAssertEqual(inbox.count, 0, "the corpus file is skipped silently, not an Inbox entry")
    }

    func testAFolderSourceSkipsBackupFoldersAtAnyDepth() async throws {
        try write(try infoWAV(title: "Real Music", artist: "Banda Uno", album: "Shelf", salt: 91), "Music/real.wav", in: source)
        try write(try infoWAV(title: "Backed Up", artist: "Banda Uno", album: "Shelf", salt: 92),
                  "Music/Sonance backup 2026-12-11 14.30/Audio/aaaa.wav", in: source)
        try write(Array("{}".utf8), "Music/sonance backup old/manifest.json", in: source)
        let importer: Importer = try makeImporter()
        let queued: ImportEnqueueResult = await importer.importFolder(source)
        XCTAssertEqual(queued.queued, 1)
        XCTAssertEqual(queued.unsupported, 0, "nothing inside a backup folder is listed")
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 1)
    }

    // MARK: - Resume

    func testAnInterruptedBatchResumesInANewImporterAndStagingLeftoversAreDeleted() async throws {
        for index in 0..<6 {
            try write(
                try infoWAV(title: "Resume \(index)", artist: "Banda Cinque", album: "Interrupted", salt: 40 + index),
                "Part/\(index).wav", in: source)
        }
        let first: Importer = try makeImporter()
        _ = await first.importFolder(source)
        await first.pause()  // may stop anywhere between the first and the last file

        let leftover: URL = library.appendingPathComponent("Staging/leftover.wav")
        try Data([9, 9, 9]).write(to: leftover)
        let second: Importer = try makeImporter()
        await second.start()
        await second.waitUntilIdle()

        XCTAssertFalse(exists(leftover), "staging leftovers are deleted at launch")
        let tracks: [ImportedTrackInfo] = await second.libraryTracks()
        XCTAssertEqual(tracks.count, 6, "every file is imported exactly once")
        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: audioFolder.path(percentEncoded: false))
        XCTAssertEqual(names.count, 6)
        let staging: Int = await second.stagingFileCount()
        XCTAssertEqual(staging, 0)
    }

    // MARK: - Small pieces

    /// A full iPhone is said as such, not as a generic error (#65).
    func testAFullPhoneIsToldApart() {
        let posix: NSError = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let wrapped: NSError = NSError(
            domain: NSCocoaErrorDomain, code: CocoaError.Code.fileWriteUnknown.rawValue, userInfo: [NSUnderlyingErrorKey: posix])
        XCTAssertTrue(StorageFault(step: "write", posix: ENOSPC).isFull)
        XCTAssertTrue(StorageFault(step: "write", wrapped).isFull)
        XCTAssertTrue(StorageFault(step: "write", CocoaError(.fileWriteOutOfSpace)).isFull)
        XCTAssertFalse(StorageFault(step: "move", CocoaError(.fileNoSuchFile)).isFull)
        XCTAssertEqual(
            Importer.errorCode(ImportPipelineError.storage(StorageFault(step: "write", posix: ENOSPC))),
            "storage write NSPOSIXErrorDomain 28")
    }

    func testSessionSummaryHasNoNamesAndHandlesAnEmptySession() {
        XCTAssertEqual(ImportSessionStats().summaryText, "Import: nessuno in questa sessione")
        var stats: ImportSessionStats = ImportSessionStats()
        stats.batches = 1
        stats.imported = 120
        stats.duplicates = 3
        stats.failed = 2
        stats.processed = 125
        stats.activeSeconds = 60
        XCTAssertEqual(stats.filesPerMinute, 125)
        XCTAssertEqual(stats.summaryText, "Import: 120 importati · 3 doppioni · 2 in Inbox · 125 file/min")
        XCTAssertEqual(ImportSessionStats.reasonText([:]), "none")
        XCTAssertEqual(ImportSessionStats.reasonText(["unreadable": 2, "empty": 1]), "empty=1,unreadable=2")
    }

    func testLibraryLayoutPreparesAndCleansTheStagingFolder() throws {
        let layout: LibraryLayout = LibraryLayout(root: library)
        try layout.prepareDirectories()
        XCTAssertTrue(LibraryLayout.isExcludedFromBackup(layout.audioDirectory))
        XCTAssertTrue(LibraryLayout.isExcludedFromBackup(layout.stagingDirectory))
        try Data([1]).write(to: layout.stagingDirectory.appendingPathComponent("a.tmp"))
        try Data([2]).write(to: layout.stagingDirectory.appendingPathComponent("b.tmp"))
        XCTAssertEqual(layout.removeStagingLeftovers(), 2)
        XCTAssertEqual(layout.removeStagingLeftovers(), 0)
        let hash: String = String(repeating: "ab", count: 32)
        XCTAssertEqual(layout.audioURL(contentHash: hash, fileExtension: "m4a").lastPathComponent, hash + ".m4a")
    }

    func testSafeExtensionOnlyKeepsLettersAndDigits() {
        XCTAssertEqual(ImportIO.safeExtension("M4A"), "m4a")
        XCTAssertEqual(ImportIO.safeExtension("../x"), "x")
        XCTAssertEqual(ImportIO.safeExtension("verylongextension"), "verylong")
        XCTAssertEqual(ImportIO.safeExtension(nil), "audio")
        XCTAssertEqual(ImportIO.safeExtension("!!"), "audio")
    }

    func testPartialKeyOfAFileAndOfItsCopyAgree() throws {
        let bytes: [UInt8] = (0..<3000).map { (index: Int) -> UInt8 in UInt8(truncatingIfNeeded: index &* 7) }
        let one: URL = base.appendingPathComponent("one.bin")
        let two: URL = base.appendingPathComponent("two.bin")
        try Data(bytes).write(to: one)
        try Data(bytes).write(to: two)
        let keyOne: PartialKeyProbe = try PartialKeyProbe(url: one)
        let keyTwo: PartialKeyProbe = try PartialKeyProbe(url: two)
        XCTAssertEqual(keyOne.canonical, keyTwo.canonical)
        XCTAssertTrue(keyOne.canonical.hasPrefix("3000:"))
        let digest: String = try sha256Hex(of: one)
        XCTAssertEqual(keyOne.canonical, "3000:" + digest, "a file under 2 MiB is hashed whole")
        let empty: URL = base.appendingPathComponent("empty.bin")
        try Data().write(to: empty)
        XCTAssertThrowsError(try ImportIO.partialKey(at: empty))
    }

    /// A folder imported a second time is only probed and hashed, file after file, on threads that never rest: what a file
    /// was read into must go away with it, not when the thread does (567 MB on the iPhone with 10,000 files, #65).
    func testReadingManyFilesKeepsNothingInMemory() throws {
        let file: URL = base.appendingPathComponent("two-megabytes.bin")
        try Data((0..<2_097_152).map { (index: Int) -> UInt8 in UInt8(truncatingIfNeeded: index &* 31) }).write(to: file)
        func growth(_ body: () throws -> Void) throws -> Int64 {
            try body()  // what is set up once does not count
            let before: UInt64 = try XCTUnwrap(DiagnosticsCenter.physFootprint())
            for _ in 0..<60 { try body() }
            let after: UInt64 = try XCTUnwrap(DiagnosticsCenter.physFootprint())
            return (Int64(after) - Int64(before)) / 1_048_576
        }
        XCTAssertLessThan(try growth { _ = try ImportIO.partialKey(at: file) }, 30, "MB, the partial key")
        XCTAssertLessThan(try growth { _ = try ImportIO.fullDigest(at: file) }, 30, "MB, the whole file")
    }
}

private enum TestError: Error {
    case fixture
}

/// A Documents source whose listing reports every file one byte larger than it is: the file changed between the
/// listing and the import, as when iTunes File Sharing is still copying it.
private struct GrowingDocumentsSource: ImportSource {
    let root: URL

    var kind: ImportSourceKind { return .documentsInbox }
    var excludedTopLevelFolders: [String] { return ["Logs", "Diagnostics", "Inbox"] }
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool { return !failed }
    func openAccess() -> ImportAccess { return ImportAccess(startedURLs: []) }
    func makeBookmark() -> Data? { return nil }

    func listFiles() throws -> ImportFileList {
        let real: ImportFileList = try DocumentsInboxImportSource(root: root, minimumAge: 0).listFiles()
        let grown: [ImportListedFile] = real.files.map { (file: ImportListedFile) -> ImportListedFile in
            return ImportListedFile(relativePath: file.relativePath, byteSize: file.byteSize + 1)
        }
        return ImportFileList(files: grown, deferred: 0)
    }

    func fileURL(forRelativePath relativePath: String) -> URL? {
        return DirectoryScanner.resolve(root: root, relativePath: relativePath)
    }
}

/// Reads the partial key through the app's `ImportIO` and keeps only its text.
private struct PartialKeyProbe {
    let canonical: String

    init(url: URL) throws {
        self.canonical = try ImportIO.partialKey(at: url).canonical
    }
}

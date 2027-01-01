import Foundation
import SonanceCore
import SonanceData
import SonanceFixtures
import XCTest
@testable import Sonance

/// Backup export, inspection, restore staging and the apply step at launch, end to end on the Simulator (slice 4.5,
/// ADR 0033), with test-only library roots. Every name below is invented.
final class BackupEngineTests: XCTestCase {
    private var base: URL!
    private var library: URL!
    private var restored: URL!
    private var source: URL!
    private var documents: URL!
    private var destination: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonance-backup-tests-\(UUID().uuidString)", isDirectory: true)
        library = base.appendingPathComponent("library", isDirectory: true)
        restored = base.appendingPathComponent("restored", isDirectory: true)
        source = base.appendingPathComponent("source", isDirectory: true)
        documents = base.appendingPathComponent("documents", isDirectory: true)
        destination = base.appendingPathComponent("destination", isDirectory: true)
        for folder: URL in [library!, restored!, source!, documents!, destination!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() {
        if let base { try? FileManager.default.removeItem(at: base) }
    }

    private func wav(title: String, artist: String, salt: Int) throws -> [UInt8] {
        var tags = FixtureTags.wavInfo
        tags.title = title
        tags.artist = artist
        tags.album = "Backup Record"
        let channels: [[Int16]] = FixtureSignal.channels(sampleCount: 22_050 + salt, channelCount: 2)
        guard let bytes: [UInt8] = WAVWriter.build(channels: channels, info: tags) else { throw BackupTestError.fixture }
        return bytes
    }

    private func exists(_ url: URL) -> Bool {
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Imports two tracks into `library` and returns the importer.
    private func filledImporter() async throws -> Importer {
        try Data(try wav(title: "First Piece", artist: "Banda Uno", salt: 1)).write(to: source.appendingPathComponent("a.wav"))
        try Data(try wav(title: "Second Piece", artist: "Banda Uno", salt: 2)).write(to: source.appendingPathComponent("b.wav"))
        let importer: Importer = try Importer.standalone(root: library, documentsRoot: documents, documentsMinimumAge: 0)
        _ = await importer.importFolder(source)
        await importer.waitUntilIdle()
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.count, 2)
        return importer
    }

    private func request(includeAudio: Bool) -> BackupExportRequest {
        return BackupExportRequest(
            destination: destination, includeAudio: includeAudio, appVersion: "0.1.0", build: "1", now: Date())
    }

    private func backupFolder() throws -> URL {
        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: destination.path(percentEncoded: false))
        let found: String = try XCTUnwrap(names.first { (name: String) -> Bool in BackupNaming.isBackupFolderName(name) })
        return destination.appendingPathComponent(found, isDirectory: true)
    }

    func testExportInspectStageApplyRoundTrip() async throws {
        let importer: Importer = try await filledImporter()
        let layout: LibraryLayout = LibraryLayout(root: library)
        let summary: BackupSummary = try await BackupEngine.export(
            request(includeAudio: true), layout: layout, store: importer.store, progress: { (_: BackupProgress) -> Void in })
        XCTAssertEqual(summary.kind, .exported)
        XCTAssertEqual(summary.tracks, 2)
        XCTAssertEqual(summary.tracksWithoutFile, 0)
        let folder: URL = try backupFolder()
        XCTAssertEqual(folder.lastPathComponent, summary.folderName)
        for name: String in ["library.sqlite", "manifest.json", "settings.json"] {
            XCTAssertTrue(exists(folder.appendingPathComponent(name)), name)
        }
        let audioNames: [String] = try FileManager.default.contentsOfDirectory(
            atPath: folder.appendingPathComponent("Audio").path(percentEncoded: false))
        XCTAssertEqual(audioNames.count, 2)
        XCTAssertTrue(exists(folder.appendingPathComponent("Covers")))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: layout.stagingDirectory.path(percentEncoded: false)), [],
                       "the snapshot in Staging is gone")

        // Inspection.
        let inspected: BackupInspectionResult = await BackupEngine.inspect(backup: folder, latestSchema: 1000)
        guard case .ok(let inspection) = inspected else { return XCTFail("a complete backup must inspect ok: \(inspected)") }
        XCTAssertEqual(inspection.tracks, 2)
        XCTAssertTrue(inspection.includesAudio)
        XCTAssertEqual(inspection.audioFiles, 2)
        let tooNew: BackupInspectionResult = await BackupEngine.inspect(backup: folder, latestSchema: 1)
        XCTAssertEqual(tooNew, BackupInspectionResult.refused(.newerSchema))

        // Staging into an empty library, then the apply at the next launch.
        let layout2: LibraryLayout = LibraryLayout(root: restored)
        let staged: BackupSummary = try await BackupEngine.stage(
            from: folder, layout: layout2, latestSchema: 1000, progress: { (_: BackupProgress) -> Void in })
        XCTAssertEqual(staged.kind, .staged)
        XCTAssertTrue(exists(layout2.restoreReadyURL))
        XCTAssertFalse(exists(layout2.databaseURL), "staging never touches the live library")

        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        let result: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout2, defaults: defaults)
        guard case .applied(let moved, _, let databaseReplaced, _) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(moved, 2)
        XCTAssertTrue(databaseReplaced)
        XCTAssertFalse(exists(layout2.restoreDirectory), "the staging folder is deleted")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: layout2.audioDirectory.path(percentEncoded: false)).sorted(),
                       audioNames.sorted())
        XCTAssertEqual(RestoreApplier.applyPendingRestoreIfAny(layout: layout2, defaults: defaults), .nothingPending)

        // The restored library opens with the same tracks.
        let reopened: Importer = try Importer.standalone(root: restored, documentsRoot: documents, documentsMinimumAge: 0)
        let tracks: [ImportedTrackInfo] = await reopened.libraryTracks()
        XCTAssertEqual(tracks.count, 2)
    }

    func testABackupWithoutAudioHasNoAudioFolderAndStillInspectsOK() async throws {
        let importer: Importer = try await filledImporter()
        let layout: LibraryLayout = LibraryLayout(root: library)
        let summary: BackupSummary = try await BackupEngine.export(
            request(includeAudio: false), layout: layout, store: importer.store, progress: { (_: BackupProgress) -> Void in })
        XCTAssertFalse(summary.includesAudio)
        let folder: URL = try backupFolder()
        XCTAssertFalse(exists(folder.appendingPathComponent("Audio")))
        let inspected: BackupInspectionResult = await BackupEngine.inspect(backup: folder, latestSchema: 1000)
        guard case .ok(let inspection) = inspected else { return XCTFail("\(inspected)") }
        XCTAssertFalse(inspection.includesAudio)
        XCTAssertEqual(inspection.audioFiles, 0)
    }

    func testAFolderWithoutAManifestOrWithACutFileIsRefused() async throws {
        let importer: Importer = try await filledImporter()
        let layout: LibraryLayout = LibraryLayout(root: library)
        _ = try await BackupEngine.export(
            request(includeAudio: true), layout: layout, store: importer.store, progress: { (_: BackupProgress) -> Void in })
        let folder: URL = try backupFolder()
        let audio: URL = folder.appendingPathComponent("Audio")
        let first: String = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: audio.path(percentEncoded: false)).first)
        let file: URL = audio.appendingPathComponent(first)
        let original: Data = try Data(contentsOf: file)
        try original.prefix(original.count / 2).write(to: file)
        let cut: BackupInspectionResult = await BackupEngine.inspect(backup: folder, latestSchema: 1000)
        XCTAssertEqual(cut, BackupInspectionResult.refused(.sizeMismatch))
        try FileManager.default.removeItem(at: file)
        let missing: BackupInspectionResult = await BackupEngine.inspect(backup: folder, latestSchema: 1000)
        XCTAssertEqual(missing, BackupInspectionResult.refused(.missingFiles))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("manifest.json"))
        let incomplete: BackupInspectionResult = await BackupEngine.inspect(backup: folder, latestSchema: 1000)
        XCTAssertEqual(incomplete, BackupInspectionResult.refused(.incomplete))
        let staging = LibraryLayout(root: restored)
        do {
            _ = try await BackupEngine.stage(
                from: folder, layout: staging, latestSchema: 1000, progress: { (_: BackupProgress) -> Void in })
            XCTFail("an incomplete backup must not stage")
        } catch {
            XCTAssertEqual(BackupErrorMapping.failure(for: error), .incomplete)
        }
        XCTAssertFalse(exists(staging.restoreReadyURL))
    }

    func testACancelledExportLeavesNoBackupFolder() async throws {
        let importer: Importer = try await filledImporter()
        let layout: LibraryLayout = LibraryLayout(root: library)
        let store: LibraryStore = await importer.store
        let req: BackupExportRequest = request(includeAudio: true)
        let task: Task<BackupSummary, Error> = Task {
            return try await BackupEngine.export(req, layout: layout, store: store, progress: { (_: BackupProgress) -> Void in })
        }
        task.cancel()
        do {
            _ = try await task.value
        } catch {
            XCTAssertNil(BackupErrorMapping.failure(for: error), "a cancellation is not a failure")
        }
        let leftovers: [String] = (try? FileManager.default.contentsOfDirectory(atPath: destination.path(percentEncoded: false))) ?? []
        for name: String in leftovers {
            XCTAssertTrue(exists(destination.appendingPathComponent(name).appendingPathComponent("manifest.json")),
                          "a folder that survives a cancel is complete")
        }
    }

    func testASecondExportInTheSameMinuteNeverTouchesTheFirst() async throws {
        let importer: Importer = try await filledImporter()
        let layout: LibraryLayout = LibraryLayout(root: library)
        let store: LibraryStore = await importer.store
        let moment: Date = Date()
        func make() -> BackupExportRequest {
            return BackupExportRequest(destination: destination, includeAudio: false, appVersion: "0.1.0", build: "1", now: moment)
        }
        let first: BackupSummary = try await BackupEngine.export(
            make(), layout: layout, store: store, progress: { (_: BackupProgress) -> Void in })
        let second: BackupSummary = try await BackupEngine.export(
            make(), layout: layout, store: store, progress: { (_: BackupProgress) -> Void in })
        XCTAssertNotEqual(first.folderName, second.folderName)
        XCTAssertTrue(second.folderName.hasSuffix(" (2)"))
        // A cancelled third export removes only the folder it made.
        let third: BackupExportRequest = make()
        let task: Task<BackupSummary, Error> = Task {
            return try await BackupEngine.export(third, layout: layout, store: store, progress: { (_: BackupProgress) -> Void in })
        }
        task.cancel()
        _ = try? await task.value
        for name: String in [first.folderName, second.folderName] {
            XCTAssertTrue(exists(destination.appendingPathComponent(name).appendingPathComponent("manifest.json")), name)
        }
    }

    func testARestoreGateClosesTheImportWhileARestoreIsPending() async throws {
        try Data(try wav(title: "Gated", artist: "Banda Uno", salt: 5)).write(to: documents.appendingPathComponent("gated.wav"))
        let importer: Importer = try Importer.standalone(root: library, documentsRoot: documents, documentsMinimumAge: 0)
        let layout: LibraryLayout = LibraryLayout(root: library)
        RestoreGate.begin(layout)
        XCTAssertTrue(RestoreGate.isPending(layout))
        let blocked: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertTrue(blocked.blockedByRestore)
        XCTAssertEqual(blocked.queued, 0)
        await importer.waitUntilIdle()
        XCTAssertTrue(exists(documents.appendingPathComponent("gated.wav")), "the inbox neither ingests nor deletes")
        RestoreGate.endUnlessReady(layout)
        XCTAssertFalse(RestoreGate.isPending(layout))
        let open: ImportEnqueueResult = await importer.scanDocumentsInbox()
        XCTAssertEqual(open.queued, 1)
        await importer.waitUntilIdle()
        XCTAssertFalse(exists(documents.appendingPathComponent("gated.wav")))
        // A complete staging keeps the gate closed.
        RestoreGate.begin(layout)
        try Data([1]).write(to: layout.restoreReadyURL)
        RestoreGate.endUnlessReady(layout)
        XCTAssertTrue(RestoreGate.isPending(layout))
    }

    // MARK: - Apply at launch

    func testAnIncompleteStagingIsDiscardedAndNothingIsApplied() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        try FileManager.default.createDirectory(at: layout.restoreDirectory, withIntermediateDirectories: true)
        try Data([1]).write(to: layout.restoreDirectory.appendingPathComponent("library.sqlite"))
        try Data([7]).write(to: layout.databaseURL)
        XCTAssertEqual(RestoreApplier.applyPendingRestoreIfAny(layout: layout), .discardedIncomplete)
        XCTAssertFalse(exists(layout.restoreDirectory))
        XCTAssertEqual(try Data(contentsOf: layout.databaseURL), Data([7]), "the live database is untouched")
    }

    func testTheApplyResumesAfterAKillBetweenSteps() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        let staged: URL = layout.restoreDirectory
        try FileManager.default.createDirectory(at: staged.appendingPathComponent("Audio"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staged.appendingPathComponent("Covers"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layout.audioDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layout.coversDirectory, withIntermediateDirectories: true)
        // The first run moved "a" and then died: "a" is in the library, "b" is still staged, the database too.
        try Data([1]).write(to: layout.audioDirectory.appendingPathComponent("a.m4a"))
        try Data([2]).write(to: staged.appendingPathComponent("Audio/b.m4a"))
        try Data([3]).write(to: staged.appendingPathComponent("Covers/c.jpg"))
        try Data([4, 4]).write(to: staged.appendingPathComponent("library.sqlite"))
        try Data([9]).write(to: layout.coversDirectory.appendingPathComponent("old.jpg"))
        try Data([9]).write(to: layout.databaseURL)
        try Data([9]).write(to: layout.root.appendingPathComponent("sonance.sqlite-wal"))
        try Data([1]).write(to: layout.restoreReadyURL)

        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        let result: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout, defaults: defaults)
        XCTAssertEqual(result, .applied(audioMoved: 1, coversReplaced: true, databaseReplaced: true, settingsApplied: false))
        XCTAssertTrue(exists(layout.audioDirectory.appendingPathComponent("a.m4a")))
        XCTAssertTrue(exists(layout.audioDirectory.appendingPathComponent("b.m4a")))
        XCTAssertTrue(exists(layout.coversDirectory.appendingPathComponent("c.jpg")))
        XCTAssertFalse(exists(layout.coversDirectory.appendingPathComponent("old.jpg")))
        XCTAssertEqual(try Data(contentsOf: layout.databaseURL), Data([4, 4]))
        XCTAssertFalse(exists(layout.root.appendingPathComponent("sonance.sqlite-wal")))
        XCTAssertFalse(exists(layout.restoreDirectory))
    }

    func testAStagedAudioFileReplacesATruncatedLiveFile() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        let staged: URL = layout.restoreDirectory
        try FileManager.default.createDirectory(at: staged.appendingPathComponent("Audio"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layout.audioDirectory, withIntermediateDirectories: true)
        try Data([1, 2, 3, 4, 5]).write(to: staged.appendingPathComponent("Audio/a.m4a"))
        try Data([1, 2]).write(to: layout.audioDirectory.appendingPathComponent("a.m4a"))
        try Data([7]).write(to: staged.appendingPathComponent("library.sqlite"))
        try Data([1]).write(to: layout.restoreReadyURL)
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        let result: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout, defaults: defaults)
        guard case .applied(let moved, _, _, _) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(moved, 1)
        XCTAssertEqual(try Data(contentsOf: layout.audioDirectory.appendingPathComponent("a.m4a")), Data([1, 2, 3, 4, 5]))
        XCTAssertEqual(try Data(contentsOf: layout.databaseURL), Data([7]), "no live database before: the staged one moves in")
    }

    func testTheDatabaseIsSwappedInPlaceAndTheOldWriteAheadFilesGo() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        try FileManager.default.createDirectory(at: layout.restoreDirectory, withIntermediateDirectories: true)
        try Data([4, 4, 4]).write(to: layout.restoreDirectory.appendingPathComponent("library.sqlite"))
        try Data([9]).write(to: layout.databaseURL)
        try Data([9]).write(to: layout.root.appendingPathComponent("sonance.sqlite-wal"))
        try Data([9]).write(to: layout.root.appendingPathComponent("sonance.sqlite-shm"))
        try Data([1]).write(to: layout.restoreReadyURL)
        let result: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout)
        guard case .applied(_, _, let replaced, _) = result else { return XCTFail("\(result)") }
        XCTAssertTrue(replaced)
        XCTAssertEqual(try Data(contentsOf: layout.databaseURL), Data([4, 4, 4]))
        let rest: [String] = try FileManager.default.contentsOfDirectory(atPath: layout.root.path(percentEncoded: false))
        XCTAssertFalse(rest.contains { (name: String) -> Bool in name.hasPrefix("sonance.sqlite-") }, "\(rest)")
    }

    /// Killed between the parking of the write-ahead files and the swap, then again before the swap could be tried: the old
    /// database opens with its last changes.
    func testParkedWriteAheadFilesComeBackWhileTheSwapIsPending() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        try FileManager.default.createDirectory(at: layout.restoreDirectory, withIntermediateDirectories: true)
        // An empty staged database: the apply stops before the swap.
        try Data().write(to: layout.restoreDirectory.appendingPathComponent("library.sqlite"))
        try Data([1]).write(to: layout.restoreReadyURL)
        try Data([9]).write(to: layout.databaseURL)
        let wal: URL = layout.root.appendingPathComponent("sonance.sqlite-wal")
        let shm: URL = layout.root.appendingPathComponent("sonance.sqlite-shm")
        try Data([5]).write(to: layout.root.appendingPathComponent("sonance.sqlite-wal.parked"))
        try Data([6]).write(to: layout.root.appendingPathComponent("sonance.sqlite-shm.parked"))
        try Data([7]).write(to: shm)
        XCTAssertEqual(RestoreApplier.applyPendingRestoreIfAny(layout: layout), .failed(step: "database"))
        XCTAssertEqual(try Data(contentsOf: wal), Data([5]))
        XCTAssertEqual(try Data(contentsOf: shm), Data([7]), "the file in place is newer than the parked one")
        XCTAssertFalse(exists(layout.root.appendingPathComponent("sonance.sqlite-wal.parked")))
        XCTAssertFalse(exists(layout.root.appendingPathComponent("sonance.sqlite-shm.parked")))
    }

    func testParkedWriteAheadFilesGoOnceTheDatabaseIsSwapped() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        let parked: URL = layout.root.appendingPathComponent("sonance.sqlite-wal.parked")
        try Data([4, 4]).write(to: layout.databaseURL)
        // Killed right after the swap: the staging is still there, without its database.
        try FileManager.default.createDirectory(at: layout.restoreDirectory, withIntermediateDirectories: true)
        try Data([1]).write(to: layout.restoreReadyURL)
        try Data([9]).write(to: parked)
        let result: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout)
        guard case .applied(_, _, let replaced, _) = result else { return XCTFail("\(result)") }
        XCTAssertFalse(replaced)
        XCTAssertFalse(exists(parked))
        // Left behind by an older version: no restore waits any more.
        try Data([9]).write(to: parked)
        XCTAssertEqual(RestoreApplier.applyPendingRestoreIfAny(layout: layout), .nothingPending)
        XCTAssertFalse(exists(parked))
        XCTAssertFalse(exists(layout.root.appendingPathComponent("sonance.sqlite-wal")))
        XCTAssertEqual(try Data(contentsOf: layout.databaseURL), Data([4, 4]))
    }

    func testSettingsAreAppliedFromTheWhitelistOnly() throws {
        let layout: LibraryLayout = LibraryLayout(root: restored)
        try FileManager.default.createDirectory(at: layout.restoreDirectory, withIntermediateDirectories: true)
        let document: BackupSettingsDocument = BackupSettingsDocument(
            bools: [BackupSettings.equalizerEnabledKey: false, "diag.hud": true],
            strings: [BackupSettings.equalizerPresetKey: "custom", "diag.sentinel": "x"])
        try Data(try XCTUnwrap(document.encoded())).write(to: layout.restoreDirectory.appendingPathComponent("settings.json"))
        try Data([1]).write(to: layout.restoreReadyURL)
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        RestoreApplier.applyPendingSettingsEarly(layout: layout, defaults: defaults)
        XCTAssertEqual(defaults.object(forKey: BackupSettings.equalizerEnabledKey) as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: BackupSettings.equalizerPresetKey), "custom")
        XCTAssertNil(defaults.object(forKey: "diag.hud"))
        XCTAssertNil(defaults.string(forKey: "diag.sentinel"))
        XCTAssertTrue(exists(layout.restoreDirectory), "the early step only writes preferences")
    }

    /// The settings removed in slice 10.1, as IPA #66 writes them, with values other than the defaults of then.
    private static let removedSettings: BackupSettingsDocument = BackupSettingsDocument(
        bools: [
            "sound.evenVolume": true, "turntable.slip": true, "turntable.lockedGroove": false, "disc.groove": false,
            "disc.patina": false, "metadata.online": false, "metadata.musicbrainz": false, "metadata.itunes": false,
            "metadata.coverart": false, "metadata.wikimedia": false, "metadata.lrclib": false, "metadata.archive": false,
        ],
        strings: ["theme": "crema", "disc.pressingMode": "classic", "lockscreen.buttons": "tenSeconds"],
        numberLists: ["turntable.startSeconds": [2.5], "turntable.brakeSeconds": [0]])

    /// A backup with settings of an older version restores; removed keys are ignored.
    func testABackupWithSettingsOfAnOlderVersionRestoresAndRemovedKeysAreIgnored() async throws {
        var old: BackupSettingsDocument = Self.removedSettings
        let removedKeys: [String] = Array(old.bools.keys) + Array(old.strings.keys) + Array(old.numberLists.keys)
        XCTAssertEqual(removedKeys.count, 17)
        let gains: [Double] = [6, 0, 0, 0, 0, 0, 0, 0, 0, -3.5]
        old.bools["sound.eq.enabled"] = true
        old.strings["sound.eq.preset"] = "custom"
        old.numberLists["sound.eq.custom"] = gains
        old.numberLists["sound.eq.preamp"] = [-2]
        old.numberLists["sound.crossfadeSeconds"] = [4]
        let oldJSON: Data = Data(try XCTUnwrap(old.encoded()))

        // A complete backup with the settings file of the older release in it.
        let importer: Importer = try await filledImporter()
        _ = try await BackupEngine.export(
            request(includeAudio: true), layout: LibraryLayout(root: library), store: importer.store,
            progress: { (_: BackupProgress) -> Void in })
        let folder: URL = try backupFolder()
        try oldJSON.write(to: folder.appendingPathComponent("settings.json"))
        guard case .ok = await BackupEngine.inspect(backup: folder, latestSchema: 1000) else {
            return XCTFail("a backup of an older version must inspect ok")
        }
        let layout: LibraryLayout = LibraryLayout(root: restored)
        _ = try await BackupEngine.stage(
            from: folder, layout: layout, latestSchema: 1000, progress: { (_: BackupProgress) -> Void in })
        let stagedURL: URL = layout.restoreDirectory.appendingPathComponent("settings.json")
        let staged: BackupSettingsDocument = try XCTUnwrap(
            BackupSettingsDocument.parse([UInt8](try Data(contentsOf: stagedURL))))
        XCTAssertEqual(staged.bools, ["sound.eq.enabled": true], "staging keeps the settings of this version only")

        // The whole file again, as when the older release staged the restore and the app was updated before the relaunch.
        try oldJSON.write(to: stagedURL)
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        RestoreApplier.applyPendingSettingsEarly(layout: layout, defaults: defaults)
        let result: RestoreApplyResult = RestoreApplier.applyPendingRestoreIfAny(layout: layout, defaults: defaults)
        guard case .applied(let moved, _, let databaseReplaced, let settingsApplied) = result else {
            return XCTFail("\(result)")
        }
        XCTAssertEqual(moved, 2)
        XCTAssertTrue(databaseReplaced)
        XCTAssertTrue(settingsApplied)
        for key: String in removedKeys { XCTAssertNil(defaults.object(forKey: key), key) }
        XCTAssertEqual(defaults.object(forKey: "sound.eq.enabled") as? Bool, true)
        XCTAssertEqual(defaults.string(forKey: "sound.eq.preset"), "custom")
        XCTAssertEqual(defaults.array(forKey: "sound.eq.custom") as? [Double], gains)
        XCTAssertEqual(defaults.array(forKey: "sound.eq.preamp") as? [Double], [-2])
        XCTAssertEqual(defaults.object(forKey: "sound.crossfadeSeconds") as? Double, 4)
    }

    /// A new backup does not carry a removed setting, even when the app of before left its value on the phone.
    func testANewBackupLeavesOutTheRemovedSettings() throws {
        let source: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        for (key, value) in Self.removedSettings.bools { source.set(value, forKey: key) }
        for (key, value) in Self.removedSettings.strings { source.set(value, forKey: key) }
        for (key, value) in Self.removedSettings.numberLists { source.set(value[0], forKey: key) }
        XCTAssertTrue(BackupSettings.currentDocument(source).isEmpty)
    }

    @MainActor
    func testWhitelistKeysMatchTheRealPreferenceKeys() {
        XCTAssertEqual(BackupSettings.themePressingKey, ThemeStore.pressingKey)
        XCTAssertEqual(BackupSettings.equalizerEnabledKey, EqualizerModel.enabledKey)
        XCTAssertEqual(BackupSettings.equalizerPresetKey, EqualizerModel.presetKey)
        XCTAssertEqual(BackupSettings.equalizerCustomKey, EqualizerModel.customKey)
        XCTAssertEqual(BackupSettings.equalizerPreampKey, EqualizerModel.preampKey)
        XCTAssertEqual(BackupSettings.crossfadeKey, SoundSection.crossfadeKey)
        XCTAssertEqual(BackupSettings.evenVolumeKey, LoudnessCoordinator.key)
        XCTAssertEqual(BackupSettings.analogKey, AnalogModel.key)
        XCTAssertFalse(BackupSettings.stringKeys.contains(BackupCoordinator.lastBackupKey))
    }

    func testSoundSettingsSurviveABackup() throws {
        let source: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        let gains: [Double] = [6, 0, 0, 0, 0, 0, 0, 0, 0, -3.5]
        source.set(true, forKey: BackupSettings.equalizerEnabledKey)
        source.set("custom", forKey: BackupSettings.equalizerPresetKey)
        source.set(gains, forKey: BackupSettings.equalizerCustomKey)
        source.set(4.0, forKey: BackupSettings.crossfadeKey)
        source.set(true, forKey: BackupSettings.evenVolumeKey)
        source.set(true, forKey: BackupSettings.analogKey)
        let json: [UInt8] = try XCTUnwrap(BackupSettings.currentJSON(source))
        let document: BackupSettingsDocument = try XCTUnwrap(BackupSettingsDocument.parse(json))
        let target: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-backup-tests-\(UUID().uuidString)"))
        BackupSettings.apply(document, to: target)
        XCTAssertEqual(target.object(forKey: BackupSettings.equalizerEnabledKey) as? Bool, true)
        XCTAssertEqual(target.string(forKey: BackupSettings.equalizerPresetKey), "custom")
        XCTAssertEqual(target.array(forKey: BackupSettings.equalizerCustomKey) as? [Double], gains)
        XCTAssertEqual(target.object(forKey: BackupSettings.crossfadeKey) as? Double, 4)
        XCTAssertEqual(target.object(forKey: BackupSettings.evenVolumeKey) as? Bool, true)
        XCTAssertEqual(target.object(forKey: BackupSettings.analogKey) as? Bool, true)
    }
}

private enum BackupTestError: Error {
    case fixture
}

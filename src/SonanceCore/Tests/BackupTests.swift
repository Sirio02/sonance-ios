import SonanceCore
import XCTest

/// Backup manifest, validation, folder naming, restore plan and settings document (slice 4.5, ADR 0033). Every name
/// is invented.
final class BackupTests: XCTestCase {
    private let latest: Int = 4

    private func manifest(
        includesAudio: Bool = true,
        schema: Int = 4,
        audio: [BackupFileEntry] = [BackupFileEntry(name: "aaaa1111.m4a", bytes: 1000), BackupFileEntry(name: "bbbb2222.mp3", bytes: 2000)],
        covers: [BackupFileEntry] = [BackupFileEntry(name: "1-abcdef-e.jpg", bytes: 300)]
    ) -> BackupManifest {
        return BackupManifest(
            appVersion: "0.1.0", build: "36", schema: schema, createdAt: 1_765_000_000_000,
            trackCount: 2, albumCount: 1, artistCount: 1, includesAudio: includesAudio,
            audioFiles: includesAudio ? audio : [], coverFiles: covers)
    }

    private func fullListing(_ manifest: BackupManifest) -> [String: Int64] {
        var listing: [String: Int64] = [BackupValidator.databaseEntry: 4096, BackupValidator.settingsEntry: 80]
        for entry: BackupFileEntry in manifest.audioFiles { listing[BackupValidator.audioKey(entry.name)] = entry.bytes }
        for entry: BackupFileEntry in manifest.coverFiles { listing[BackupValidator.coverKey(entry.name)] = entry.bytes }
        return listing
    }

    // MARK: - Manifest

    func testManifestRoundTripsThroughJSON() throws {
        let original: BackupManifest = manifest()
        let bytes: [UInt8] = try XCTUnwrap(original.encoded())
        XCTAssertEqual(BackupManifest.parse(bytes), original)
        let text: String = String(decoding: bytes, as: UTF8.self)
        for key: String in ["format", "appVersion", "build", "schema", "createdAt", "trackCount", "albumCount",
                            "artistCount", "includesAudio", "audioFiles", "coverFiles"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        XCTAssertEqual(original.listedBytes, 3300)
        XCTAssertEqual(original.listedFileCount, 3)
    }

    func testManifestParseNeverTrapsOnTruncationOrRandomBytes() throws {
        let bytes: [UInt8] = try XCTUnwrap(manifest().encoded())
        for length in stride(from: 0, to: bytes.count, by: 7) {
            XCTAssertNil(BackupManifest.parse(Array(bytes.prefix(length))), "a truncated manifest must not parse (\(length))")
        }
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        for _ in 0..<300 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let count: Int = Int(state >> 58) + Int(state >> 33) % 400
            var noise: [UInt8] = []
            for _ in 0..<count {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                noise.append(UInt8(truncatingIfNeeded: state >> 40))
            }
            _ = BackupManifest.parse(noise)
        }
        XCTAssertNil(BackupManifest.parse([]))
        XCTAssertNil(BackupManifest.parse(Array("{}".utf8)))
        XCTAssertNil(BackupManifest.parse(Array("[1,2,3]".utf8)))
        // A flipped byte inside the JSON either fails to parse or parses to something else, never traps.
        for index in 0..<bytes.count {
            var damaged: [UInt8] = bytes
            damaged[index] = damaged[index] ^ 0x5A
            _ = BackupManifest.parse(damaged)
        }
    }

    func testAnOversizedManifestIsNotRead() {
        let big: [UInt8] = [UInt8](repeating: 0x20, count: BackupManifest.maximumEncodedBytes + 1)
        XCTAssertNil(BackupManifest.parse(big))
    }

    func testAHugeSizeInTheJSONDoesNotOverflowTheTotal() {
        let big: BackupManifest = manifest(
            audio: [BackupFileEntry(name: "a.m4a", bytes: Int64.max), BackupFileEntry(name: "b.m4a", bytes: Int64.max)], covers: [])
        XCTAssertEqual(big.listedBytes, Int64.max)
    }

    // MARK: - Validation

    func testACompleteBackupIsOK() {
        let value: BackupManifest = manifest()
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: fullListing(value), latestSchema: latest), .ok)
    }

    func testABackupWithoutAudioIsOKWithoutAudioFiles() {
        let value: BackupManifest = manifest(includesAudio: false)
        XCTAssertTrue(value.audioFiles.isEmpty)
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: fullListing(value), latestSchema: latest), .ok)
    }

    func testNoManifestIsIncomplete() {
        XCTAssertEqual(BackupValidator.validate(manifest: nil, listing: [BackupValidator.databaseEntry: 10], latestSchema: latest), .incomplete)
        XCTAssertEqual(BackupValidator.validate(manifest: nil, listing: [:], latestSchema: latest), .incomplete)
    }

    func testAnUnknownFormatIsRefused() {
        var value: BackupManifest = manifest()
        value.format = 2
        XCTAssertEqual(
            BackupValidator.validate(manifest: value, listing: fullListing(value), latestSchema: latest), .unknownFormat(found: 2))
        value.format = 0
        XCTAssertEqual(
            BackupValidator.validate(manifest: value, listing: fullListing(value), latestSchema: latest), .unknownFormat(found: 0))
    }

    func testANewerSchemaIsRefusedAndAnOlderOneIsFine() {
        let newer: BackupManifest = manifest(schema: 5)
        XCTAssertEqual(
            BackupValidator.validate(manifest: newer, listing: fullListing(newer), latestSchema: latest),
            .newerSchema(found: 5, supported: 4))
        let older: BackupManifest = manifest(schema: 2)
        XCTAssertEqual(BackupValidator.validate(manifest: older, listing: fullListing(older), latestSchema: latest), .ok)
    }

    func testMissingFilesAreCounted() {
        let value: BackupManifest = manifest()
        var listing: [String: Int64] = fullListing(value)
        listing[BackupValidator.audioKey("aaaa1111.m4a")] = nil
        listing[BackupValidator.coverKey("1-abcdef-e.jpg")] = nil
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: listing, latestSchema: latest), .missingFile(count: 2))
    }

    func testAMissingOrEmptyDatabaseIsMissing() {
        let value: BackupManifest = manifest()
        var listing: [String: Int64] = fullListing(value)
        listing[BackupValidator.databaseEntry] = nil
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: listing, latestSchema: latest), .missingFile(count: 1))
        listing[BackupValidator.databaseEntry] = 0
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: listing, latestSchema: latest), .missingFile(count: 1))
    }

    func testSizeMismatchesAreCountedAndMissingWinsOverMismatch() {
        let value: BackupManifest = manifest()
        var listing: [String: Int64] = fullListing(value)
        listing[BackupValidator.audioKey("aaaa1111.m4a")] = 999
        listing[BackupValidator.audioKey("bbbb2222.mp3")] = 2001
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: listing, latestSchema: latest), .sizeMismatch(count: 2))
        listing[BackupValidator.coverKey("1-abcdef-e.jpg")] = nil
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: listing, latestSchema: latest), .missingFile(count: 1))
    }

    func testExtraFilesInTheFolderAreIgnored() {
        let value: BackupManifest = manifest()
        var listing: [String: Int64] = fullListing(value)
        listing[BackupValidator.audioKey("zzzz9999.m4a")] = 5
        listing["notes.txt"] = 3
        XCTAssertEqual(BackupValidator.validate(manifest: value, listing: listing, latestSchema: latest), .ok)
    }

    func testUnsafeNamesAndOddManifestsAreInvalid() {
        for bad: String in ["../x.m4a", "a/b.m4a", "a\\b.m4a", "", ".hidden", "..", "a b.m4a", "caf\u{00E9}.m4a", "x\u{0}.m4a"] {
            let value: BackupManifest = manifest(audio: [BackupFileEntry(name: bad, bytes: 1)])
            XCTAssertEqual(
                BackupValidator.validate(manifest: value, listing: fullListing(value), latestSchema: latest), .invalidManifest,
                "name \(bad.debugDescription)")
        }
        let repeated: BackupManifest = manifest(audio: [BackupFileEntry(name: "a.m4a", bytes: 1), BackupFileEntry(name: "a.m4a", bytes: 1)])
        XCTAssertEqual(BackupValidator.validate(manifest: repeated, listing: fullListing(repeated), latestSchema: latest), .invalidManifest)
        let negative: BackupManifest = manifest(audio: [BackupFileEntry(name: "a.m4a", bytes: -1)])
        XCTAssertEqual(BackupValidator.validate(manifest: negative, listing: fullListing(negative), latestSchema: latest), .invalidManifest)
        var zeroSchema: BackupManifest = manifest()
        zeroSchema.schema = 0
        XCTAssertEqual(BackupValidator.validate(manifest: zeroSchema, listing: fullListing(zeroSchema), latestSchema: latest), .invalidManifest)
        var negativeCount: BackupManifest = manifest()
        negativeCount.trackCount = -1
        XCTAssertEqual(
            BackupValidator.validate(manifest: negativeCount, listing: fullListing(negativeCount), latestSchema: latest), .invalidManifest)
        var audioWhileOff: BackupManifest = manifest()
        audioWhileOff.includesAudio = false
        XCTAssertEqual(
            BackupValidator.validate(manifest: audioWhileOff, listing: fullListing(audioWhileOff), latestSchema: latest), .invalidManifest)
    }

    func testSafeFileNames() {
        XCTAssertTrue(BackupValidator.isSafeFileName("0123456789abcdef.m4a"))
        XCTAssertTrue(BackupValidator.isSafeFileName("12-abc123-e.jpg"))
        XCTAssertTrue(BackupValidator.isSafeFileName("a_B-c.D"))
        XCTAssertFalse(BackupValidator.isSafeFileName(String(repeating: "a", count: 201)))
        XCTAssertTrue(BackupValidator.isSafeFileName(String(repeating: "a", count: 200)))
    }

    // MARK: - Naming

    func testFolderNameFromComponents() {
        XCTAssertEqual(BackupNaming.folderName(year: 2026, month: 12, day: 11, hour: 14, minute: 30), "Sonance backup 2026-12-11 14.30")
        XCTAssertEqual(BackupNaming.folderName(year: 2027, month: 1, day: 2, hour: 3, minute: 4), "Sonance backup 2027-01-02 03.04")
        // Out-of-range components are clamped: always a valid name.
        XCTAssertEqual(BackupNaming.folderName(year: -5, month: 99, day: -1, hour: 100, minute: 61), "Sonance backup 0000-99-00 99.61")
    }

    func testBackupFolderNamesAreRecognizedIgnoringCase() {
        XCTAssertTrue(BackupNaming.isBackupFolderName("Sonance backup 2026-12-11 14.30"))
        XCTAssertTrue(BackupNaming.isBackupFolderName("sonance BACKUP old"))
        XCTAssertTrue(BackupNaming.isBackupFolderName("Sonance backup"))
        XCTAssertFalse(BackupNaming.isBackupFolderName("My Sonance backup"))
        XCTAssertFalse(BackupNaming.isBackupFolderName("Sonance"))
    }

    func testUniqueFolderNameAddsACounter() {
        let base: String = "Sonance backup 2026-12-11 14.30"
        XCTAssertEqual(BackupNaming.uniqueFolderName(base, existing: []), base)
        XCTAssertEqual(BackupNaming.uniqueFolderName(base, existing: [base]), base + " (2)")
        XCTAssertEqual(BackupNaming.uniqueFolderName(base, existing: [base, base + " (2)"]), base + " (3)")
        XCTAssertEqual(BackupNaming.uniqueFolderName(base, existing: [base.uppercased()]), base + " (2)")
    }

    // MARK: - Restore plan

    private func listing(
        staged: [String: Int64], live: [String: Int64], covers: Bool = true, database: Bool = true, settings: Bool = true
    ) -> RestoreListing {
        return RestoreListing(
            stagedAudio: staged, libraryAudio: live, hasStagedCovers: covers, hasStagedDatabase: database,
            hasStagedSettings: settings)
    }

    func testThePlanMovesWhatTheLibraryLacksAndSkipsWhatIsThereWithTheSameSize() {
        let plan: RestorePlan = RestorePlanner.plan(listing(
            staged: ["b.m4a": 20, "a.m4a": 10, "c.mp3": 30], live: ["b.m4a": 20, "x.m4a": 5]))
        XCTAssertEqual(plan.audioToMove, ["a.m4a", "c.mp3"])
        XCTAssertEqual(plan.audioToReplace, [])
        XCTAssertEqual(plan.audioAlreadyPresent, ["b.m4a"])
        XCTAssertTrue(plan.replaceCovers)
        XCTAssertTrue(plan.replaceDatabase)
        XCTAssertTrue(plan.applySettings)
        XCTAssertFalse(plan.isEmpty)
    }

    func testAStagedFileReplacesALiveFileOfAnotherSize() {
        // The live file is truncated: staging copied the good one because the sizes differed.
        let plan: RestorePlan = RestorePlanner.plan(listing(
            staged: ["a.m4a": 100, "b.m4a": 50], live: ["a.m4a": 40, "b.m4a": 50]))
        XCTAssertEqual(plan.audioToMove, ["a.m4a"])
        XCTAssertEqual(plan.audioToReplace, ["a.m4a"])
        XCTAssertEqual(plan.audioAlreadyPresent, ["b.m4a"])
    }

    func testReplanningAfterAKillGivesTheRemainingSteps() {
        // First run moved a.m4a, then died: the staged folder lost a.m4a and the library gained it.
        let afterKill: RestorePlan = RestorePlanner.plan(listing(staged: ["c.mp3": 3], live: ["a.m4a": 1, "b.m4a": 2]))
        XCTAssertEqual(afterKill.audioToMove, ["c.mp3"])
        // A run that finished everything but the cleanup has nothing left.
        let done: RestorePlan = RestorePlanner.plan(listing(
            staged: [:], live: ["a.m4a": 1], covers: false, database: false, settings: false))
        XCTAssertTrue(done.isEmpty)
    }

    func testThePlanIgnoresUnsafeStagedNames() {
        let plan: RestorePlan = RestorePlanner.plan(listing(
            staged: ["../evil.m4a": 1, "ok.m4a": 1, ".hidden": 1, "a/b": 1], live: [:],
            covers: false, database: false, settings: false))
        XCTAssertEqual(plan.audioToMove, ["ok.m4a"])
        XCTAssertFalse(plan.replaceCovers)
        XCTAssertFalse(plan.replaceDatabase)
    }

    // MARK: - Space

    func testSpaceCheck() {
        XCTAssertTrue(BackupSpace.hasRoom(required: 1_000, available: nil))
        XCTAssertTrue(BackupSpace.hasRoom(required: 1_000, available: 1_000 + BackupSpace.reserveBytes))
        XCTAssertFalse(BackupSpace.hasRoom(required: 1_000, available: 1_000 + BackupSpace.reserveBytes - 1))
        XCTAssertFalse(BackupSpace.hasRoom(required: Int64.max, available: Int64.max))
        XCTAssertTrue(BackupSpace.hasRoom(required: -5, available: BackupSpace.reserveBytes))
    }

    // MARK: - Settings document

    func testSettingsDocumentRoundTripAndWhitelist() throws {
        let document: BackupSettingsDocument = BackupSettingsDocument(
            bools: ["metadata.online": false, "evil.flag": true],
            strings: ["theme": "aura", "diag.sentinel": "secret"],
            numberLists: ["theme.pressing": [1, 0.5, 0.1, 200], "other": [1]])
        let kept: BackupSettingsDocument = document.sanitized(
            allowedBools: ["metadata.online"], allowedStrings: ["theme"], allowedNumberLists: ["theme.pressing"])
        XCTAssertEqual(kept.bools, ["metadata.online": false])
        XCTAssertEqual(kept.strings, ["theme": "aura"])
        XCTAssertEqual(kept.numberLists, ["theme.pressing": [1, 0.5, 0.1, 200]])
        let bytes: [UInt8] = try XCTUnwrap(kept.encoded())
        XCTAssertEqual(BackupSettingsDocument.parse(bytes), kept)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("secret"))
    }

    func testSettingsSanitizingDropsOversizedAndNonFiniteValues() {
        let document: BackupSettingsDocument = BackupSettingsDocument(
            strings: ["theme": String(repeating: "x", count: BackupSettingsDocument.maximumStringLength + 1)],
            numberLists: ["a": [1, Double.nan], "b": [Double.infinity], "c": [Double](repeating: 1, count: 65), "d": [1, 2]])
        let kept: BackupSettingsDocument = document.sanitized(
            allowedBools: [], allowedStrings: ["theme"], allowedNumberLists: ["a", "b", "c", "d"])
        XCTAssertTrue(kept.strings.isEmpty)
        XCTAssertEqual(kept.numberLists, ["d": [1, 2]])
    }

    func testSettingsParseRefusesBadInput() throws {
        XCTAssertNil(BackupSettingsDocument.parse([]))
        XCTAssertNil(BackupSettingsDocument.parse(Array("not json".utf8)))
        var future: BackupSettingsDocument = BackupSettingsDocument()
        future.format = 9
        let bytes: [UInt8] = try XCTUnwrap(future.encoded())
        XCTAssertNil(BackupSettingsDocument.parse(bytes))
        let good: [UInt8] = try XCTUnwrap(BackupSettingsDocument(strings: ["theme": "notte"]).encoded())
        for length in stride(from: 0, to: good.count, by: 5) {
            XCTAssertNil(BackupSettingsDocument.parse(Array(good.prefix(length))))
        }
    }
}

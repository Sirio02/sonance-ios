import SonanceCore
import XCTest

/// Import path rules, partial key and compilation rule (slice 4.2). Every name is invented.
final class ImportCandidateTests: XCTestCase {
    private let system: [String] = ImportCandidate.documentsSystemFolders

    // MARK: - Classification

    func testAudioExtensionsAreCaseInsensitive() {
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album One/01 Alpha.M4A"), .audio("m4a"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.Mp3"), .audio("mp3"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.FLAC"), .audio("flac"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.wav"), .audio("wav"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.aif"), .audio("aif"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.AIFF"), .audio("aiff"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.caf"), .audio("caf"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a.b.c.mp3"), .audio("mp3"))
    }

    func testHiddenAppleDoubleAndFinderFilesAreSkipped() {
        XCTAssertEqual(ImportCandidate.classify(relativePath: ".DS_Store"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/._01 Alpha.m4a"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/.hidden.m4a"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: ".trash/Album/a.m4a"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "../escape.m4a"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "__MACOSX/Album/a.m4a"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/Thumbs.db"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/desktop.ini"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "$RECYCLE.BIN/x/a.m4a"), .skip)
    }

    func testTheAppsOwnFoldersAreSkippedOnlyWhenExcluded() {
        for folder: String in ["Logs/sonance.log", "Diagnostics/report.m4a", "Inbox/a.m4a", "logs/a.mp3", "INBOX/b.flac"] {
            XCTAssertEqual(ImportCandidate.classify(relativePath: folder, excludedTopLevelFolders: system), .skip, folder)
        }
        // The same names are ordinary folders in a picked folder.
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Inbox/a.m4a"), .audio("m4a"))
        // Only the top level counts.
        XCTAssertEqual(
            ImportCandidate.classify(relativePath: "Music/Logs/a.m4a", excludedTopLevelFolders: system), .audio("m4a"))
        // A file that is called like a system folder is a file, not a folder.
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Logs", excludedTopLevelFolders: system), .unsupported)
        // A parameter replaces the list.
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Skipme/a.m4a", excludedTopLevelFolders: ["skipme"]), .skip)
    }

    func testBackupFoldersAreSkippedByPrefixAndTheCorpusFileSilently() {
        let prefixes: [String] = ImportCandidate.documentsSystemFolderPrefixes
        XCTAssertEqual(prefixes, ["Sonance backup"])
        for path: String in [
            "Sonance backup 2026-12-11 14.30/Audio/aaaa.m4a", "sonance BACKUP x/manifest.json",
            "Sonance backup/library.sqlite", "SONANCE BACKUP 2026-12-11 14.30 (2)/Covers/c.jpg",
        ] {
            XCTAssertEqual(
                ImportCandidate.classify(
                    relativePath: path, excludedTopLevelFolders: system, excludedTopLevelFolderPrefixes: prefixes),
                .skip, path)
        }
        // Only a top-level folder that starts with the prefix; without the parameter nothing changes.
        XCTAssertEqual(
            ImportCandidate.classify(
                relativePath: "Music/Sonance backup/a.m4a", excludedTopLevelFolders: system,
                excludedTopLevelFolderPrefixes: prefixes),
            .audio("m4a"))
        XCTAssertEqual(
            ImportCandidate.classify(
                relativePath: "My Sonance backup/a.m4a", excludedTopLevelFolders: system,
                excludedTopLevelFolderPrefixes: prefixes),
            .audio("m4a"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Sonance backup 1/a.m4a"), .audio("m4a"))
        // A file (not a folder) that starts with the words is not excluded by the folder rule.
        XCTAssertEqual(
            ImportCandidate.classify(
                relativePath: "Sonance backup notes.txt", excludedTopLevelFolders: system,
                excludedTopLevelFolderPrefixes: prefixes),
            .unsupported)
        XCTAssertTrue(ImportCandidate.isExcludedTopLevelFolder("Logs", folders: system, prefixes: prefixes))
        XCTAssertTrue(ImportCandidate.isExcludedTopLevelFolder("sonance backup", folders: system, prefixes: prefixes))
        XCTAssertFalse(ImportCandidate.isExcludedTopLevelFolder("Backup", folders: system, prefixes: prefixes))
        XCTAssertFalse(ImportCandidate.isExcludedTopLevelFolder("Anything", folders: [], prefixes: [""]))
        // The corpus file of the Diagnostics measurement: skipped silently, never an Inbox entry.
        XCTAssertEqual(ImportCandidate.classify(relativePath: "sonance-corpus.tsv"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Sub/Corpus.TSV"), .skip)
    }

    func testOtherFilesAreUnsupportedAndSideFilesAreSkipped() {
        XCTAssertEqual(ImportCandidate.classify(relativePath: "notes.txt"), .unsupported)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "voice.ogg"), .unsupported)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "voice.OPUS"), .unsupported)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "noextension"), .unsupported)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "trailingdot."), .unsupported)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/cover.JPG"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/list.m3u8"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/rip.cue"), .skip)
    }

    func testEmptyAndOddPathsDoNotTrap() {
        XCTAssertEqual(ImportCandidate.classify(relativePath: ""), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "/"), .skip)
        XCTAssertEqual(ImportCandidate.classify(relativePath: "//a.m4a"), .audio("m4a"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "a//b///c.mp3"), .audio("mp3"))
        XCTAssertEqual(ImportCandidate.classify(relativePath: "Album/"), .unsupported)
    }

    func testRandomPathsNeverTrap() {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let alphabet: [Character] = Array("ab./_$ \u{00E9}\u{0301}m4aflc3pw")
        for _ in 0..<2000 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let length: Int = Int((state >> 33) % 24)
            var text: String = ""
            for _ in 0..<length {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                text.append(alphabet[Int((state >> 33) % UInt64(alphabet.count))])
            }
            _ = ImportCandidate.classify(relativePath: text, excludedTopLevelFolders: system)
            _ = ImportPath.folder(of: text)
            _ = ImportPath.fileName(of: text)
            _ = ImportCandidate.fileExtension(of: text)
        }
    }

    func testPathHelpers() {
        XCTAssertEqual(ImportPath.folder(of: "A/B/c.m4a"), "A/B")
        XCTAssertEqual(ImportPath.folder(of: "c.m4a"), "")
        XCTAssertEqual(ImportPath.folder(of: ""), "")
        XCTAssertEqual(ImportPath.fileName(of: "A/B/c.m4a"), "c.m4a")
        XCTAssertEqual(ImportPath.fileName(of: "c.m4a"), "c.m4a")
        XCTAssertEqual(ImportPath.fileName(of: ""), "")
        XCTAssertEqual(ImportCandidate.fileExtension(of: "x.TAR.Gz"), "gz")
        XCTAssertNil(ImportCandidate.fileExtension(of: ".bashrc"))
    }

    func testSystemInboxDetection() {
        XCTAssertTrue(ImportPath.isInSystemInbox(pathComponents: ["/", "var", "App", "Documents", "Inbox", "a.m4a"]))
        XCTAssertTrue(ImportPath.isInSystemInbox(pathComponents: ["/", "x", "documents", "INBOX", "sub", "a.m4a"]))
        XCTAssertFalse(ImportPath.isInSystemInbox(pathComponents: ["/", "x", "Documents", "Inbox"]), "the folder itself")
        XCTAssertFalse(ImportPath.isInSystemInbox(pathComponents: ["/", "x", "Documents", "Music", "a.m4a"]))
        XCTAssertFalse(ImportPath.isInSystemInbox(pathComponents: ["/", "x", "Inbox", "Documents", "a.m4a"]))
        XCTAssertFalse(ImportPath.isInSystemInbox(pathComponents: []))
    }

    func testSourceKindRawValuesAreStable() {
        XCTAssertEqual(ImportSourceKind.folder.rawValue, "folder")
        XCTAssertEqual(ImportSourceKind.files.rawValue, "files")
        XCTAssertEqual(ImportSourceKind.openedURL.rawValue, "opened")
        XCTAssertEqual(ImportSourceKind.documentsInbox.rawValue, "inbox")
    }

    // MARK: - Partial key

    private let digest: String = String(repeating: "ab", count: 32)

    func testPartialKeyCanonicalRoundTrip() {
        guard let key: PartialKey = PartialKey(size: 123_456, digestHex: digest) else {
            XCTFail("valid key")
            return
        }
        XCTAssertEqual(key.canonical, "123456:" + digest)
        XCTAssertEqual(PartialKey(canonical: key.canonical), key)
        XCTAssertEqual(PartialKey(size: 0, digestHex: digest)?.canonical, "0:" + digest)
    }

    func testPartialKeyRejectsMalformedInput() {
        XCTAssertNil(PartialKey(size: -1, digestHex: digest))
        XCTAssertNil(PartialKey(size: 1, digestHex: String(digest.dropLast())))
        XCTAssertNil(PartialKey(size: 1, digestHex: digest + "0"))
        XCTAssertNil(PartialKey(size: 1, digestHex: digest.uppercased()))
        XCTAssertNil(PartialKey(size: 1, digestHex: String(repeating: "g", count: 64)))
        for text: String in [
            "", ":", "5:", ":" + digest, "-5:" + digest, "+5:" + digest, "05:" + digest, "5;" + digest,
            "9223372036854775808:" + digest, "5:" + digest + ":x", "abc:" + digest, "5 :" + digest,
        ] {
            XCTAssertNil(PartialKey(canonical: text), text)
        }
        XCTAssertNotNil(PartialKey(canonical: "9223372036854775807:" + digest))
    }

    func testPartialKeyParserSurvivesTruncationAndRandomBytes() {
        let good: String = "4096:" + digest
        var cut: String = good
        while !cut.isEmpty {
            _ = PartialKey(canonical: cut)
            cut.removeLast()
        }
        var state: UInt64 = 42
        for _ in 0..<500 {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            var scalars: String.UnicodeScalarView = String.UnicodeScalarView()
            for offset in 0..<Int((state >> 40) % 80) {
                let value: UInt32 = UInt32(truncatingIfNeeded: (state >> UInt64(offset % 32)) % 0x2FF)
                if let scalar: Unicode.Scalar = Unicode.Scalar(value) { scalars.append(scalar) }
            }
            _ = PartialKey(canonical: String(scalars))
        }
    }

    func testSampleRanges() {
        let mib: Int64 = PartialKey.sampleBytes
        XCTAssertEqual(PartialKey.sampleRanges(forSize: 0), [])
        XCTAssertEqual(PartialKey.sampleRanges(forSize: -5), [])
        XCTAssertEqual(PartialKey.sampleRanges(forSize: 1), [0..<1])
        XCTAssertEqual(PartialKey.sampleRanges(forSize: mib), [0..<mib])
        XCTAssertEqual(PartialKey.sampleRanges(forSize: 2 * mib), [0..<(2 * mib)])
        XCTAssertEqual(PartialKey.sampleRanges(forSize: 2 * mib + 1), [0..<mib, (mib + 1)..<(2 * mib + 1)])
        let huge: Int64 = Int64.max
        let ranges: [Range<Int64>] = PartialKey.sampleRanges(forSize: huge)
        XCTAssertEqual(ranges, [0..<mib, (huge - mib)..<huge])
    }

    func testHex() {
        XCTAssertEqual(Hex.encode([]), "")
        XCTAssertEqual(Hex.encode([0x00, 0x0F, 0xA0, 0xFF]), "000fa0ff")
        XCTAssertTrue(Hex.isLowercaseHex("0123456789abcdef"))
        XCTAssertFalse(Hex.isLowercaseHex(""))
        XCTAssertFalse(Hex.isLowercaseHex("ABC"))
        XCTAssertFalse(Hex.isLowercaseHex("12 4"))
    }

    // MARK: - Compilation rule

    private func track(
        _ id: Int64, folder: String = "F", album: String = "best of", tagged: Bool = false, artist: String
    ) -> CompilationCandidate {
        return CompilationCandidate(
            id: id, folderKey: folder, albumTitleKey: album, albumArtistTagPresent: tagged, primaryArtistKey: artist)
    }

    func testTwoArtistsInTheSameAlbumAndFolderFormACompilation() {
        let tracks: [CompilationCandidate] = [
            track(1, artist: "alpha"), track(2, artist: "beta"), track(3, artist: "alpha"),
        ]
        let groups: [CompilationGroup] = CompilationRule.groups(in: tracks)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.trackIDs, [1, 2, 3])
        XCTAssertEqual(groups.first?.folderKey, "F")
        XCTAssertEqual(groups.first?.albumTitleKey, "best of")
        XCTAssertEqual(CompilationRule.compilationTrackIDs(in: tracks), [1, 2, 3])
    }

    func testOneArtistIsAnOrdinaryAlbum() {
        let tracks: [CompilationCandidate] = [track(1, artist: "alpha"), track(2, artist: "alpha")]
        XCTAssertEqual(CompilationRule.groups(in: tracks), [])
    }

    func testAlbumArtistTagMeansNoCompilation() {
        let tracks: [CompilationCandidate] = [
            track(1, tagged: true, artist: "alpha"), track(2, tagged: true, artist: "beta"),
        ]
        XCTAssertEqual(CompilationRule.groups(in: tracks), [])
        // One untagged track alone does not reach two artists.
        let mixed: [CompilationCandidate] = [
            track(1, tagged: true, artist: "alpha"), track(2, artist: "beta"),
        ]
        XCTAssertEqual(CompilationRule.groups(in: mixed), [])
    }

    func testDifferentFoldersOrAlbumsAreSeparateGroups() {
        let tracks: [CompilationCandidate] = [
            track(1, folder: "A", artist: "alpha"), track(2, folder: "B", artist: "beta"),
            track(3, folder: "A", album: "other", artist: "gamma"), track(4, folder: "A", artist: "delta"),
            track(5, folder: "B", artist: "alpha"),
        ]
        let groups: [CompilationGroup] = CompilationRule.groups(in: tracks)
        XCTAssertEqual(groups.map { (group: CompilationGroup) -> String in group.folderKey + "|" + group.albumTitleKey },
                       ["A|best of", "B|best of"])
        XCTAssertEqual(groups.first?.trackIDs, [1, 4])
        XCTAssertEqual(groups.last?.trackIDs, [2, 5])
        XCTAssertEqual(CompilationRule.compilationTrackIDs(in: tracks), [1, 2, 4, 5])
    }

    func testUnknownFolderOrMissingAlbumNeverGroups() {
        let tracks: [CompilationCandidate] = [
            track(1, folder: "", artist: "alpha"), track(2, folder: "", artist: "beta"),
            track(3, album: "", artist: "alpha"), track(4, album: "", artist: "beta"),
        ]
        XCTAssertEqual(CompilationRule.groups(in: tracks), [])
    }

    func testTracksWithoutAnArtistJoinButDoNotCount() {
        let two: [CompilationCandidate] = [track(1, artist: "alpha"), track(2, artist: ""), track(3, artist: "beta")]
        XCTAssertEqual(CompilationRule.groups(in: two).first?.trackIDs, [1, 2, 3])
        let one: [CompilationCandidate] = [track(1, artist: "alpha"), track(2, artist: "")]
        XCTAssertEqual(CompilationRule.groups(in: one), [])
        XCTAssertEqual(CompilationRule.groups(in: []), [])
        XCTAssertEqual(CompilationRule.albumArtistName, "Various Artists")
    }
}

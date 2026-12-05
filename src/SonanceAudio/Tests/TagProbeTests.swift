import AVFoundation
import Foundation
import SonanceCore
import SonanceFixtures
import XCTest

@testable import SonanceAudio

/// Spike S0.5 on macOS CI: the probe runs end to end on generated fixtures. Our parser must be exact; what
/// AVFoundation and AudioToolbox return is only printed (measurement, no assertion).
final class TagProbeTests: XCTestCase {
    // MARK: Probe

    func testProbeDecodesEveryFixtureAndOurParserIsExact() async throws {
        let directory = try FixtureDirectory()
        let report: TagProbeReport = await FixtureProbe.run(directory: directory.url)

        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(report.results.count, FixtureCatalog.all.count)

        for result in report.results {
            let id: String = result.spec.id
            XCTAssertTrue(result.decode.opens, "\(id): AVAudioFile opens (\(result.decode.note))")
            XCTAssertTrue(result.decode.lengthOK, "\(id): frame length \(String(describing: result.decode.frames))")
            XCTAssertTrue(
                result.decode.injectionOK,
                "\(id): tag injection left the decoded samples identical (\(String(describing: result.decode.injectionIdentical)))")
            XCTAssertTrue(
                result.decode.bitExactOK,
                "\(id): samples bit-exact (\(String(describing: result.decode.mismatches)) differ)")

            guard let own = result.reading(.own) else {
                XCTFail("\(id): no reading by our parser")
                continue
            }
            XCTAssertTrue(own.opened, "\(id): our parser recognized the container")
            XCTAssertEqual(own.falsePositiveCount, 0, "\(id): false positives")
            for field in TagField.allCases {
                let grade: FieldGrade = own.grade(field)
                XCTAssertTrue(
                    grade == .correct || grade == .notApplicable,
                    "\(id) field \(field.rawValue): \(grade)")
            }
        }

        // Measurements: printed, never asserted.
        print("---- S0.5 probe report ----")
        for line in report.lines() { print(line) }
        print("---- AVFoundation keysSeen ----")
        for result in report.results {
            let keys: [String] = result.reading(.avFoundation)?.keysSeen ?? []
            print("\(result.spec.id): \(keys)")
        }
        print("---- AudioToolbox keysSeen ----")
        for result in report.results {
            let keys: [String] = result.reading(.audioToolbox)?.keysSeen ?? []
            print("\(result.spec.id): \(keys)")
        }
        print("---- end ----")
    }

    func testReportRendersAtMost60ColumnsForTheFixedParts() async throws {
        let directory = try FixtureDirectory()
        let report: TagProbeReport = await FixtureProbe.run(directory: directory.url)
        let lines: [String] = report.lines()
        XCTAssertFalse(lines.isEmpty)
        // Grade lines and summary tables are ours; key-name lines wrap but a single long key may exceed.
        for line in FixtureReportText.legendLines() { XCTAssertLessThanOrEqual(line.count, 60, line) }
        for result in report.results {
            for reading in result.readings {
                let gradeLine: String = FixtureReportText.padded(result.spec.id, 14)
                    + FixtureReportText.padded(reading.kind.shortLabel, 4) + FixtureReportText.gradeString(reading)
                XCTAssertLessThanOrEqual(gradeLine.count, 60, gradeLine)
                XCTAssertEqual(FixtureReportText.gradeString(reading).count, TagField.allCases.count)
            }
        }
        for line in FixtureReportText.summaryLines(report) { XCTAssertLessThanOrEqual(line.count, 60, line) }
    }

    // MARK: Real-file analysis

    func testAnalyzeReportsPresenceAndNeverAValue() async throws {
        let directory = try FixtureDirectory()
        let written: [(FixtureSpec, URL)] = try TagFixtureFactory.writeAll(to: directory.url)
        let forbidden: [String] = forbiddenStrings()

        for (spec, url) in written {
            let report: RealFileReport = await TagProbe.analyze(url: url)
            let text: String = report.lines(title: "File 1").joined(separator: "\n")
            for needle in forbidden {
                XCTAssertFalse(text.contains(needle), "\(spec.id): report contains a tag value")
            }
            XCTAssertFalse(text.contains(spec.id), "\(spec.id): report contains the file name")
            XCTAssertFalse(text.contains(directory.url.lastPathComponent), "report contains a path")
            XCTAssertEqual(report.fileExtension, spec.fileExtension)
            XCTAssertTrue(report.decodeOpens, "\(spec.id): decode opens")
            for line in report.lines(title: "File 1") { XCTAssertLessThanOrEqual(line.count, 60, line) }
        }

        guard let (spec, url) = written.first(where: { $0.0.id == "mp3-id3v23" }) else {
            XCTFail("mp3-id3v23 not written")
            return
        }
        let report: RealFileReport = await TagProbe.analyze(url: url)
        XCTAssertEqual(report.container, .id3Mpeg)
        XCTAssertTrue(report.opened[.own] ?? false)
        for field in TagField.allCases where field.isPresent(in: spec.expected) {
            XCTAssertTrue(report.isPresent(.own, field), "own parser: \(field.rawValue)")
        }
        if let seconds = report.durationSeconds {
            XCTAssertTrue((0 ... 2).contains(seconds), "duration \(seconds) s")
        } else {
            XCTFail("duration missing")
        }
        print("---- S0.5 analyze (mp3-id3v23) ----")
        for line in report.lines(title: "File 1") { print(line) }
    }

    func testAnalyzeOfAnUnreadableFileDoesNotCrash() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("garbage.bin")
        try Data([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).write(to: url)
        let report: RealFileReport = await TagProbe.analyze(url: url)
        XCTAssertEqual(report.container, .unknown)
        XCTAssertFalse(report.decodeOpens)
        XCTAssertEqual(report.fileExtension, "bin")
        let missing: RealFileReport = await TagProbe.analyze(url: directory.file("absent.mp3"))
        XCTAssertFalse(missing.opened[.own] ?? true)
        XCTAssertFalse(missing.decodeOpens)
    }

    private func forbiddenStrings() -> [String] {
        var strings: [String] = []
        let tags: TagSet = FixtureTags.full
        for value in [tags.title, tags.artist, tags.album, tags.albumArtist, tags.genre] {
            if let value = value { strings.append(value) }
        }
        // Pieces of the invented values, so that a partial leak is caught too.
        strings.append(
            contentsOf: ["Citt", "Banda", "Sintetic", "Vari Artisti", "Elettronica", "-6.54", "0.988", "City of Glass"])
        return strings
    }

    // MARK: Dispatch by magic

    func testOwnReaderDispatchesByMagicNotByExtension() throws {
        let directory = try FixtureDirectory()
        let written: [(FixtureSpec, URL)] = try TagFixtureFactory.writeAll(to: directory.url)
        let expectedContainers: [String: OwnContainer] = [
            "mp3-id3v23": .id3Mpeg, "mp3-id3v24": .id3Mpeg, "mp3-untagged": .mpegSync,
            "flac-tagged": .flac, "flac-untagged": .flac,
            "wav-info": .riffWave, "wav-info-utf8": .riffWave, "wav-id3": .riffWave, "wav-untagged": .riffWave,
            "m4a-aac": .mp4, "m4a-alac": .mp4, "m4a-untagged": .mp4,
        ]
        for (spec, url) in written {
            // Same bytes, misleading extension.
            let disguised: URL = directory.file("disguised-\(spec.id).txt")
            try Data(contentsOf: url).write(to: disguised)
            let result: TagReadResult = SystemTagReader.own(disguised)
            XCTAssertEqual(result.container, expectedContainers[spec.id], spec.id)
            for field in TagField.allCases {
                XCTAssertTrue(field.matches(result.tags, expected: spec.expected), "\(spec.id) \(field.rawValue)")
            }
        }
    }

    func testFlacBehindAnID3TagIsRecognizedAsFlac() throws {
        let flac: FixtureSpec? = FixtureCatalog.spec(id: "flac-tagged")
        guard let spec = flac, let flacBytes = FixtureCatalog.bytes(for: spec) else {
            XCTFail("flac fixture missing")
            return
        }
        let id3: [UInt8] = ID3v2Writer.build(
            tags: TagSet(title: "x"), options: ID3v2Writer.Options(version: .v23))
        var result = TagReadResult()
        SystemTagReader.parseOwn(bytes: id3 + flacBytes, into: &result)
        XCTAssertEqual(result.container, .flacWithID3)
        XCTAssertTrue(result.opened)
        for field in TagField.allCases {
            XCTAssertTrue(field.matches(result.tags, expected: spec.expected), field.rawValue)
        }
    }

    func testOwnReaderSurvivesTruncationAndRandomBytes() {
        var sources: [[UInt8]] = []
        for spec in FixtureCatalog.all {
            if let bytes = FixtureCatalog.bytes(for: spec) { sources.append(bytes) }
        }
        for source in sources {
            var length = 0
            while length < min(source.count, 600) {
                var result = TagReadResult()
                SystemTagReader.parseOwn(bytes: Array(source[0 ..< length]), into: &result)
                length += 7
            }
        }
        var state: UInt64 = 0x1234_5678_9ABC_DEF1
        for round in 0 ..< 300 {
            var bytes: [UInt8] = []
            let count: Int = (round * 13) % 400
            for _ in 0 ..< count {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                bytes.append(UInt8(truncatingIfNeeded: state >> 33))
            }
            // Give a third of them a recognizable head.
            if round % 3 == 0 && bytes.count > 12 {
                let heads: [[UInt8]] = [
                    [0x49, 0x44, 0x33, 0x03], [0x66, 0x4C, 0x61, 0x43], [0x52, 0x49, 0x46, 0x46],
                ]
                let head: [UInt8] = heads[round % heads.count]
                for (index, byte) in head.enumerated() { bytes[index] = byte }
            }
            var result = TagReadResult()
            SystemTagReader.parseOwn(bytes: bytes, into: &result)
        }
    }

    // MARK: Own reader on disk: seeking, caps, versions

    private func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let size: Int = payload.count + 8
        var out: [UInt8] = [
            UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF), UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF),
        ]
        out.append(contentsOf: Array(type.utf8))
        out.append(contentsOf: payload)
        return out
    }

    func testOwnReaderDoesNotReadAudioDataOfAWAV() throws {
        // About 1.6 MB of audio in front of the INFO chunk: only headers and the INFO body may be read.
        let channels: [[Int16]] = FixtureSignal.channels(sampleCount: 400_000, channelCount: 2)
        let bytes: [UInt8] = try XCTUnwrap(WAVWriter.build(channels: channels, info: FixtureTags.wavInfo))
        XCTAssertGreaterThan(bytes.count, 1_500_000)
        let result: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(bytes))
        XCTAssertEqual(result.container, .riffWave)
        XCTAssertFalse(result.capped)
        XCTAssertLessThan(result.bytesRead, 2_048, "bytes read")
        for field in TagField.allCases {
            XCTAssertTrue(field.matches(result.tags, expected: FixtureTags.wavInfo), field.rawValue)
        }

        // The same through a real file handle.
        let directory = try FixtureDirectory()
        let url: URL = directory.file("long.wav")
        try Data(bytes).write(to: url)
        let fromDisk: TagReadResult = SystemTagReader.own(url)
        XCTAssertLessThan(fromDisk.bytesRead, 2_048)
        XCTAssertEqual(fromDisk.tags, result.tags)
    }

    func testOwnReaderSkipsFlacPaddingAndSeekTable() throws {
        let metadata = FLACWriter.Metadata(
            comments: FLACWriter.vorbisComments(from: FixtureTags.flac), picture: FixtureTags.flac.artwork,
            paddingBytes: 1_000_000)
        let bytes: [UInt8] = try XCTUnwrap(
            FLACWriter.build(channels: FixtureSignal.channels(channelCount: 2), metadata: metadata))
        let result: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(bytes))
        XCTAssertEqual(result.container, .flac)
        XCTAssertFalse(result.capped)
        XCTAssertLessThan(result.bytesRead, 100_000, "the 1 MB padding block is stepped over")
        for field in TagField.allCases {
            XCTAssertTrue(field.matches(result.tags, expected: FixtureTags.flac), field.rawValue)
        }
    }

    func testOwnReaderFindsMoovBehindALargeMdat() throws {
        let table: [UInt8] = box("stco", [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 40])
        let moov: [UInt8] = box("moov", box("trak", box("mdia", box("minf", box("stbl", table)))))
        let ftyp: [UInt8] = box("ftyp", Array("M4A ".utf8) + [0, 0, 0, 0])
        let mdat: [UInt8] = box("mdat", [UInt8](repeating: 7, count: 1_000_000))
        let injected: [UInt8] = try XCTUnwrap(
            MP4MetadataInjector.inject(
                into: ftyp + mdat + moov, tags: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString))
        let result: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(injected))
        XCTAssertEqual(result.container, .mp4)
        XCTAssertTrue(result.opened)
        XCTAssertLessThan(result.bytesRead, 100_000, "mdat is stepped over")
        for field in TagField.allCases {
            XCTAssertTrue(field.matches(result.tags, expected: FixtureTags.full), field.rawValue)
        }
    }

    func testOwnReaderFlagsTruncatedMetadataAsCapped() throws {
        let flac: [UInt8] = try XCTUnwrap(FixtureCatalog.bytes(for: try XCTUnwrap(FixtureCatalog.spec(id: "flac-tagged"))))
        let cutFlac: [UInt8] = Array(flac[0 ..< 120])
        let flacResult: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(cutFlac))
        XCTAssertTrue(flacResult.capped)

        let mp3: [UInt8] = try XCTUnwrap(FixtureCatalog.bytes(for: try XCTUnwrap(FixtureCatalog.spec(id: "mp3-id3v23"))))
        let cutMP3: [UInt8] = Array(mp3[0 ..< 80])
        let mp3Result: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(cutMP3))
        XCTAssertTrue(mp3Result.capped)

        // An ID3 tag that declares more than the cap is not read at all.
        let huge: [UInt8] = Array("ID3".utf8) + [3, 0, 0, 0x7F, 0x7F, 0x7F, 0x7F] + [UInt8](repeating: 0, count: 64)
        let hugeResult: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(huge))
        XCTAssertTrue(hugeResult.capped)
        XCTAssertLessThan(hugeResult.bytesRead, 100)

        // A complete file is not flagged.
        let complete: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(flac))
        XCTAssertFalse(complete.capped)
    }

    func testOwnReaderNamesUnsupportedID3Versions() {
        for major in [2, 5] {
            let bytes: [UInt8] = Array("ID3".utf8) + [UInt8(major), 0, 0, 0, 0, 0, 10] + [UInt8](repeating: 0, count: 10)
                + [0xFF, 0xFB, 0x90, 0xC0]
            let result: TagReadResult = OwnTagFileReader.read(TagByteSource.memory(bytes))
            XCTAssertEqual(result.container, .id3Unsupported(major: major))
            XCTAssertFalse(result.opened)
            XCTAssertEqual(result.container?.label, "ID3v2.\(major) non supportato")
        }
        XCTAssertEqual(OwnContainer.id3Mpeg.label, "MPEG con ID3v2")
    }

    func testOwnReaderFuzzOnTheSeekingWalkers() {
        var sources: [[UInt8]] = []
        for spec in FixtureCatalog.all {
            if let bytes = FixtureCatalog.bytes(for: spec) { sources.append(bytes) }
        }
        var state: UInt64 = 0x0BAD_5EED_1234_5678
        for source in sources {
            for _ in 0 ..< 60 {
                var mutated: [UInt8] = source
                for _ in 0 ..< 3 {
                    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let position: Int = Int((state >> 33) % UInt64(min(mutated.count, 400)))
                    mutated[position] = UInt8(truncatingIfNeeded: state >> 20)
                }
                _ = OwnTagFileReader.read(TagByteSource.memory(mutated))
            }
        }
    }

    // MARK: Grades: number and total apart

    func testGradeSeparatesNumberFromTotal() {
        let expected: TagSet = FixtureTags.full  // track 3/12, disc 1/2
        var actual = TagSet(trackNumber: 3, discNumber: 1)
        XCTAssertEqual(FieldGrade.grade(.track, actual: actual, expected: expected), .partial)
        XCTAssertEqual(FieldGrade.grade(.disc, actual: actual, expected: expected), .partial)
        actual.trackTotal = 12
        actual.discTotal = 2
        XCTAssertEqual(FieldGrade.grade(.track, actual: actual, expected: expected), .correct)
        XCTAssertEqual(FieldGrade.grade(.disc, actual: actual, expected: expected), .correct)
        actual.trackTotal = 9
        XCTAssertEqual(FieldGrade.grade(.track, actual: actual, expected: expected), .wrong)
        actual.trackNumber = 4
        actual.trackTotal = nil
        XCTAssertEqual(FieldGrade.grade(.track, actual: actual, expected: expected), .wrong)
        XCTAssertEqual(FieldGrade.grade(.track, actual: TagSet(), expected: expected), .missing)
        XCTAssertEqual(FieldGrade.grade(.track, actual: TagSet(), expected: TagSet()), .notApplicable)
        XCTAssertEqual(FieldGrade.grade(.track, actual: TagSet(trackNumber: 1), expected: TagSet()), .falsePositive)
        XCTAssertEqual(FieldGrade.partial.symbol, "~")
    }

    func testRealFileAgreementCallsAMissingTotalPartial() {
        let ours = TagSet(trackNumber: 3, trackTotal: 12)
        let theirs = TagSet(trackNumber: 3)
        XCTAssertEqual(TagProbe.compare(ours, with: theirs)[.track], .partial)
        XCTAssertEqual(TagProbe.compare(theirs, with: ours)[.track], .partial)
        XCTAssertEqual(TagProbe.compare(ours, with: TagSet(trackNumber: 4, trackTotal: 12))[.track], .different)
        XCTAssertEqual(TagProbe.compare(ours, with: ours)[.track], .same)
        XCTAssertEqual(TagProbe.compare(ours, with: TagSet())[.track], .oneMissing)
        XCTAssertEqual(TagProbe.compare(TagSet(), with: TagSet())[.track], .bothMissing)
    }

    func testSanitizedExtensionIsAlwaysSafe() {
        XCTAssertEqual(TagProbe.sanitizedExtension(URL(fileURLWithPath: "/x/a.MP3")), "mp3")
        XCTAssertEqual(TagProbe.sanitizedExtension(URL(fileURLWithPath: "/x/a.my song")), "?")
        XCTAssertEqual(TagProbe.sanitizedExtension(URL(fileURLWithPath: "/x/a.waytoolongext")), "?")
        XCTAssertEqual(TagProbe.sanitizedExtension(URL(fileURLWithPath: "/x/a")), "?")
    }

    // MARK: AVFoundation item mapping

    func testMapperReadsVorbisTotalsAndInfoKeysFromAnyKeySpace() {
        var tags = TagSet()
        let items: [MetadataItemInfo] = [
            MetadataItemInfo(identifier: "vorb/TRACKNUMBER", keySpace: "vorb", key: "TRACKNUMBER", stringValue: "3"),
            MetadataItemInfo(identifier: "vorb/TRACKTOTAL", keySpace: "vorb", key: "TRACKTOTAL", stringValue: "12"),
            MetadataItemInfo(identifier: "vorb/DISCNUMBER", keySpace: "vorb", key: "DISCNUMBER", stringValue: "1"),
            MetadataItemInfo(identifier: "vorb/DISCTOTAL", keySpace: "vorb", key: "DISCTOTAL", stringValue: "2"),
            MetadataItemInfo(identifier: "vorb/TOTALTRACKS", keySpace: "vorb", key: "TOTALTRACKS", stringValue: "99"),
            MetadataItemInfo(identifier: "caaf/info-genre", keySpace: "caaf", key: "info-genre", stringValue: "g"),
            MetadataItemInfo(identifier: "caaf/info-artist", keySpace: "caaf", key: "info-artist", stringValue: "a"),
            MetadataItemInfo(identifier: "caaf/info-title", keySpace: "caaf", key: "info-title", stringValue: "t"),
            MetadataItemInfo(identifier: "caaf/info-album", keySpace: "caaf", key: "info-album", stringValue: "b"),
            MetadataItemInfo(identifier: "info/recorded date", keySpace: "info", key: "recorded date", stringValue: "2019"),
        ]
        for item in items { AVTagMapper.apply(item, to: &tags) }
        XCTAssertEqual(tags.trackNumber, 3)
        XCTAssertEqual(tags.trackTotal, 12, "first total wins")
        XCTAssertEqual(tags.discNumber, 1)
        XCTAssertEqual(tags.discTotal, 2)
        XCTAssertEqual(tags.genre, "g")
        XCTAssertEqual(tags.artist, "a")
        XCTAssertEqual(tags.title, "t")
        XCTAssertEqual(tags.album, "b")
        XCTAssertEqual(tags.year, 2019)

        // Total before number also merges.
        var reversed = TagSet()
        AVTagMapper.apply(items[1], to: &reversed)
        AVTagMapper.apply(items[0], to: &reversed)
        XCTAssertEqual(reversed.trackNumber, 3)
        XCTAssertEqual(reversed.trackTotal, 12)
    }

    func testMapperReadsID3Items() {
        var tags = TagSet()
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "id3/TIT2", keySpace: "org.id3", key: "TIT2", stringValue: "t"), to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "id3/TRCK", keySpace: "org.id3", key: "TRCK", stringValue: "3/12"), to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "id3/TPOS", keySpace: "org.id3", key: "TPOS", stringValue: " 1 / 2 "), to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "id3/TDRC", keySpace: "org.id3", key: "TDRC", stringValue: "2019-05-01"),
            to: &tags)
        XCTAssertEqual(tags.title, "t")
        XCTAssertEqual(tags.trackNumber, 3)
        XCTAssertEqual(tags.trackTotal, 12)
        XCTAssertEqual(tags.discNumber, 1)
        XCTAssertEqual(tags.discTotal, 2)
        XCTAssertEqual(tags.year, 2019)
    }

    func testMapperReadsReplayGainAndITunNormByDescriptionOrByValue() {
        var tags = TagSet()
        let described = MetadataItemInfo(
            identifier: "id3/TXXX", keySpace: "org.id3", key: "TXXX", attributeKeys: ["info"],
            attributeStrings: ["REPLAYGAIN_TRACK_GAIN"], stringValue: "-6.54 dB")
        AVTagMapper.apply(described, to: &tags)
        let peak = MetadataItemInfo(
            identifier: "itlk/com.apple.iTunes.replaygain_track_peak", keySpace: "itlk",
            key: "com.apple.iTunes.replaygain_track_peak", stringValue: "0.988")
        AVTagMapper.apply(peak, to: &tags)
        let hidden = MetadataItemInfo(
            identifier: "id3/COMM", keySpace: "org.id3", key: "COMM", stringValue: FixtureTags.iTunNORMString)
        AVTagMapper.apply(hidden, to: &tags)
        XCTAssertEqual(tags.replayGain.trackGainDB ?? 0, -6.54, accuracy: 0.001)
        XCTAssertEqual(tags.replayGain.trackPeak ?? 0, 0.988, accuracy: 0.0001)
        XCTAssertEqual(tags.iTunNormGainDB ?? 0, FixtureTags.iTunNORMGainDB, accuracy: 0.001)

        // A plain comment is not iTunNORM.
        var other = TagSet()
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "id3/COMM", key: "COMM", stringValue: "a comment"), to: &other)
        XCTAssertNil(other.iTunNormGainDB)
    }

    func testMapperReadsITunesItemsAndMergesArtists() {
        var tags = TagSet()
        AVTagMapper.apply(
            MetadataItemInfo(
                identifier: "itsk/\u{A9}nam", keySpace: "itsk", key: "\u{A9}nam", stringValue: "t"), to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(
                identifier: "itsk/trkn", keySpace: "itsk", key: "trkn", dataValue: [0, 0, 0, 3, 0, 12, 0, 0]),
            to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "itsk/\u{A9}ART", key: "\u{A9}ART", stringValue: "a"), to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "itsk/\u{A9}ART", key: "\u{A9}ART", stringValue: "b"), to: &tags)
        AVTagMapper.apply(
            MetadataItemInfo(identifier: "itsk/\u{A9}ART", key: "\u{A9}ART", stringValue: "a"), to: &tags)
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]
        AVTagMapper.apply(MetadataItemInfo(identifier: "itsk/covr", key: "covr", dataValue: png), to: &tags)
        XCTAssertEqual(tags.title, "t")
        XCTAssertEqual(tags.trackNumber, 3)
        XCTAssertEqual(tags.trackTotal, 12)
        XCTAssertEqual(tags.artist, "a; b")
        XCTAssertEqual(tags.artwork?.bytes, png)
        XCTAssertEqual(tags.artwork?.mimeType, "image/png")
    }

    func testMapperIgnoresUnknownAndMalformedItems() {
        var tags = TagSet()
        AVTagMapper.apply(MetadataItemInfo(identifier: "id3/WXXX", key: "WXXX", stringValue: "x"), to: &tags)
        AVTagMapper.apply(MetadataItemInfo(identifier: "id3/TYER", key: "TYER", stringValue: "abcd"), to: &tags)
        AVTagMapper.apply(MetadataItemInfo(identifier: "id3/TRCK", key: "TRCK", stringValue: "x/y"), to: &tags)
        AVTagMapper.apply(MetadataItemInfo(identifier: "itsk/trkn", key: "trkn", dataValue: [0, 1]), to: &tags)
        AVTagMapper.apply(MetadataItemInfo(), to: &tags)
        XCTAssertTrue(tags.isEmpty)
    }
}

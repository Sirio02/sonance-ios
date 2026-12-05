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
        let report: TagProbeReport = await TagProbe.run(directory: directory.url)

        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(report.results.count, FixtureCatalog.all.count)

        for result in report.results {
            let id: String = result.spec.id
            XCTAssertTrue(result.decode.opens, "\(id): AVAudioFile opens (\(result.decode.note))")
            XCTAssertTrue(result.decode.lengthOK, "\(id): frame length \(String(describing: result.decode.frames))")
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
        let report: TagProbeReport = await TagProbe.run(directory: directory.url)
        let lines: [String] = report.lines()
        XCTAssertFalse(lines.isEmpty)
        // Grade lines and summary tables are ours; key-name lines wrap but a single long key may exceed.
        for line in TagReportText.legendLines() { XCTAssertLessThanOrEqual(line.count, 60, line) }
        for result in report.results {
            for reading in result.readings {
                let gradeLine: String = TagReportText.padded(result.spec.id, 14)
                    + TagReportText.padded(reading.kind.shortLabel, 4) + TagReportText.gradeString(reading)
                XCTAssertLessThanOrEqual(gradeLine.count, 60, gradeLine)
                XCTAssertEqual(TagReportText.gradeString(reading).count, TagField.allCases.count)
            }
        }
        for line in TagReportText.summaryLines(report) { XCTAssertLessThanOrEqual(line.count, 60, line) }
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
        strings.append(contentsOf: ["Citt", "Banda", "Sintetic", "Vari Artisti", "Elettronica", "-6.54", "0.988"])
        return strings
    }

    // MARK: Dispatch by magic

    func testOwnReaderDispatchesByMagicNotByExtension() throws {
        let directory = try FixtureDirectory()
        let written: [(FixtureSpec, URL)] = try TagFixtureFactory.writeAll(to: directory.url)
        let expectedContainers: [String: OwnContainer] = [
            "mp3-id3v23": .id3Mpeg, "mp3-id3v24": .id3Mpeg, "mp3-untagged": .mpegSync,
            "flac-tagged": .flac, "flac-untagged": .flac,
            "wav-info": .riffWave, "wav-id3": .riffWave, "wav-untagged": .riffWave,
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

    // MARK: AVFoundation item mapping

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

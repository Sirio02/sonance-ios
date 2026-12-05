import SonanceCore
import SonanceFixtures
import XCTest

final class ID3RoundTripTests: XCTestCase {
    private let full = FixtureTags.full
    private let norm = FixtureTags.iTunNORMString

    private func parse(_ bytes: [UInt8], file: StaticString = #filePath, line: UInt = #line) throws -> ID3v2Tag {
        try XCTUnwrap(ID3v2.parse(bytes), file: file, line: line)
    }

    func testV23RoundTrip() throws {
        let bytes = ID3v2Writer.build(tags: full, options: .init(version: .v23, paddingBytes: 100, iTunNORM: norm))
        let tag = try parse(bytes)
        XCTAssertEqual(tag.majorVersion, 3)
        XCTAssertEqual(tag.totalSize, bytes.count)
        XCTAssertTrue(tag.frameIDs.contains("TYER"))
        XCTAssertFalse(tag.frameIDs.contains("TDRC"))
        XCTAssertEqual(tag.frameIDs.filter { $0 == "TXXX" }.count, 4)
        assertTags(tag.tags, full, "v2.3")
        XCTAssertEqual(tag.tags.title, "Città di vetro – Ω 東京")
        XCTAssertEqual(tag.tags.artwork?.mimeType, "image/png")
        XCTAssertEqual(tag.tags.artwork?.pictureType, 3)
        XCTAssertEqual(try XCTUnwrap(tag.tags.iTunNormGainDB), FixtureTags.iTunNORMGainDB, accuracy: 1e-9)
    }

    func testV24RoundTrip() throws {
        let bytes = ID3v2Writer.build(tags: full, options: .init(version: .v24, iTunNORM: norm))
        let tag = try parse(bytes)
        XCTAssertEqual(tag.majorVersion, 4)
        XCTAssertTrue(tag.frameIDs.contains("TDRC"))
        XCTAssertFalse(tag.frameIDs.contains("TYER"))
        assertTags(tag.tags, full, "v2.4")
    }

    func testV23UnsynchronisedWholeTag() throws {
        let plain = ID3v2Writer.build(tags: full, options: .init(version: .v23, iTunNORM: norm))
        let unsync = ID3v2Writer.build(tags: full, options: .init(version: .v23, unsynchronise: true, iTunNORM: norm))
        XCTAssertGreaterThan(unsync.count, plain.count, "the PNG and the UTF-16 BOMs contain 0xFF bytes")
        XCTAssertNotEqual(unsync[5] & 0x80, 0)
        assertTags(try parse(unsync).tags, full, "v2.3 unsync")
    }

    func testV24UnsynchronisedFrames() throws {
        let unsync = ID3v2Writer.build(tags: full, options: .init(version: .v24, unsynchronise: true, iTunNORM: norm))
        let plain = ID3v2Writer.build(tags: full, options: .init(version: .v24, iTunNORM: norm))
        XCTAssertGreaterThan(unsync.count, plain.count)
        assertTags(try parse(unsync).tags, full, "v2.4 unsync")
    }

    func testMinimalFieldsOnly() throws {
        let tags = TagSet(title: "Solo", year: 2001)
        for version in [ID3v2Writer.Version.v23, .v24] {
            let tag = try parse(ID3v2Writer.build(tags: tags, options: .init(version: version)))
            assertTags(tag.tags, tags, "minimal \(version)")
            XCTAssertNil(tag.tags.artwork)
            XCTAssertTrue(tag.tags.replayGain.isEmpty)
        }
    }

    func testEmptyTagSetGivesAHeaderOnlyTag() throws {
        let bytes = ID3v2Writer.build(tags: TagSet())
        XCTAssertEqual(bytes.count, 10)
        let tag = try parse(bytes)
        XCTAssertTrue(tag.frameIDs.isEmpty)
        XCTAssertTrue(tag.tags.isEmpty)
    }

    func testLatin1AndUTF16BEFrames() throws {
        let frames: [[UInt8]] = [
            ID3v2Writer.frame(
                id: "TIT2", payload: ID3v2Writer.textFramePayload("Café", encoding: .latin1), version: .v24),
            ID3v2Writer.frame(
                id: "TPE1", payload: ID3v2Writer.textFramePayload("Ünïcode Ω", encoding: .utf16BE), version: .v24),
            ID3v2Writer.frame(
                id: "TALB", payload: ID3v2Writer.textFramePayload("日本語", encoding: .utf16WithBOM), version: .v24),
        ]
        let tag = try parse(ID3v2Writer.tag(frames: frames, version: .v24))
        XCTAssertEqual(tag.tags.title, "Café")
        XCTAssertEqual(tag.tags.artist, "Ünïcode Ω")
        XCTAssertEqual(tag.tags.album, "日本語")
        // The Latin-1 payload really is one byte per character.
        XCTAssertEqual(ID3v2Writer.textFramePayload("Café", encoding: .latin1), [0, 0x43, 0x61, 0x66, 0xE9])
    }

    func testV24MultipleValuesAreJoined() throws {
        for encoding in [ID3TextEncoding.utf8, .utf16WithBOM, .utf16BE, .latin1] {
            let payload = ID3v2Writer.multiValueTextPayload(["Uno", "Due", "Tre"], encoding: encoding)
            let frame = ID3v2Writer.frame(id: "TPE1", payload: payload, version: .v24)
            let tag = try parse(ID3v2Writer.tag(frames: [frame], version: .v24))
            XCTAssertEqual(tag.tags.artist, "Uno; Due; Tre", "\(encoding)")
        }
    }

    func testFrontCoverIsPreferredOverOtherPictures() throws {
        let other = TagArtwork(bytes: [1, 1, 1, 1], mimeType: "image/jpeg", pictureType: 0)
        let front = TagArtwork(bytes: [2, 2, 2, 2], mimeType: "image/png", pictureType: 3)
        let frames: [[UInt8]] = [
            ID3v2Writer.frame(id: "APIC", payload: ID3v2Writer.pictureFramePayload(other, encoding: .utf8), version: .v24),
            ID3v2Writer.frame(id: "APIC", payload: ID3v2Writer.pictureFramePayload(front, encoding: .utf8), version: .v24),
        ]
        let tag = try parse(ID3v2Writer.tag(frames: frames, version: .v24))
        XCTAssertEqual(tag.tags.artwork?.bytes, [2, 2, 2, 2])
        // Without a front cover the first picture is used.
        let only = try parse(ID3v2Writer.tag(frames: [frames[0]], version: .v24))
        XCTAssertEqual(only.tags.artwork?.bytes, [1, 1, 1, 1])
        XCTAssertEqual(only.tags.artwork?.mimeType, "image/jpeg")
    }

    func testGenreReferences() throws {
        func genre(_ text: String) throws -> String? {
            let payload = ID3v2Writer.textFramePayload(text, encoding: .utf8)
            let frame = ID3v2Writer.frame(id: "TCON", payload: payload, version: .v24)
            return try parse(ID3v2Writer.tag(frames: [frame], version: .v24)).tags.genre
        }
        XCTAssertEqual(try genre("(17)Rock"), "Rock")
        XCTAssertEqual(try genre("(17)"), "(17)")
        XCTAssertEqual(try genre("17"), "17")
        XCTAssertEqual(try genre("(51)(39)Noise"), "Noise")
        XCTAssertEqual(try genre("((not a ref)"), "(not a ref)")
        XCTAssertEqual(try genre("Elettronica"), "Elettronica")
    }

    func testExtendedHeaderIsSkipped() throws {
        let title = ID3v2Writer.frame(
            id: "TIT2", payload: ID3v2Writer.textFramePayload("Dopo", encoding: .utf8), version: .v24)
        // v2.4: sync-safe size 6 (including itself), one flag byte count, one flag byte.
        let extended: [UInt8] = [0, 0, 0, 6, 1, 0]
        let tag = try parse(ID3v2Writer.tag(frames: [extended, title], version: .v24, flags: 0x40))
        XCTAssertEqual(tag.tags.title, "Dopo")
        // v2.3: plain size 6 excluding itself.
        let title23 = ID3v2Writer.frame(
            id: "TIT2", payload: ID3v2Writer.textFramePayload("Dopo", encoding: .latin1), version: .v23)
        let extended23: [UInt8] = [0, 0, 0, 6, 0, 0, 0, 0, 0, 0]
        let tag23 = try parse(ID3v2Writer.tag(frames: [extended23, title23], version: .v23, flags: 0x40))
        XCTAssertEqual(tag23.tags.title, "Dopo")
    }

    func testFooterIsCountedInTheTotalSize() throws {
        let title = ID3v2Writer.frame(
            id: "TIT2", payload: ID3v2Writer.textFramePayload("Piede", encoding: .utf8), version: .v24)
        var bytes = ID3v2Writer.tag(frames: [title], version: .v24, flags: 0x10)
        bytes.append(contentsOf: [0x33, 0x44, 0x49, 4, 0, 0x10, 0, 0, 0, 0])  // "3DI" footer
        let tag = try parse(bytes)
        XCTAssertEqual(tag.totalSize, bytes.count)
        XCTAssertEqual(ID3v2.leadingTagSize(in: bytes), bytes.count)
        XCTAssertEqual(tag.tags.title, "Piede")
    }

    func testCompressedFramesAreSkipped() throws {
        let skipped = ID3v2Writer.frame(
            id: "TIT2", payload: [0, 0, 0, 0, 1, 0x41], version: .v23, formatFlags: 0x80)  // compression flag
        let kept = ID3v2Writer.frame(
            id: "TALB", payload: ID3v2Writer.textFramePayload("Resta", encoding: .latin1), version: .v23)
        let tag = try parse(ID3v2Writer.tag(frames: [skipped, kept], version: .v23))
        XCTAssertNil(tag.tags.title)
        XCTAssertEqual(tag.tags.album, "Resta")
        XCTAssertEqual(tag.frameIDs, ["TIT2", "TALB"])
    }

    func testYearFromFullDate() throws {
        let frame = ID3v2Writer.frame(
            id: "TDRC", payload: ID3v2Writer.textFramePayload("2019-05-03T10:20", encoding: .utf8), version: .v24)
        XCTAssertEqual(try parse(ID3v2Writer.tag(frames: [frame], version: .v24)).tags.year, 2019)
    }

    func testTagInFrontOfAudioDoesNotDisturbParsing() throws {
        let tagBytes = ID3v2Writer.build(tags: full, options: .init(version: .v24, iTunNORM: norm))
        let file = MP3SilentFrames.file(frameCount: 4, id3: tagBytes)
        XCTAssertEqual(try parse(file).totalSize, tagBytes.count)
        assertTags(try parse(file).tags, full, "tag + audio")
    }
}

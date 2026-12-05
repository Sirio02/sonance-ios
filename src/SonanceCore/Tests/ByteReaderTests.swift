import SonanceCore
import XCTest

final class ByteReaderTests: XCTestCase {
    func testIntegers() {
        var reader = ByteReader([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C])
        XCTAssertEqual(reader.readU8(), 0x01)
        XCTAssertEqual(reader.readU16BE(), 0x0203)
        XCTAssertEqual(reader.readU24BE(), 0x040506)
        XCTAssertEqual(reader.readU32BE(), 0x0708_090A)
        XCTAssertEqual(reader.remaining, 2)
        XCTAssertNil(reader.readU32BE())
        XCTAssertEqual(reader.remaining, 2, "a failed read does not move")
        XCTAssertEqual(reader.readU16LE(), 0x0C0B)
        XCTAssertTrue(reader.isAtEnd)
        XCTAssertNil(reader.readU8())
    }

    func testLittleEndianAndEightBytes() {
        var reader = ByteReader([0x78, 0x56, 0x34, 0x12, 0, 0, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(reader.readU32LE(), 0x1234_5678)
        XCTAssertEqual(reader.readU64BE(), 1)
        XCTAssertNil(reader.readU64BE())
    }

    func testSyncSafe() {
        var reader = ByteReader([0x00, 0x00, 0x02, 0x01, 0x7F, 0x7F, 0x7F, 0x7F, 0x00, 0x00, 0x00, 0x80])
        XCTAssertEqual(reader.readSyncSafe32(), 257)
        XCTAssertEqual(reader.readSyncSafe32(), 0x0FFF_FFFF)
        XCTAssertNil(reader.readSyncSafe32(), "high bit set is invalid")
        XCTAssertEqual(reader.remaining, 4, "a failed read does not move")
    }

    func testSkipBytesAndSlices() throws {
        var reader = ByteReader([1, 2, 3, 4, 5])
        XCTAssertFalse(reader.skip(-1))
        XCTAssertFalse(reader.skip(6))
        XCTAssertTrue(reader.skip(1))
        XCTAssertNil(reader.readBytes(-1))
        XCTAssertNil(reader.readBytes(5))
        XCTAssertEqual(reader.readBytes(2), [2, 3])
        var sub = try XCTUnwrap(reader.slice(2))
        XCTAssertEqual(reader.remaining, 0)
        XCTAssertEqual(sub.readU16BE(), 0x0405)
        XCTAssertNil(sub.readU8())
        XCTAssertNil(reader.slice(1))
    }

    func testRangeIsClamped() {
        let bytes: [UInt8] = [1, 2, 3, 4]
        var reader = ByteReader(bytes, range: 2 ..< 100)
        XCTAssertEqual(reader.remaining, 2)
        XCTAssertEqual(reader.readU16BE(), 0x0304)
        var empty = ByteReader(bytes, range: 50 ..< 60)
        XCTAssertEqual(empty.remaining, 0)
        XCTAssertNil(empty.readU8())
    }
}

final class TagFieldTests: XCTestCase {
    func testPresence() {
        let empty = TagSet()
        for field in TagField.allCases {
            XCTAssertFalse(field.isPresent(in: empty), field.rawValue)
        }
        var tags = TagSet(title: "T", artwork: TagArtwork(bytes: [1], mimeType: "image/png"))
        tags.replayGain.albumGainDB = -3
        XCTAssertTrue(TagField.title.isPresent(in: tags))
        XCTAssertTrue(TagField.artwork.isPresent(in: tags))
        XCTAssertTrue(TagField.replayGainAlbum.isPresent(in: tags))
        XCTAssertFalse(TagField.replayGainTrack.isPresent(in: tags))
        tags.title = ""
        XCTAssertFalse(TagField.title.isPresent(in: tags), "empty text is absent")
        tags.artwork = TagArtwork(bytes: [], mimeType: "image/png")
        XCTAssertFalse(TagField.artwork.isPresent(in: tags))
    }

    func testGainToleranceAndArtworkBytes() {
        var expected = TagSet()
        expected.replayGain = ReplayGainValues(trackGainDB: -6.54, trackPeak: 0.988)
        expected.iTunNormGainDB = 10
        expected.artwork = TagArtwork(bytes: [1, 2, 3], mimeType: "image/png", pictureType: 3)

        var actual = expected
        actual.replayGain.trackGainDB = -6.545
        actual.iTunNormGainDB = 10.009
        actual.artwork = TagArtwork(bytes: [1, 2, 3], mimeType: "image/jpeg", pictureType: nil)
        XCTAssertTrue(TagField.replayGainTrack.matches(actual, expected: expected))
        XCTAssertTrue(TagField.iTunNorm.matches(actual, expected: expected))
        XCTAssertTrue(TagField.artwork.matches(actual, expected: expected), "bytes only")

        actual.replayGain.trackGainDB = -6.60
        actual.iTunNormGainDB = 10.02
        actual.artwork = TagArtwork(bytes: [1, 2, 4], mimeType: "image/png")
        XCTAssertFalse(TagField.replayGainTrack.matches(actual, expected: expected))
        XCTAssertFalse(TagField.iTunNorm.matches(actual, expected: expected))
        XCTAssertFalse(TagField.artwork.matches(actual, expected: expected))

        actual.replayGain.trackGainDB = nil
        XCTAssertFalse(TagField.replayGainTrack.matches(actual, expected: expected))
        XCTAssertTrue(TagField.replayGainAlbum.matches(actual, expected: expected), "both absent")
    }

    func testFillingPrefersTheReceiver() {
        let high = TagSet(title: "High", year: 2000)
        let low = TagSet(title: "Low", artist: "Low artist", year: 1999)
        let merged = high.filling(from: low)
        XCTAssertEqual(merged.title, "High")
        XCTAssertEqual(merged.artist, "Low artist")
        XCTAssertEqual(merged.year, 2000)
        XCTAssertTrue(TagSet().isEmpty)
        XCTAssertFalse(merged.isEmpty)
    }
}

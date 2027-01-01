import SonanceCore
import SonanceFixtures
import XCTest

/// A small independent FLAC frame decoder (CONSTANT and VERBATIM subframes, fixed block size) used to check
/// the writer against the format rules: sync, header fields, CRC-8, subframes, CRC-16, frame numbers.
private struct FLACFrameDecoder {
    struct Decoded {
        var channels: [[Int16]]
        var constantSubframes: Int
        var verbatimSubframes: Int
        var frameCount: Int
    }

    /// Offset of the first audio frame, found by walking the metadata blocks.
    static func audioStart(_ bytes: [UInt8]) -> Int? {
        var reader = ByteReader(bytes)
        guard reader.readBytes(4) == [0x66, 0x4C, 0x61, 0x43] else { return nil }
        while true {
            guard let header = reader.readU8(), let length = reader.readU24BE() else { return nil }
            guard reader.skip(Int(length)) else { return nil }
            if (header & 0x80) != 0 { return reader.position }
        }
    }

    static func decode(_ bytes: [UInt8], channelCount: Int, totalSamples: Int) -> Decoded? {
        guard var position = audioStart(bytes) else { return nil }
        var channels = [[Int16]](repeating: [], count: channelCount)
        var constant = 0
        var verbatim = 0
        var frameNumber = 0
        var decoded = 0
        while position < bytes.count {
            let frameStart = position
            guard position + 6 <= bytes.count, bytes[position] == 0xFF, bytes[position + 1] == 0xF8 else { return nil }
            let sizeCode = bytes[position + 2] >> 4
            guard bytes[position + 2] & 0x0F == 0b1001 else { return nil }  // 44.1 kHz
            guard bytes[position + 3] >> 4 == UInt8(channelCount - 1) else { return nil }  // independent channels
            guard (bytes[position + 3] >> 1) & 0b111 == 0b100, bytes[position + 3] & 1 == 0 else { return nil }
            position += 4
            // UTF-8 coded frame number.
            guard position < bytes.count else { return nil }
            let lead = bytes[position]
            var number = 0
            var continuation = 0
            if lead < 0x80 {
                number = Int(lead)
            } else if lead & 0xE0 == 0xC0 {
                continuation = 1
                number = Int(lead & 0x1F)
            } else if lead & 0xF0 == 0xE0 {
                continuation = 2
                number = Int(lead & 0x0F)
            } else if lead & 0xF8 == 0xF0 {
                continuation = 3
                number = Int(lead & 0x07)
            } else if lead & 0xFC == 0xF8 {
                continuation = 4
                number = Int(lead & 0x03)
            } else if lead & 0xFE == 0xFC {
                continuation = 5
                number = Int(lead & 0x01)
            } else {
                return nil
            }
            position += 1
            for _ in 0 ..< continuation {
                guard position < bytes.count, bytes[position] & 0xC0 == 0x80 else { return nil }
                number = (number << 6) | Int(bytes[position] & 0x3F)
                position += 1
            }
            guard number == frameNumber else { return nil }
            var blockSize = 0
            switch sizeCode {
            case 0b1100:
                blockSize = 4096
            case 0b0110:
                guard position < bytes.count else { return nil }
                blockSize = Int(bytes[position]) + 1
                position += 1
            case 0b0111:
                guard position + 2 <= bytes.count else { return nil }
                blockSize = (Int(bytes[position]) << 8 | Int(bytes[position + 1])) + 1
                position += 2
            default:
                return nil
            }
            guard position < bytes.count, Checksums.crc8(Array(bytes[frameStart ..< position])) == bytes[position] else {
                return nil
            }
            position += 1
            for channel in 0 ..< channelCount {
                guard position < bytes.count else { return nil }
                let subframeHeader = bytes[position]
                position += 1
                if subframeHeader == 0x00 {
                    guard position + 2 <= bytes.count else { return nil }
                    let value = Int16(bitPattern: UInt16(bytes[position]) << 8 | UInt16(bytes[position + 1]))
                    position += 2
                    channels[channel].append(contentsOf: [Int16](repeating: value, count: blockSize))
                    constant += 1
                } else if subframeHeader == 0x02 {
                    guard position + blockSize * 2 <= bytes.count else { return nil }
                    for index in 0 ..< blockSize {
                        let at = position + index * 2
                        channels[channel].append(Int16(bitPattern: UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1])))
                    }
                    position += blockSize * 2
                    verbatim += 1
                } else {
                    return nil
                }
            }
            guard position + 2 <= bytes.count else { return nil }
            let expectedCRC = Checksums.crc16(Array(bytes[frameStart ..< position]))
            let storedCRC = UInt16(bytes[position]) << 8 | UInt16(bytes[position + 1])
            guard expectedCRC == storedCRC else { return nil }
            position += 2
            decoded += blockSize
            frameNumber += 1
        }
        guard decoded == totalSamples else { return nil }
        return Decoded(
            channels: channels, constantSubframes: constant, verbatimSubframes: verbatim, frameCount: frameNumber)
    }
}

final class FLACRoundTripTests: XCTestCase {
    private let full = FixtureTags.full

    private func taggedFile(channelCount: Int = 2, sampleCount: Int = 44100) throws -> [UInt8] {
        let metadata = FLACWriter.Metadata(
            comments: FLACWriter.vorbisComments(from: FixtureTags.flac),
            picture: FixtureTags.full.artwork,
            paddingBytes: 64)
        let channels = FixtureSignal.channels(sampleCount: sampleCount, channelCount: channelCount)
        return try XCTUnwrap(FLACWriter.build(channels: channels, metadata: metadata))
    }

    func testTagsRoundTrip() throws {
        let bytes = try taggedFile()
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        assertTags(flac.tags, FixtureTags.flac, "flac")
        XCTAssertEqual(flac.vendor, "Sonance fixture")
        XCTAssertEqual(flac.blockTypes, [0, 4, 6, 1])
        XCTAssertEqual(flac.pictures.count, 1)
        XCTAssertEqual(flac.pictures.first?.pictureType, 3)
        XCTAssertEqual(flac.pictures.first?.mimeType, "image/png")
        XCTAssertEqual(flac.artists, ["Banda Ünïcode"])
        XCTAssertEqual(flac.tags.title, "Città di vetro – Ω 東京")
    }

    func testStreamInfo() throws {
        let bytes = try taggedFile(channelCount: 2, sampleCount: 44100)
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.sampleRate, 44100)
        XCTAssertEqual(flac.channels, 2)
        XCTAssertEqual(flac.bitsPerSample, 16)
        XCTAssertEqual(flac.totalSamples, 44100)

        let monoBytes = try taggedFile(channelCount: 1, sampleCount: 5000)
        let mono = try XCTUnwrap(FLACMetadata.parse(monoBytes))
        XCTAssertEqual(mono.channels, 1)
        XCTAssertEqual(mono.totalSamples, 5000)
    }

    func testFramesDecodeBitExactly() throws {
        for (channelCount, sampleCount) in [(1, 44100), (2, 44100), (2, 4096), (1, 4097), (2, 1), (1, 200), (2, 9000)] {
            let source = FixtureSignal.channels(sampleCount: sampleCount, channelCount: channelCount)
            let bytes = try XCTUnwrap(FLACWriter.build(channels: source))
            let decoded = try XCTUnwrap(
                FLACFrameDecoder.decode(bytes, channelCount: channelCount, totalSamples: sampleCount),
                "\(channelCount) ch, \(sampleCount) samples")
            XCTAssertEqual(decoded.channels, source, "\(channelCount) ch, \(sampleCount) samples")
            XCTAssertEqual(decoded.frameCount, (sampleCount + 4095) / 4096)
        }
    }

    func testBothSubframeKindsAreExercised() throws {
        let source = FixtureSignal.channels(sampleCount: 44100, channelCount: 2)
        let bytes = try XCTUnwrap(FLACWriter.build(channels: source))
        let decoded = try XCTUnwrap(FLACFrameDecoder.decode(bytes, channelCount: 2, totalSamples: 44100))
        XCTAssertGreaterThan(decoded.verbatimSubframes, 0)
        XCTAssertGreaterThan(decoded.constantSubframes, 0)
        XCTAssertEqual(decoded.verbatimSubframes + decoded.constantSubframes, decoded.frameCount * 2)
    }

    func testFrameChecksumsDetectCorruption() throws {
        let source = FixtureSignal.channels(sampleCount: 9000, channelCount: 1)
        var bytes = try XCTUnwrap(FLACWriter.build(channels: source))
        let start = try XCTUnwrap(FLACFrameDecoder.audioStart(bytes))
        bytes[start + 20] ^= 0x01  // inside the first VERBATIM subframe
        XCTAssertNil(FLACFrameDecoder.decode(bytes, channelCount: 1, totalSamples: 9000))
    }

    func testWriterRejectsBadInput() {
        XCTAssertNil(FLACWriter.build(channels: []))
        XCTAssertNil(FLACWriter.build(channels: [[]]))
        XCTAssertNil(FLACWriter.build(channels: [[1, 2], [1]]))
        XCTAssertNil(FLACWriter.build(channels: [[1], [1], [1]]))
    }

    func testFrameLengthsInStreamInfo() throws {
        let bytes = try XCTUnwrap(FLACWriter.build(channels: FixtureSignal.channels(sampleCount: 10000, channelCount: 1)))
        // STREAMINFO data starts at offset 8: min/max block (2+2), min/max frame (3+3).
        var reader = ByteReader(bytes, range: 8 ..< bytes.count)
        XCTAssertEqual(reader.readU16BE(), 4096)
        XCTAssertEqual(reader.readU16BE(), 4096)
        let minFrame = try XCTUnwrap(reader.readU24BE())
        let maxFrame = try XCTUnwrap(reader.readU24BE())
        XCTAssertGreaterThan(minFrame, 0)
        XCTAssertGreaterThanOrEqual(maxFrame, minFrame)
    }

    func testRepeatedArtistCommentsAndKeyCase() throws {
        let comments = [
            FLACComment(key: "artist", value: "Primo"),
            FLACComment(key: "Artist", value: "Secondo"),
            FLACComment(key: "ARTIST", value: "Terzo"),
            FLACComment(key: "title", value: "Brano"),
            FLACComment(key: "Albumartist", value: "Gruppo"),
            FLACComment(key: "tracknumber", value: "3/12"),
            FLACComment(key: "TRACKTOTAL", value: "14"),
            FLACComment(key: "date", value: "2019"),
        ]
        let bytes = try XCTUnwrap(
            FLACWriter.build(
                channels: FixtureSignal.channels(sampleCount: 100),
                metadata: FLACWriter.Metadata(comments: comments)))
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.artists, ["Primo", "Secondo", "Terzo"])
        XCTAssertEqual(flac.tags.artist, "Primo; Secondo; Terzo")
        XCTAssertEqual(flac.tags.title, "Brano")
        XCTAssertEqual(flac.tags.albumArtist, "Gruppo")
        XCTAssertEqual(flac.tags.trackNumber, 3)
        XCTAssertEqual(flac.tags.trackTotal, 14, "TRACKTOTAL wins over the total in TRACKNUMBER")
        XCTAssertEqual(flac.tags.year, 2019)
        XCTAssertEqual(flac.comments.count, comments.count)
    }

    func testLeadingID3TagIsSkipped() throws {
        let id3 = ID3v2Writer.build(tags: TagSet(title: "Ignorato"))
        let flacBytes = try taggedFile(sampleCount: 1000)
        let bytes = id3 + flacBytes
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.totalSamples, 1000)
        assertTags(flac.tags, FixtureTags.flac, "flac behind ID3")
    }

    func testUntaggedFileHasOnlyStreamInfo() throws {
        let bytes = try XCTUnwrap(FLACWriter.build(channels: FixtureSignal.channels(sampleCount: 100)))
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.blockTypes, [0])
        XCTAssertTrue(flac.tags.isEmpty)
        XCTAssertNil(flac.vendor)
    }

    func testTruncatedMetadataKeepsCompleteBlocks() throws {
        let bytes = try taggedFile()
        // Cut inside the PICTURE block: STREAMINFO and VORBIS_COMMENT survive, the picture does not.
        let pictureStart = try XCTUnwrap(firstIndex(of: [0x89, 0x50, 0x4E, 0x47], in: bytes))
        let flac = try XCTUnwrap(FLACMetadata.parse(Array(bytes[0 ..< pictureStart + 100])))
        XCTAssertEqual(flac.blockTypes, [0, 4])
        XCTAssertTrue(flac.pictures.isEmpty)
        XCTAssertEqual(flac.tags.album, "Sintetico Vol. 1")
        XCTAssertNil(FLACMetadata.parse(Array(bytes[0 ..< 20])))
    }
}

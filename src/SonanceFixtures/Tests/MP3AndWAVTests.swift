import SonanceCore
import SonanceFixtures
import XCTest

final class MP3SilentFramesTests: XCTestCase {
    func testFramesAreContiguousAndWellFormed() {
        let bytes = MP3SilentFrames.frames(count: 5)
        XCTAssertEqual(bytes.count, 5 * 417)
        for index in 0 ..< 5 {
            let start = index * 417
            XCTAssertEqual(Array(bytes[start ..< start + 4]), [0xFF, 0xFB, 0x90, 0xC0], "frame \(index)")
            XCTAssertTrue(bytes[start + 4 ..< start + 417].allSatisfy { $0 == 0 }, "side info and main data are zero")
        }
    }

    func testHeaderFieldsAndFrameLength() {
        let header = MP3SilentFrames.header
        XCTAssertEqual(header[0], 0xFF)
        XCTAssertEqual(header[1] & 0xE0, 0xE0, "sync")
        XCTAssertEqual((header[1] >> 3) & 3, 3, "MPEG-1")
        XCTAssertEqual((header[1] >> 1) & 3, 1, "Layer III")
        XCTAssertEqual(header[1] & 1, 1, "no CRC")
        XCTAssertEqual(header[2] >> 4, 9, "128 kbps")
        XCTAssertEqual((header[2] >> 2) & 3, 0, "44.1 kHz")
        XCTAssertEqual((header[2] >> 1) & 1, 0, "no padding")
        XCTAssertEqual(header[3] >> 6, 3, "mono")
        XCTAssertEqual(144 * 128_000 / 44_100, MP3SilentFrames.frameLength)
    }

    func testFileLayout() throws {
        let tag = ID3v2Writer.build(tags: TagSet(title: "T"))
        let file = MP3SilentFrames.file(frameCount: 39, id3: tag)
        XCTAssertEqual(file.count, tag.count + 39 * 417)
        XCTAssertEqual(Array(file[tag.count ..< tag.count + 4]), MP3SilentFrames.header)
        // 39 frames of 1152 samples at 44.1 kHz is about one second.
        XCTAssertEqual(Double(39 * MP3SilentFrames.samplesPerFrame) / 44100.0, 1.0, accuracy: 0.05)
        XCTAssertNil(ID3v2.parse(MP3SilentFrames.file()), "untagged")
        XCTAssertTrue(MP3SilentFrames.frames(count: 0).isEmpty)
    }
}

final class WAVRoundTripTests: XCTestCase {
    private struct Chunk {
        var id: String
        var size: Int
    }

    private func walk(_ bytes: [UInt8]) -> [Chunk] {
        var chunks: [Chunk] = []
        var reader = ByteReader(bytes, range: 12 ..< bytes.count)
        while reader.remaining >= 8 {
            guard let idBytes = reader.readBytes(4), let size = reader.readU32LE() else { break }
            chunks.append(Chunk(id: String(decoding: idBytes, as: UTF8.self), size: Int(size)))
            guard reader.skip(Int(size) + Int(size & 1)) else { break }
        }
        return chunks
    }

    func testContainerStructure() throws {
        let channels = FixtureSignal.channels(sampleCount: 1000, channelCount: 2)
        let bytes = try XCTUnwrap(
            WAVWriter.build(channels: channels, info: FixtureTags.wavInfo, id3: ID3v2Writer.build(tags: TagSet(title: "x"))))
        XCTAssertEqual(Array(bytes[0 ..< 4]), asciiBytes("RIFF"))
        XCTAssertEqual(Array(bytes[8 ..< 12]), asciiBytes("WAVE"))
        var reader = ByteReader(bytes, range: 4 ..< 8)
        XCTAssertEqual(reader.readU32LE(), UInt32(bytes.count - 8))
        let chunks = walk(bytes)
        XCTAssertEqual(chunks.map { $0.id }, ["fmt ", "data", "LIST", "id3 "])
        XCTAssertEqual(chunks[0].size, 16)
        XCTAssertEqual(chunks[1].size, 1000 * 2 * 2)
        XCTAssertEqual(bytes.count % 2, 0, "every chunk is padded to an even size")

        // fmt: PCM, 2 channels, 44100 Hz, byte rate, block align, 16 bits.
        var format = ByteReader(bytes, range: 20 ..< 36)
        XCTAssertEqual(format.readU16LE(), 1)
        XCTAssertEqual(format.readU16LE(), 2)
        XCTAssertEqual(format.readU32LE(), 44100)
        XCTAssertEqual(format.readU32LE(), 176_400)
        XCTAssertEqual(format.readU16LE(), 4)
        XCTAssertEqual(format.readU16LE(), 16)
    }

    func testSamplesAreInterleavedLittleEndian() throws {
        let bytes = try XCTUnwrap(WAVWriter.build(channels: [[1, -2], [3, 0x0102]]))
        let dataStart = 12 + 8 + 16 + 8
        XCTAssertEqual(Array(bytes[dataStart ..< dataStart + 8]), [1, 0, 3, 0, 0xFE, 0xFF, 0x02, 0x01])
    }

    func testOddSizedChunksArePadded() throws {
        // "Ab" + NUL = 3 bytes (odd): the INFO sub-chunk needs a pad byte and the parser must skip it.
        let tags = TagSet(title: "Ab")
        let bytes = try XCTUnwrap(WAVWriter.build(channels: [[0, 0, 0]], info: tags))
        XCTAssertEqual(bytes.count % 2, 0)
        let parsed = try XCTUnwrap(RIFFTags.parse(bytes))
        XCTAssertEqual(parsed.info?.title, "Ab")
        XCTAssertEqual(parsed.chunkIDs, ["fmt ", "data", "LIST"])
    }

    func testPlainInfoFixtureIsAsciiAndUTF8VariantIsNot() throws {
        for value in [FixtureTags.wavInfo.title, FixtureTags.wavInfo.artist, FixtureTags.wavInfo.album, FixtureTags.wavInfo.genre] {
            let text = try XCTUnwrap(value)
            for byte in text.utf8 { XCTAssertLessThan(byte, 0x80, text) }
        }
        let utf8 = try XCTUnwrap(FixtureTags.wavInfoUTF8.artist)
        XCTAssertTrue(utf8.utf8.contains(where: { $0 >= 0x80 }))
        let bytes = try XCTUnwrap(WAVWriter.build(channels: FixtureSignal.channels(channelCount: 2), info: FixtureTags.wavInfoUTF8))
        let parsed = try XCTUnwrap(RIFFTags.parse(bytes))
        assertTags(parsed.merged, FixtureTags.wavInfoUTF8, "INFO utf8")
    }

    func testInfoRoundTrip() throws {
        let bytes = try XCTUnwrap(WAVWriter.build(channels: FixtureSignal.channels(channelCount: 2), info: FixtureTags.wavInfo))
        let parsed = try XCTUnwrap(RIFFTags.parse(bytes))
        XCTAssertNil(parsed.id3)
        assertTags(try XCTUnwrap(parsed.info), FixtureTags.wavInfo, "INFO")
        assertTags(parsed.merged, FixtureTags.wavInfo, "INFO merged")
        XCTAssertNil(parsed.merged.artwork)
        XCTAssertNil(parsed.merged.albumArtist)
        XCTAssertNil(parsed.merged.discNumber)
        XCTAssertTrue(parsed.merged.replayGain.isEmpty)
    }

    func testID3ChunkRoundTripWithBothCaseSpellings() throws {
        let id3 = ID3v2Writer.build(
            tags: FixtureTags.full,
            options: .init(version: .v23, iTunNORM: FixtureTags.iTunNORMString))
        for chunkID in ["id3 ", "ID3 "] {
            let bytes = try XCTUnwrap(WAVWriter.build(channels: [[0, 1, 2]], id3: id3, id3ChunkID: chunkID))
            let parsed = try XCTUnwrap(RIFFTags.parse(bytes))
            XCTAssertNil(parsed.info)
            XCTAssertNotNil(parsed.id3, chunkID)
            assertTags(parsed.merged, FixtureTags.full, "ID3 chunk \(chunkID)")
        }
    }

    func testID3WinsOverInfoButInfoFillsGaps() throws {
        let info = TagSet(title: "Dal LIST", artist: "Artista INFO", album: "Album INFO", year: 1999)
        let id3 = ID3v2Writer.build(
            tags: TagSet(title: "Da ID3", artist: "Artista ID3"),
            options: .init(version: .v24))
        let bytes = try XCTUnwrap(WAVWriter.build(channels: [[0, 0]], info: info, id3: id3))
        let parsed = try XCTUnwrap(RIFFTags.parse(bytes))
        XCTAssertEqual(parsed.merged.title, "Da ID3")
        XCTAssertEqual(parsed.merged.artist, "Artista ID3")
        XCTAssertEqual(parsed.merged.album, "Album INFO")
        XCTAssertEqual(parsed.merged.year, 1999)
        XCTAssertEqual(parsed.info?.title, "Dal LIST")
        XCTAssertEqual(parsed.id3?.tags.title, "Da ID3")
    }

    func testInfoTextEncodings() throws {
        // INFO text is UTF-8 when valid, Latin-1 otherwise.
        func listChunk(_ text: [UInt8]) -> [UInt8] {
            let sub = WAVWriter.chunk("INAM", text + [0])
            return WAVWriter.chunk("LIST", asciiBytes("INFO") + sub)
        }
        func wav(_ list: [UInt8]) -> [UInt8] {
            var body = asciiBytes("WAVE")
            body += list
            var out = asciiBytes("RIFF")
            out += [UInt8(body.count), 0, 0, 0]
            return out + body
        }
        let utf8 = try XCTUnwrap(RIFFTags.parse(wav(listChunk(asciiBytes("Città")))))
        XCTAssertEqual(utf8.info?.title, "Città")
        let latin1 = try XCTUnwrap(RIFFTags.parse(wav(listChunk([0x43, 0x69, 0x74, 0x74, 0xE0]))))
        XCTAssertEqual(latin1.info?.title, "Città")
    }

    func testTrackAndYearFields() throws {
        let tags = TagSet(trackNumber: 7, year: 1985)
        let bytes = try XCTUnwrap(WAVWriter.build(channels: [[0]], info: tags))
        let parsed = try XCTUnwrap(RIFFTags.parse(bytes))
        XCTAssertEqual(parsed.info?.trackNumber, 7)
        XCTAssertEqual(parsed.info?.year, 1985)
    }

    func testWriterRejectsBadInput() {
        XCTAssertNil(WAVWriter.build(channels: []))
        XCTAssertNil(WAVWriter.build(channels: [[1], [1], [1]]))
        XCTAssertNil(WAVWriter.build(channels: [[1, 2], [1]]))
    }
}

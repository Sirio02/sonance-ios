import SonanceCore
import XCTest

/// Parsers fed with bytes written by hand in this file (no writer involved).
final class TagParsersHandmadeTests: XCTestCase {
    // MARK: ID3v2

    private func id3Header(major: UInt8, flags: UInt8 = 0, bodySize: Int) -> [UInt8] {
        [0x49, 0x44, 0x33, major, 0, flags,
         UInt8((bodySize >> 21) & 0x7F), UInt8((bodySize >> 14) & 0x7F),
         UInt8((bodySize >> 7) & 0x7F), UInt8(bodySize & 0x7F)]
    }

    func testID3v22IsNotSupported() {
        let bytes = id3Header(major: 2, bodySize: 0)
        XCTAssertNil(ID3v2.parse(bytes))
        XCTAssertEqual(ID3v2.leadingTagSize(in: bytes), 10, "the size is still known, to skip the tag")
    }

    func testID3NotATag() {
        XCTAssertNil(ID3v2.parse([]))
        XCTAssertNil(ID3v2.parse([0x49, 0x44, 0x33]))
        XCTAssertNil(ID3v2.parse([UInt8](repeating: 0xFF, count: 32)))
        XCTAssertNil(ID3v2.leadingTagSize(in: [0x66, 0x4C, 0x61, 0x43, 0, 0, 0, 0, 0, 0]))
    }

    func testID3v23LatinFrame() throws {
        // TIT2 "Hi" (Latin-1) + TRCK "4/9".
        let title: [UInt8] = [0x54, 0x49, 0x54, 0x32, 0, 0, 0, 3, 0, 0, 0x00, 0x48, 0x69]
        let track: [UInt8] = [0x54, 0x52, 0x43, 0x4B, 0, 0, 0, 4, 0, 0, 0x00, 0x34, 0x2F, 0x39]
        let bytes = id3Header(major: 3, bodySize: title.count + track.count) + title + track
        let tag = try XCTUnwrap(ID3v2.parse(bytes))
        XCTAssertEqual(tag.majorVersion, 3)
        XCTAssertEqual(tag.frameIDs, ["TIT2", "TRCK"])
        XCTAssertEqual(tag.tags.title, "Hi")
        XCTAssertEqual(tag.tags.trackNumber, 4)
        XCTAssertEqual(tag.tags.trackTotal, 9)
        XCTAssertEqual(tag.totalSize, bytes.count)
    }

    func testID3v24MultipleValuesAndSyncSafeSizes() throws {
        // TPE1 UTF-8 "A\0B" (size 4 + 1 encoding byte = 5), TCON "(17)Rock".
        let artist: [UInt8] = [0x54, 0x50, 0x45, 0x31, 0, 0, 0, 5, 0, 0, 0x03, 0x41, 0x00, 0x42, 0x00]
        let genreText = Array("(17)Rock".utf8)
        var genre: [UInt8] = [0x54, 0x43, 0x4F, 0x4E, 0, 0, 0, UInt8(genreText.count + 1), 0, 0, 0x03]
        genre += genreText
        let bytes = id3Header(major: 4, bodySize: artist.count + genre.count) + artist + genre
        let tag = try XCTUnwrap(ID3v2.parse(bytes))
        XCTAssertEqual(tag.tags.artist, "A; B")
        XCTAssertEqual(tag.tags.genre, "Rock")
    }

    func testID3BareGenreReferenceIsKeptRaw() throws {
        let text = Array("(17)".utf8)
        var frame: [UInt8] = [0x54, 0x43, 0x4F, 0x4E, 0, 0, 0, UInt8(text.count + 1), 0, 0, 0x00]
        frame += text
        let tag = try XCTUnwrap(ID3v2.parse(id3Header(major: 3, bodySize: frame.count) + frame))
        XCTAssertEqual(tag.tags.genre, "(17)")
    }

    func testID3PaddingStopsTheFrameLoop() throws {
        let title: [UInt8] = [0x54, 0x49, 0x54, 0x32, 0, 0, 0, 2, 0, 0, 0x00, 0x41]
        let bytes = id3Header(major: 3, bodySize: title.count + 40) + title + [UInt8](repeating: 0, count: 40)
        let tag = try XCTUnwrap(ID3v2.parse(bytes))
        XCTAssertEqual(tag.frameIDs, ["TIT2"])
        XCTAssertEqual(tag.tags.title, "A")
    }

    func testID3OversizedDeclaredLengthsAreRefused() {
        XCTAssertNil(ID3v2.parse(id3Header(major: 4, bodySize: 0x0FFF_FFFF) + [UInt8](repeating: 0, count: 20)))
        // A v2.3 frame that declares 2 GiB.
        let frame: [UInt8] = [0x54, 0x49, 0x54, 0x32, 0x7F, 0xFF, 0xFF, 0xFF, 0, 0, 0x00, 0x41]
        XCTAssertNil(ID3v2.parse(id3Header(major: 3, bodySize: frame.count) + frame))
    }

    func testID3TruncatedFrameKeepsEarlierFrames() throws {
        let title: [UInt8] = [0x54, 0x49, 0x54, 0x32, 0, 0, 0, 2, 0, 0, 0x00, 0x41]
        let album: [UInt8] = [0x54, 0x41, 0x4C, 0x42, 0, 0, 0, 50, 0, 0, 0x00, 0x42]  // declares 50 bytes
        let bytes = id3Header(major: 3, bodySize: 200) + title + album
        let tag = try XCTUnwrap(ID3v2.parse(bytes))
        XCTAssertEqual(tag.tags.title, "A")
        XCTAssertNil(tag.tags.album)
    }

    // MARK: FLAC

    private func streamInfoBlock(sampleRate: UInt64, channels: UInt64, bits: UInt64, total: UInt64) -> [UInt8] {
        var info = [UInt8](repeating: 0, count: 34)
        info[0] = 0x10  // min block size 4096
        info[2] = 0x10  // max block size 4096
        let packed = (sampleRate << 44) | ((channels - 1) << 41) | ((bits - 1) << 36) | total
        for index in 0 ..< 8 {
            info[10 + index] = UInt8(truncatingIfNeeded: packed >> UInt64(56 - 8 * index))
        }
        return info
    }

    func testFLACStreamInfoOnly() throws {
        var bytes: [UInt8] = [0x66, 0x4C, 0x61, 0x43, 0x80, 0, 0, 34]
        bytes += streamInfoBlock(sampleRate: 44100, channels: 2, bits: 16, total: 123_456)
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.sampleRate, 44100)
        XCTAssertEqual(flac.channels, 2)
        XCTAssertEqual(flac.bitsPerSample, 16)
        XCTAssertEqual(flac.totalSamples, 123_456)
        XCTAssertEqual(flac.blockTypes, [0])
        XCTAssertTrue(flac.tags.isEmpty)
        XCTAssertNil(flac.vendor)
    }

    func testFLACVorbisCommentsCaseInsensitiveAndRepeatedArtist() throws {
        func entry(_ text: String) -> [UInt8] {
            let utf8 = Array(text.utf8)
            return [UInt8(utf8.count), 0, 0, 0] + utf8
        }
        let entries = ["artist=One", "ARTIST=Two", "Title=Song", "ALBUM ARTIST=Group", "TRACKNUMBER=3/12",
                       "date=2019-05-03", "DISCNUMBER=1", "TOTALDISCS=2", "REPLAYGAIN_TRACK_GAIN=-6.54 dB",
                       "REPLAYGAIN_TRACK_PEAK=0.988", "noequalsign", "=novalue"]
        var comment: [UInt8] = [3, 0, 0, 0, 0x61, 0x62, 0x63]  // vendor "abc"
        comment += [UInt8(entries.count), 0, 0, 0]
        for text in entries { comment += entry(text) }

        var bytes: [UInt8] = [0x66, 0x4C, 0x61, 0x43, 0x00, 0, 0, 34]
        bytes += streamInfoBlock(sampleRate: 48000, channels: 1, bits: 24, total: 0)
        bytes += [0x84, 0, UInt8(comment.count >> 8), UInt8(comment.count & 0xFF)] + comment

        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.sampleRate, 48000)
        XCTAssertEqual(flac.bitsPerSample, 24)
        XCTAssertEqual(flac.vendor, "abc")
        XCTAssertEqual(flac.artists, ["One", "Two"])
        XCTAssertEqual(flac.tags.artist, "One; Two")
        XCTAssertEqual(flac.tags.title, "Song")
        XCTAssertEqual(flac.tags.albumArtist, "Group")
        XCTAssertEqual(flac.tags.trackNumber, 3)
        XCTAssertEqual(flac.tags.trackTotal, 12)
        XCTAssertEqual(flac.tags.year, 2019)
        XCTAssertEqual(flac.tags.discNumber, 1)
        XCTAssertEqual(flac.tags.discTotal, 2)
        XCTAssertEqual(flac.tags.replayGain.trackGainDB, -6.54)
        XCTAssertEqual(flac.tags.replayGain.trackPeak, 0.988)
        XCTAssertEqual(flac.comments.count, 10, "entries without a key are dropped")
    }

    func testFLACRejectsWrongStructure() {
        XCTAssertNil(FLACMetadata.parse([]))
        XCTAssertNil(FLACMetadata.parse([0x66, 0x4C, 0x61, 0x43]))
        // First block is not STREAMINFO.
        XCTAssertNil(FLACMetadata.parse([0x66, 0x4C, 0x61, 0x43, 0x81, 0, 0, 0]))
        // STREAMINFO of the wrong length.
        XCTAssertNil(FLACMetadata.parse([0x66, 0x4C, 0x61, 0x43, 0x80, 0, 0, 2, 0, 0]))
        // Forbidden block type 127.
        var bytes: [UInt8] = [0x66, 0x4C, 0x61, 0x43, 0x00, 0, 0, 34]
        bytes += streamInfoBlock(sampleRate: 44100, channels: 2, bits: 16, total: 1)
        bytes += [0xFF, 0, 0, 0]
        XCTAssertNil(FLACMetadata.parse(bytes))
    }

    func testFLACHugeDeclaredLengthsDoNotAllocate() throws {
        // PICTURE whose data length is 4 GiB - 1, and a Vorbis block whose lengths are 4 GiB - 1.
        var picture: [UInt8] = [0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0]  // type, mime length 0, description length 0
        picture += [UInt8](repeating: 0, count: 16)
        picture += [0xFF, 0xFF, 0xFF, 0xFF]
        let vorbis: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0, 0]

        var bytes: [UInt8] = [0x66, 0x4C, 0x61, 0x43, 0x00, 0, 0, 34]
        bytes += streamInfoBlock(sampleRate: 44100, channels: 2, bits: 16, total: 1)
        bytes += [0x04, 0, 0, UInt8(vorbis.count)] + vorbis
        bytes += [0x86, 0, 0, UInt8(picture.count)] + picture
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertTrue(flac.pictures.isEmpty)
        XCTAssertTrue(flac.comments.isEmpty)
        XCTAssertEqual(flac.blockTypes, [0, 4, 6])
    }

    func testFLACSkipsLeadingID3() throws {
        let tag = id3Header(major: 3, bodySize: 4) + [0, 0, 0, 0]
        var bytes = tag + [0x66, 0x4C, 0x61, 0x43, 0x80, 0, 0, 34]
        bytes += streamInfoBlock(sampleRate: 44100, channels: 2, bits: 16, total: 5)
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.totalSamples, 5)
    }

    // MARK: RIFF and MP4

    func testRIFFRejectsOtherData() {
        XCTAssertNil(RIFFTags.parse([]))
        XCTAssertNil(RIFFTags.parse(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("AVI ".utf8)))
        XCTAssertNil(RIFFTags.parse([UInt8](repeating: 0x41, count: 64)))
    }

    func testRIFFWithoutTagsHasNoInfoAndNoID3() throws {
        var bytes = Array("RIFF".utf8) + [4, 0, 0, 0] + Array("WAVE".utf8)
        bytes += Array("data".utf8) + [2, 0, 0, 0, 1, 2]
        let tags = try XCTUnwrap(RIFFTags.parse(bytes))
        XCTAssertNil(tags.info)
        XCTAssertNil(tags.id3)
        XCTAssertTrue(tags.merged.isEmpty)
        XCTAssertEqual(tags.chunkIDs, ["data"])
    }

    func testRIFFOversizedTagChunkIsRefused() {
        var bytes = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVE".utf8)
        bytes += Array("LIST".utf8) + [0xF0, 0xFF, 0xFF, 0xFF] + Array("INFO".utf8)
        XCTAssertNil(RIFFTags.parse(bytes))
    }

    func testMP4WithoutMoovIsNil() {
        XCTAssertNil(MP4Tags.parse([]))
        XCTAssertNil(MP4Tags.parse([UInt8](repeating: 0x41, count: 40)))
        // ftyp only.
        let ftyp: [UInt8] = [0, 0, 0, 12] + Array("ftyp".utf8) + Array("M4A ".utf8)
        XCTAssertNil(MP4Tags.parse(ftyp))
    }

    func testMP4OversizedMoovIsRefused() {
        let huge: [UInt8] = [0x7F, 0xFF, 0xFF, 0xFF] + Array("moov".utf8) + [UInt8](repeating: 0, count: 16)
        XCTAssertNil(MP4Tags.parse(huge))
        // 64-bit size field: 2^40.
        let huge64: [UInt8] = [0, 0, 0, 1] + Array("moov".utf8) + [0, 0, 1, 0, 0, 0, 0, 0] + [UInt8](repeating: 0, count: 16)
        XCTAssertNil(MP4Tags.parse(huge64))
    }

    func testMP4EmptyMoovGivesEmptyTags() {
        let moov: [UInt8] = [0, 0, 0, 8] + Array("moov".utf8)
        XCTAssertEqual(MP4Tags.parse(moov), TagSet())
    }

    func testMP4BoxWalkerHandlesSizeZeroAndLargeSize() {
        // Box A (size 1 + 64-bit size 20), box B (size 0 = to the end).
        var bytes: [UInt8] = [0, 0, 0, 1] + Array("aaaa".utf8) + [0, 0, 0, 0, 0, 0, 0, 20] + [1, 2, 3, 4]
        bytes += [0, 0, 0, 0] + Array("bbbb".utf8) + [9, 9, 9]
        let boxes = MP4Boxes.children(in: bytes, range: 0 ..< bytes.count)
        XCTAssertEqual(boxes.map { $0.type }, ["aaaa", "bbbb"])
        XCTAssertEqual(boxes[0].headerSize, 16)
        XCTAssertEqual(boxes[0].end, 20)
        XCTAssertEqual(boxes[1].start, 20)
        XCTAssertEqual(boxes[1].end, bytes.count)
        XCTAssertFalse(boxes[1].isTruncated)
    }
}

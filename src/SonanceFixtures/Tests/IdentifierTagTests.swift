import SonanceCore
import SonanceFixtures
import XCTest

/// Catalog identifiers written the way MusicBrainz Picard writes them, read back by Sonance's own readers (ADR 0034 #3).
/// MP4 is covered in `MP4InjectorTests`. Every value is invented.
final class IdentifierTagTests: XCTestCase {
    private let tags = FixtureTags.identified

    func testID3UFIDTXXXAndTSRCInBothVersions() throws {
        for version in [ID3v2Writer.Version.v23, .v24] {
            let tag = try XCTUnwrap(ID3v2.parse(ID3v2Writer.build(tags: tags, options: .init(version: version))))
            XCTAssertTrue(tag.frameIDs.contains("UFID"), "\(version)")
            XCTAssertEqual(tag.tags.recordingMBID, tags.recordingMBID, "\(version)")
            XCTAssertEqual(tag.tags.releaseGroupMBID, tags.releaseGroupMBID, "\(version)")
            XCTAssertEqual(tag.tags.isrc, tags.isrc, "\(version)")
            XCTAssertEqual(tag.tags.title, "Lanterna")
        }
    }

    func testID3UFIDOfAnotherOwnerIsIgnored() throws {
        let other = ID3v2Writer.frame(
            id: "UFID", payload: Array("http://example.invalid".utf8) + [0] + Array("0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0".utf8),
            version: .v24, formatFlags: 0)
        let tag = try XCTUnwrap(ID3v2.parse(ID3v2Writer.tag(frames: [other], version: .v24, flags: 0, paddingBytes: 0,
                                                             unsynchroniseBody: false)))
        XCTAssertNil(tag.tags.recordingMBID)
    }

    func testFLACVorbisKeys() throws {
        let metadata = FLACWriter.Metadata(comments: FLACWriter.vorbisComments(from: tags))
        let bytes = try XCTUnwrap(FLACWriter.build(channels: FixtureSignal.channels(sampleCount: 4410), metadata: metadata))
        let flac = try XCTUnwrap(FLACMetadata.parse(bytes))
        XCTAssertEqual(flac.tags.recordingMBID, tags.recordingMBID)
        XCTAssertEqual(flac.tags.releaseGroupMBID, tags.releaseGroupMBID)
        XCTAssertEqual(flac.tags.isrc, tags.isrc)
    }

    func testReleaseTrackIDIsNotTheRecording() throws {
        // MUSICBRAINZ_RELEASETRACKID is the release track: it must not be read as the recording.
        let comments = [FLACComment(key: "MUSICBRAINZ_RELEASETRACKID", value: "0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0")]
        let bytes = try XCTUnwrap(FLACWriter.build(
            channels: FixtureSignal.channels(sampleCount: 4410), metadata: FLACWriter.Metadata(comments: comments)))
        XCTAssertNil(try XCTUnwrap(FLACMetadata.parse(bytes)).tags.recordingMBID)
    }

    func testExistingFixturesCarryNoIdentifiers() throws {
        let tag = try XCTUnwrap(ID3v2.parse(ID3v2Writer.build(tags: FixtureTags.full)))
        XCTAssertNil(tag.tags.recordingMBID)
        XCTAssertNil(tag.tags.releaseGroupMBID)
        XCTAssertNil(tag.tags.isrc)
        XCTAssertFalse(tag.frameIDs.contains("UFID"))
    }

    func testFillingTakesMissingIdentifiers() {
        let system = TagSet(title: "Lanterna", artist: "Banda Sintetica")
        let merged = system.filling(from: tags)
        XCTAssertEqual(merged.recordingMBID, tags.recordingMBID)
        XCTAssertEqual(merged.releaseGroupMBID, tags.releaseGroupMBID)
        XCTAssertEqual(merged.isrc, tags.isrc)
    }
}

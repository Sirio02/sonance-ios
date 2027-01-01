// The list of synthetic audio fixtures for spike S0.5 and the bytes of the pure ones. Pure, no Foundation.
// The M4A fixtures need an Apple encoder (AVAudioFile) plus `MP4MetadataInjector`: they are only listed.

import SonanceCore

public enum FixtureKind: String, Sendable {
    case mp3
    case flac
    case wav
    case m4aAAC
    case m4aALAC
}

public struct FixtureSpec: Sendable, Equatable {
    public let id: String
    public let kind: FixtureKind
    public let fileExtension: String
    /// What a correct reader returns: the tags this container can carry (empty for untagged controls).
    public let expected: TagSet
    /// Raw iTunNORM string to embed when `expected.iTunNormGainDB` is set.
    public let iTunNORM: String?
    /// True for M4A: bytes come from an Apple encoder + `MP4MetadataInjector`, not from `FixtureCatalog.bytes`.
    public let needsAppleEncoder: Bool
    public let note: String
}

public enum FixtureCatalog {
    public static let all: [FixtureSpec] = [
        FixtureSpec(
            id: "mp3-id3v23", kind: .mp3, fileExtension: "mp3",
            expected: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString, needsAppleEncoder: false,
            note: "ID3v2.3: UTF-16 text, TYER, APIC, TXXX REPLAYGAIN_*, COMM iTunNORM; 128 bytes of padding."),
        FixtureSpec(
            id: "mp3-id3v24", kind: .mp3, fileExtension: "mp3",
            expected: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString, needsAppleEncoder: false,
            note: "ID3v2.4: UTF-8 text, TDRC, APIC, TXXX REPLAYGAIN_*, COMM iTunNORM."),
        FixtureSpec(
            id: "mp3-untagged", kind: .mp3, fileExtension: "mp3",
            expected: TagSet(), iTunNORM: nil, needsAppleEncoder: false,
            note: "Silent MPEG-1 Layer III frames, no tag."),
        FixtureSpec(
            id: "flac-tagged", kind: .flac, fileExtension: "flac",
            expected: FixtureTags.flac, iTunNORM: nil, needsAppleEncoder: false,
            note: "Vorbis comments + PICTURE (front cover) + PADDING; no iTunNORM in FLAC."),
        FixtureSpec(
            id: "flac-untagged", kind: .flac, fileExtension: "flac",
            expected: TagSet(), iTunNORM: nil, needsAppleEncoder: false,
            note: "STREAMINFO only."),
        FixtureSpec(
            id: "wav-info", kind: .wav, fileExtension: "wav",
            expected: FixtureTags.wavInfo, iTunNORM: nil, needsAppleEncoder: false,
            note: "LIST/INFO only, ASCII values: no album artist, disc, artwork or ReplayGain fields exist in INFO."),
        FixtureSpec(
            id: "wav-info-utf8", kind: .wav, fileExtension: "wav",
            expected: FixtureTags.wavInfoUTF8, iTunNORM: nil, needsAppleEncoder: false,
            note: "LIST/INFO with non-ASCII values written as UTF-8 (INFO has no charset)."),
        FixtureSpec(
            id: "wav-id3", kind: .wav, fileExtension: "wav",
            expected: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString, needsAppleEncoder: false,
            note: "ID3v2.3 in an \"id3 \" chunk after the data chunk."),
        FixtureSpec(
            id: "wav-untagged", kind: .wav, fileExtension: "wav",
            expected: TagSet(), iTunNORM: nil, needsAppleEncoder: false,
            note: "fmt + data only."),
        FixtureSpec(
            id: "m4a-aac", kind: .m4aAAC, fileExtension: "m4a",
            expected: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString, needsAppleEncoder: true,
            note: "AAC from AVAudioFile, tags injected into moov > udta > meta > ilst."),
        FixtureSpec(
            id: "m4a-alac", kind: .m4aALAC, fileExtension: "m4a",
            expected: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString, needsAppleEncoder: true,
            note: "ALAC from AVAudioFile, tags injected into moov > udta > meta > ilst."),
        FixtureSpec(
            id: "m4a-untagged", kind: .m4aAAC, fileExtension: "m4a",
            expected: TagSet(), iTunNORM: nil, needsAppleEncoder: true,
            note: "AAC from AVAudioFile, left as the encoder wrote it."),
    ]

    public static func spec(id: String) -> FixtureSpec? {
        all.first(where: { $0.id == id })
    }

    /// File bytes of a pure fixture (MP3, FLAC, WAV); nil for M4A specs. Deterministic.
    public static func bytes(for spec: FixtureSpec) -> [UInt8]? {
        switch spec.id {
        case "mp3-id3v23":
            let tag = ID3v2Writer.build(
                tags: spec.expected,
                options: ID3v2Writer.Options(version: .v23, paddingBytes: 128, iTunNORM: spec.iTunNORM))
            return MP3SilentFrames.file(id3: tag)
        case "mp3-id3v24":
            let tag = ID3v2Writer.build(
                tags: spec.expected,
                options: ID3v2Writer.Options(version: .v24, iTunNORM: spec.iTunNORM))
            return MP3SilentFrames.file(id3: tag)
        case "mp3-untagged":
            return MP3SilentFrames.file()
        case "flac-tagged":
            let metadata = FLACWriter.Metadata(
                comments: FLACWriter.vorbisComments(from: spec.expected),
                picture: spec.expected.artwork,
                paddingBytes: 256)
            return FLACWriter.build(channels: FixtureSignal.channels(channelCount: 2), metadata: metadata)
        case "flac-untagged":
            return FLACWriter.build(channels: FixtureSignal.channels(channelCount: 2))
        case "wav-info", "wav-info-utf8":
            return WAVWriter.build(channels: FixtureSignal.channels(channelCount: 2), info: spec.expected)
        case "wav-id3":
            let tag = ID3v2Writer.build(
                tags: spec.expected,
                options: ID3v2Writer.Options(version: .v23, iTunNORM: spec.iTunNORM))
            return WAVWriter.build(channels: FixtureSignal.channels(channelCount: 2), id3: tag)
        case "wav-untagged":
            return WAVWriter.build(channels: FixtureSignal.channels(channelCount: 2))
        default:
            return nil
        }
    }
}

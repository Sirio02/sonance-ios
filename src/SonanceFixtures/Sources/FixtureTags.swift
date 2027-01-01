// Invented tag values and a deterministic test signal for the S0.5 fixtures. Everything here is fictional
// (the repository is public: no real artists, titles or covers).

import SonanceCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif

public enum FixtureTags {
    /// Raw iTunNORM (Sound Check) value: ten hex fields, leading space. Fields 0 and 1 are 100 and 80, so the
    /// gain is -10 * log10(100 / 1000) = +10 dB (see `ReplayGain.parseITunNorm`).
    public static let iTunNORMString =
        " 00000064 00000050 00001A2B 00001A2B 00000100 00000100 00007A12 00007A12 00000100 00000100"

    /// Gain `iTunNORMString` must decode to.
    public static let iTunNORMGainDB: Double = 10.0

    /// Every field filled: non-ASCII text, front-cover PNG, ReplayGain, iTunNORM gain.
    public static let full = TagSet(
        title: "Città di vetro – Ω 東京",
        artist: "Banda Ünïcode",
        album: "Sintetico Vol. 1",
        albumArtist: "Vari Artisti Sintetici",
        trackNumber: 3,
        trackTotal: 12,
        discNumber: 1,
        discTotal: 2,
        year: 2019,
        genre: "Elettronica",
        artwork: TagArtwork(bytes: PNGWriter.testImage(), mimeType: "image/png", pictureType: 3),
        replayGain: ReplayGainValues(trackGainDB: -6.54, trackPeak: 0.988, albumGainDB: -7.10, albumPeak: 1.0),
        iTunNormGainDB: iTunNORMGainDB)

    /// Invented catalog identifiers (ADR 0034 #3) on a few text fields: written the way Picard does by every writer.
    /// The IDs are made-up UUIDs and the ISRC a made-up code (country "ZZ").
    public static let identified = TagSet(
        title: "Lanterna",
        artist: "Banda Sintetica",
        album: "Sintetico Vol. 2",
        recordingMBID: "0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0",
        releaseGroupMBID: "11111111-2222-4333-8444-555555555555",
        isrc: "ZZX0K2600001")

    /// What a FLAC file can carry: `full` without iTunNORM (Vorbis comments have no such field).
    public static let flac: TagSet = {
        var tags = full
        tags.iTunNormGainDB = nil
        return tags
    }()

    /// What a LIST/INFO chunk can carry (title, artist, album, year, genre, track number), ASCII only:
    /// INFO has no charset field, so the plain case must not depend on how a reader guesses the encoding.
    public static let wavInfo = TagSet(
        title: "City of Glass",
        artist: "Banda Unicode",
        album: "Sintetico Vol. 1",
        trackNumber: 3,
        year: 2019,
        genre: "Elettronica")

    /// The same INFO fields with the non-ASCII values of `full` (written as UTF-8): measures the
    /// encoding question separately from `wavInfo`.
    public static let wavInfoUTF8 = TagSet(
        title: full.title,
        artist: full.artist,
        album: full.album,
        trackNumber: 3,
        year: 2019,
        genre: full.genre)
}

/// Deterministic quiet signal: a 440 Hz sine in the first half, digital zero in the second half (so a FLAC
/// encoder sees both VERBATIM and CONSTANT blocks).
public enum FixtureSignal {
    public static let sampleRate = 44100

    /// `channelCount` (1 or 2) channels of `sampleCount` samples. The right channel is the left halved.
    public static func channels(sampleCount: Int = 44100, channelCount: Int = 1) -> [[Int16]] {
        let count = max(0, sampleCount)
        var left: [Int16] = []
        left.reserveCapacity(count)
        for index in 0 ..< count {
            if index < count / 2 {
                let phase = 2.0 * Double.pi * 440.0 * Double(index) / Double(sampleRate)
                left.append(Int16(truncatingIfNeeded: Int((sin(phase) * 3000.0).rounded())))
            } else {
                left.append(0)
            }
        }
        if channelCount < 2 { return [left] }
        return [left, left.map { $0 / 2 }]
    }
}

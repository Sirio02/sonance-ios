// PCM 16-bit RIFF/WAVE writer with optional LIST/INFO and "id3 " chunks (spike S0.5). Pure, no Foundation.
//
// Layout: RIFF header, "fmt " (16 bytes), "data", then LIST/INFO and/or the ID3 chunk. Every chunk is padded
// to an even length. LIST/INFO carries title (INAM), artist (IART), album (IPRD), year (ICRD), genre (IGNR)
// and track number (ITRK, number only); album artist, disc, artwork and ReplayGain have no INFO field.

import SonanceCore

public enum WAVWriter {
    /// Interleaves `channels` (equal length) and writes a complete file. Nil for no channel, more than
    /// two channels, or unequal lengths.
    public static func build(
        channels: [[Int16]],
        sampleRate: Int = 44100,
        info: TagSet? = nil,
        id3: [UInt8]? = nil,
        id3ChunkID: String = "id3 "
    ) -> [UInt8]? {
        guard channels.count == 1 || channels.count == 2, let first = channels.first else { return nil }
        for channel in channels where channel.count != first.count { return nil }
        let channelCount = channels.count

        var data: [UInt8] = []
        data.reserveCapacity(first.count * channelCount * 2)
        for index in 0 ..< first.count {
            for channel in channels { data.appendU16LE(UInt16(bitPattern: channel[index])) }
        }

        var format: [UInt8] = []
        format.appendU16LE(1)  // PCM
        format.appendU16LE(UInt16(truncatingIfNeeded: channelCount))
        format.appendU32LE(UInt32(truncatingIfNeeded: sampleRate))
        format.appendU32LE(UInt32(truncatingIfNeeded: sampleRate * channelCount * 2))
        format.appendU16LE(UInt16(truncatingIfNeeded: channelCount * 2))
        format.appendU16LE(16)

        var body: [UInt8] = [0x57, 0x41, 0x56, 0x45]  // "WAVE"
        body.append(contentsOf: chunk("fmt ", format))
        body.append(contentsOf: chunk("data", data))
        if let info = info { body.append(contentsOf: infoChunk(for: info)) }
        if let id3 = id3 { body.append(contentsOf: chunk(id3ChunkID, id3)) }

        var out: [UInt8] = [0x52, 0x49, 0x46, 0x46]  // "RIFF"
        out.appendU32LE(UInt32(truncatingIfNeeded: body.count))
        out.append(contentsOf: body)
        return out
    }

    /// A LIST chunk of type INFO for `tags`.
    public static func infoChunk(for tags: TagSet) -> [UInt8] {
        var payload: [UInt8] = [0x49, 0x4E, 0x46, 0x4F]  // "INFO"
        func add(_ id: String, _ text: String?) {
            guard let text = text, !text.isEmpty else { return }
            var bytes = Array(text.utf8)
            bytes.append(0)  // NUL terminator is part of the size
            payload.append(contentsOf: chunk(id, bytes))
        }
        add("INAM", tags.title)
        add("IART", tags.artist)
        add("IPRD", tags.album)
        add("ICRD", tags.year.map { String($0) })
        add("IGNR", tags.genre)
        add("ITRK", tags.trackNumber.map { String($0) })
        return chunk("LIST", payload)
    }

    /// id, little-endian size, data, pad byte when the size is odd.
    public static func chunk(_ id: String, _ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = Array(id.utf8)
        out.appendU32LE(UInt32(truncatingIfNeeded: data.count))
        out.append(contentsOf: data)
        if data.count % 2 == 1 { out.append(0) }
        return out
    }
}

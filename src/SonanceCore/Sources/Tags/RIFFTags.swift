// RIFF/WAVE tag reader: LIST/INFO text chunks and an embedded ID3v2 chunk (import pipeline, ADR 0019 and 0030; origin: spike S0.5).
// Pure, no Foundation, never traps on bad input.
//
// LIST/INFO: INAM title, IART artist, IPRD album, ICRD date (first four digits = year), IGNR genre,
// ITRK or IPRT track ("3" or "3/12"). Text is UTF-8 when it is valid UTF-8, else Latin-1.
// An "id3 " or "ID3 " chunk holds a complete ID3v2 tag; when both exist the ID3 values win in `merged`.

public struct RIFFTags: Sendable, Equatable {
    /// Chunk IDs in file order (top level).
    public var chunkIDs: [String]
    /// Tags of the LIST/INFO chunk, nil when there is none.
    public var info: TagSet?
    /// The embedded ID3v2 tag, nil when there is none or it does not parse.
    public var id3: ID3v2Tag?
    /// `id3` over `info`: every field the ID3 tag has, the rest from INFO.
    public var merged: TagSet

    /// Nil when `bytes` is not a RIFF/WAVE file, or a tag chunk declares more than
    /// `ParserLimits.maxElementBytes`.
    public static func parse(_ bytes: [UInt8]) -> RIFFTags? {
        var reader = ByteReader(bytes)
        guard let riff = reader.readBytes(4), riff == [0x52, 0x49, 0x46, 0x46],
            reader.readU32LE() != nil,
            let wave = reader.readBytes(4), wave == [0x57, 0x41, 0x56, 0x45]
        else { return nil }

        var chunkIDs: [String] = []
        var info: TagSet?
        var id3: ID3v2Tag?

        while reader.remaining >= 8 {
            guard let idBytes = reader.readBytes(4), let sizeRaw = reader.readU32LE(),
                let size = Int(exactly: sizeRaw)
            else { break }
            let id = TagText.latin1(idBytes)
            chunkIDs.append(id)
            let isTagChunk = (id == "LIST" || id == "id3 " || id == "ID3 ")
            if isTagChunk && size > ParserLimits.maxElementBytes { return nil }
            let available = min(size, reader.remaining)
            if isTagChunk, let payload = reader.slice(available) {
                if id == "LIST" {
                    if info == nil { info = parseInfo(payload) }
                } else if id3 == nil {
                    id3 = ID3v2.parse(Array(payload.bytes[payload.position ..< payload.limit]))
                }
            } else if !isTagChunk {
                reader.skip(available)
            }
            if available < size { break }  // truncated
            if (size & 1) == 1 { reader.skip(1) }  // pad byte
        }

        var merged = TagSet()
        if let id3 = id3 { merged = id3.tags }
        if let info = info { merged = merged.filling(from: info) }
        return RIFFTags(chunkIDs: chunkIDs, info: info, id3: id3, merged: merged)
    }

    private static func parseInfo(_ chunk: ByteReader) -> TagSet? {
        var reader = chunk
        guard let form = reader.readBytes(4), form == [0x49, 0x4E, 0x46, 0x4F] else { return nil }
        var tags = TagSet()
        while reader.remaining >= 8 {
            guard let idBytes = reader.readBytes(4), let sizeRaw = reader.readU32LE(),
                let size = Int(exactly: sizeRaw), size <= reader.remaining,
                let data = reader.readBytes(size)
            else { break }
            if (size & 1) == 1 { reader.skip(1) }
            var end = data.count
            while end > 0 && data[end - 1] == 0 { end -= 1 }
            let textBytes = Array(data[0 ..< end])
            let text = TagText.utf8Strict(textBytes) ?? TagText.latin1(textBytes)
            if text.isEmpty { continue }
            switch TagText.latin1(idBytes) {
            case "INAM":
                if tags.title == nil { tags.title = text }
            case "IART":
                if tags.artist == nil { tags.artist = text }
            case "IPRD":
                if tags.album == nil { tags.album = text }
            case "ICRD":
                if tags.year == nil { tags.year = TagText.leadingYear(text) }
            case "IGNR":
                if tags.genre == nil { tags.genre = text }
            case "ITRK", "IPRT":
                if tags.trackNumber == nil {
                    let pair = TagText.numberPair(text)
                    tags.trackNumber = pair.number
                    tags.trackTotal = pair.total
                }
            default:
                break
            }
        }
        return tags
    }
}

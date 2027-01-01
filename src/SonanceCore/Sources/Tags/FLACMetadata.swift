// FLAC metadata reader: STREAMINFO, VORBIS_COMMENT, PICTURE (import pipeline, ADR 0019 and 0030; SPEC 9.2; format: RFC 9639; origin: spike S0.5).
// Pure, no Foundation, never traps on bad input. Audio frames are not touched.

/// One `KEY=value` pair of a Vorbis comment block, in file order. Keys are case-insensitive.
public struct FLACComment: Sendable, Equatable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct FLACMetadata: Sendable, Equatable {
    public var sampleRate: Int
    public var channels: Int
    public var bitsPerSample: Int
    /// 0 when the encoder did not know the length.
    public var totalSamples: UInt64
    public var vendor: String?
    public var comments: [FLACComment]
    public var pictures: [TagArtwork]
    /// Every ARTIST comment, in order (a FLAC file may repeat the key).
    public var artists: [String]
    /// Metadata block types in file order (0 STREAMINFO, 1 PADDING, 4 VORBIS_COMMENT, 6 PICTURE, ...).
    public var blockTypes: [Int]
    public var tags: TagSet

    /// Parses a FLAC stream, skipping an ID3v2 tag in front of "fLaC". Nil when the signature or the
    /// leading STREAMINFO block is missing or invalid. A truncated metadata section gives the blocks
    /// that are complete.
    public static func parse(_ bytes: [UInt8]) -> FLACMetadata? {
        var start = 0
        if let tagSize = ID3v2.leadingTagSize(in: bytes) {
            guard tagSize <= bytes.count else { return nil }
            start = tagSize
        }
        var reader = ByteReader(bytes, range: start ..< bytes.count)
        guard let magic = reader.readBytes(4), magic == [0x66, 0x4C, 0x61, 0x43] else { return nil }

        var streamInfo: StreamInfo?
        var vendor: String?
        var comments: [FLACComment] = []
        var pictures: [TagArtwork] = []
        var blockTypes: [Int] = []
        var isLast = false
        var isFirst = true

        while !isLast {
            guard let headerByte = reader.readU8(), let lengthRaw = reader.readU24BE() else { break }
            isLast = (headerByte & 0x80) != 0
            let type = Int(headerByte & 0x7F)
            let length = Int(lengthRaw)
            if type == 127 { return nil }  // forbidden block type
            if isFirst && type != 0 { return nil }  // STREAMINFO must come first
            isFirst = false
            guard length <= reader.remaining, var block = reader.slice(length) else { break }
            blockTypes.append(type)
            switch type {
            case 0:
                streamInfo = parseStreamInfo(&block)
                if streamInfo == nil { return nil }
            case 4:
                parseVorbisComment(&block, vendor: &vendor, comments: &comments)
            case 6:
                if let picture = parsePicture(&block) { pictures.append(picture) }
            default:
                break
            }
        }
        guard let info = streamInfo else { return nil }

        var artists: [String] = []
        for comment in comments where comment.key.uppercased() == "ARTIST" && !comment.value.isEmpty {
            artists.append(comment.value)
        }
        var artwork: TagArtwork?
        for picture in pictures where picture.pictureType == 3 {
            artwork = picture
            break
        }
        if artwork == nil { artwork = pictures.first }

        return FLACMetadata(
            sampleRate: info.sampleRate,
            channels: info.channels,
            bitsPerSample: info.bitsPerSample,
            totalSamples: info.totalSamples,
            vendor: vendor,
            comments: comments,
            pictures: pictures,
            artists: artists,
            blockTypes: blockTypes,
            tags: makeTags(comments: comments, artists: artists, artwork: artwork))
    }

    // MARK: Blocks

    private struct StreamInfo {
        var sampleRate: Int
        var channels: Int
        var bitsPerSample: Int
        var totalSamples: UInt64
    }

    private static func parseStreamInfo(_ block: inout ByteReader) -> StreamInfo? {
        guard block.remaining >= 34, block.skip(10), let packed = block.readU64BE() else { return nil }
        let sampleRate = Int((packed >> 44) & 0xFFFFF)
        let channels = Int((packed >> 41) & 0x7) + 1
        let bitsPerSample = Int((packed >> 36) & 0x1F) + 1
        let totalSamples = packed & 0xF_FFFF_FFFF
        return StreamInfo(
            sampleRate: sampleRate,
            channels: channels,
            bitsPerSample: bitsPerSample,
            totalSamples: totalSamples)
    }

    private static func parseVorbisComment(
        _ block: inout ByteReader,
        vendor: inout String?,
        comments: inout [FLACComment]
    ) {
        guard let vendorLengthRaw = block.readU32LE(),
            let vendorLength = Int(exactly: vendorLengthRaw),
            let vendorBytes = block.readBytes(vendorLength)
        else { return }
        if vendor == nil { vendor = TagText.utf8Lossy(vendorBytes) }
        guard let count = block.readU32LE() else { return }
        var index: UInt32 = 0
        while index < count {
            guard let lengthRaw = block.readU32LE(),
                let length = Int(exactly: lengthRaw),
                let entryBytes = block.readBytes(length)
            else { return }
            index += 1
            guard let separator = entryBytes.firstIndex(of: 0x3D), separator > 0 else { continue }
            let key = TagText.utf8Lossy(Array(entryBytes[0 ..< separator]))
            let value = TagText.utf8Lossy(Array(entryBytes[(separator + 1)...]))
            comments.append(FLACComment(key: key, value: value))
        }
    }

    private static func parsePicture(_ block: inout ByteReader) -> TagArtwork? {
        guard let typeRaw = block.readU32BE(),
            let mimeLengthRaw = block.readU32BE(),
            let mimeLength = Int(exactly: mimeLengthRaw),
            let mimeBytes = block.readBytes(mimeLength),
            let descriptionLengthRaw = block.readU32BE(),
            let descriptionLength = Int(exactly: descriptionLengthRaw),
            block.skip(descriptionLength),
            block.skip(16),  // width, height, depth, colour count
            let dataLengthRaw = block.readU32BE(),
            let dataLength = Int(exactly: dataLengthRaw),
            dataLength > 0,
            dataLength <= ParserLimits.maxElementBytes,
            let data = block.readBytes(dataLength)
        else { return nil }
        var mime = TagText.latin1(mimeBytes)
        if mime == "-->" { return nil }
        if mime.isEmpty { mime = TagText.sniffImageMime(data) }
        return TagArtwork(bytes: data, mimeType: mime, pictureType: Int(exactly: typeRaw))
    }

    // MARK: Mapping

    private static func makeTags(comments: [FLACComment], artists: [String], artwork: TagArtwork?) -> TagSet {
        var tags = TagSet()
        tags.title = value(comments, ["TITLE"])
        tags.artist = TagText.joined(artists)
        tags.album = value(comments, ["ALBUM"])
        tags.albumArtist = value(comments, ["ALBUMARTIST", "ALBUM ARTIST"])
        tags.genre = value(comments, ["GENRE"])
        tags.artwork = artwork

        if let text = value(comments, ["TRACKNUMBER"]) {
            let pair = TagText.numberPair(text)
            tags.trackNumber = pair.number
            tags.trackTotal = pair.total
        }
        if let text = value(comments, ["TRACKTOTAL", "TOTALTRACKS"]), let total = TagText.parseInt(text), total > 0 {
            tags.trackTotal = total
        }
        if let text = value(comments, ["DISCNUMBER"]) {
            let pair = TagText.numberPair(text)
            tags.discNumber = pair.number
            tags.discTotal = pair.total
        }
        if let text = value(comments, ["DISCTOTAL", "TOTALDISCS"]), let total = TagText.parseInt(text), total > 0 {
            tags.discTotal = total
        }
        if let text = value(comments, ["DATE", "YEAR"]) {
            tags.year = TagText.leadingYear(text)
        }
        if let text = value(comments, ["REPLAYGAIN_TRACK_GAIN"]) {
            tags.replayGain.trackGainDB = ReplayGain.parseGain(text)
        }
        if let text = value(comments, ["REPLAYGAIN_TRACK_PEAK"]) {
            tags.replayGain.trackPeak = ReplayGain.parsePeak(text)
        }
        if let text = value(comments, ["REPLAYGAIN_ALBUM_GAIN"]) {
            tags.replayGain.albumGainDB = ReplayGain.parseGain(text)
        }
        if let text = value(comments, ["REPLAYGAIN_ALBUM_PEAK"]) {
            tags.replayGain.albumPeak = ReplayGain.parsePeak(text)
        }
        // Picard: MUSICBRAINZ_TRACKID is the recording ID (MUSICBRAINZ_RELEASETRACKID is the release track).
        tags.recordingMBID = MusicIdentifiers.mbid(value(comments, ["MUSICBRAINZ_TRACKID"]))
        tags.releaseGroupMBID = MusicIdentifiers.mbid(value(comments, ["MUSICBRAINZ_RELEASEGROUPID"]))
        tags.isrc = MusicIdentifiers.isrc(value(comments, ["ISRC"]))
        return tags
    }

    /// First non-empty value among the given (upper-case) keys; earlier keys win.
    private static func value(_ comments: [FLACComment], _ keys: [String]) -> String? {
        for key in keys {
            for comment in comments where !comment.value.isEmpty && comment.key.uppercased() == key {
                return comment.value
            }
        }
        return nil
    }
}

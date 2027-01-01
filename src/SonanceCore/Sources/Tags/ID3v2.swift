// ID3v2.3 / ID3v2.4 reader (import pipeline, ADR 0019 and 0030; SPEC 9.2; origin: spike S0.5). Pure, no Foundation, never traps on bad input.
//
// Supported: tag header with unsynchronisation (v2.3 whole tag, v2.4 per-frame flag), extended header
// (skipped), footer (counted in `totalSize`), text encodings 0 Latin-1 / 1 UTF-16 with BOM / 2 UTF-16BE /
// 3 UTF-8, v2.4 NUL-separated multiple values (joined with "; " in the TagSet).
// Frames: TIT2 TPE1 TALB TPE2 TRCK TPOS TYER (v2.3) TDRC (v2.4) TCON APIC TXXX (REPLAYGAIN_*, MusicBrainz Release
// Group Id) COMM (iTunNORM) UFID (owner http://musicbrainz.org: the recording ID) TSRC (ISRC).
// Not supported: ID3v2.2 (3-letter frame IDs; `parse` returns nil), compressed or encrypted frames (skipped).
// TCON: a bare ID3v1 reference such as "(17)" or "17" is kept raw; "(17)Rock" gives "Rock".

public struct ID3v2Tag: Sendable, Equatable {
    public var majorVersion: Int
    public var revision: Int
    /// Frame IDs in file order (including frames the reader does not interpret).
    public var frameIDs: [String]
    public var tags: TagSet
    /// Header + declared body + footer, in bytes.
    public var totalSize: Int
}

public enum ID3v2 {
    struct Header {
        let majorVersion: Int
        let revision: Int
        let flags: UInt8
        let bodySize: Int

        var hasFooter: Bool { majorVersion == 4 && (flags & 0x10) != 0 }
        var totalSize: Int { 10 + bodySize + (hasFooter ? 10 : 0) }

        init?(_ bytes: [UInt8]) {
            guard bytes.count >= 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }
            guard bytes[3] >= 2, bytes[3] != 0xFF, bytes[4] != 0xFF else { return nil }
            var reader = ByteReader(bytes, range: 6 ..< 10)
            guard let size = reader.readSyncSafe32() else { return nil }
            self.majorVersion = Int(bytes[3])
            self.revision = Int(bytes[4])
            self.flags = bytes[5]
            self.bodySize = size
        }
    }

    /// Size of an ID3v2 tag (any version) at the start of `bytes`, header and footer included, or nil
    /// when `bytes` does not start with one. Used to skip a tag in front of FLAC data.
    public static func leadingTagSize(in bytes: [UInt8]) -> Int? {
        guard let header = Header(bytes) else { return nil }
        return header.totalSize
    }

    /// Parses the tag at the start of `bytes`. Nil when there is none, for ID3v2.2 and unknown major
    /// versions, and when a declared size exceeds `ParserLimits.maxElementBytes`. A truncated tag gives
    /// the frames that are complete.
    public static func parse(_ bytes: [UInt8]) -> ID3v2Tag? {
        guard let header = Header(bytes) else { return nil }
        guard header.majorVersion == 3 || header.majorVersion == 4 else { return nil }
        guard header.bodySize <= ParserLimits.maxElementBytes else { return nil }
        let major = header.majorVersion

        let bodyEnd = min(bytes.count, 10 + header.bodySize)
        var body = Array(bytes[10 ..< bodyEnd])
        if major == 3 && (header.flags & 0x80) != 0 {
            body = removeUnsynchronisation(body)
        }

        var reader = ByteReader(body)
        var collector = Collector()
        var frameIDs: [String] = []

        func finish() -> ID3v2Tag {
            ID3v2Tag(
                majorVersion: major,
                revision: header.revision,
                frameIDs: frameIDs,
                tags: collector.tagSet(),
                totalSize: header.totalSize)
        }

        if (header.flags & 0x40) != 0 {
            guard skipExtendedHeader(&reader, major: major) else { return finish() }
        }

        while reader.remaining >= 10 {
            guard let idBytes = reader.readBytes(4) else { break }
            if idBytes[0] == 0 { break }  // padding
            guard idBytes.allSatisfy(isFrameIDByte) else { break }
            guard let size = readFrameSize(&reader, major: major), let flags = reader.readU16BE() else { break }
            if size > ParserLimits.maxElementBytes { return nil }
            guard size <= reader.remaining, var payload = reader.readBytes(size) else { break }
            frameIDs.append(String(decoding: idBytes, as: UTF8.self))

            let format = UInt8(truncatingIfNeeded: flags)
            var compressed = false
            var encrypted = false
            var grouped = false
            var unsynchronised = false
            var hasDataLength = false
            if major == 3 {
                compressed = (format & 0x80) != 0
                encrypted = (format & 0x40) != 0
                grouped = (format & 0x20) != 0
            } else {
                grouped = (format & 0x40) != 0
                compressed = (format & 0x08) != 0
                encrypted = (format & 0x04) != 0
                unsynchronised = (format & 0x02) != 0
                hasDataLength = (format & 0x01) != 0
            }
            if compressed || encrypted { continue }
            if unsynchronised { payload = removeUnsynchronisation(payload) }
            var offset = 0
            if grouped { offset += 1 }
            if hasDataLength { offset += 4 }
            guard offset <= payload.count else { continue }
            if offset > 0 { payload = Array(payload[offset...]) }

            collector.add(id: String(decoding: idBytes, as: UTF8.self), payload: payload)
        }
        return finish()
    }

    /// Reverses unsynchronisation: every `FF 00` becomes `FF`.
    public static func removeUnsynchronisation(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var previousWasFF = false
        for byte in bytes {
            if previousWasFF && byte == 0 {
                previousWasFF = false
                continue
            }
            out.append(byte)
            previousWasFF = (byte == 0xFF)
        }
        return out
    }

    // MARK: Frame plumbing

    private static func isFrameIDByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
    }

    private static func skipExtendedHeader(_ reader: inout ByteReader, major: Int) -> Bool {
        if major == 3 {
            // Size excludes the four size bytes themselves.
            guard let size = reader.readU32BE(), let count = Int(exactly: size) else { return false }
            return reader.skip(count)
        }
        // v2.4: sync-safe size including the four size bytes.
        guard let size = reader.readSyncSafe32(), size >= 4 else { return false }
        return reader.skip(size - 4)
    }

    private static func readFrameSize(_ reader: inout ByteReader, major: Int) -> Int? {
        guard let raw = reader.readU32BE() else { return nil }
        if major == 4 && (raw & 0x8080_8080) == 0 {
            let b0 = Int((raw >> 24) & 0x7F)
            let b1 = Int((raw >> 16) & 0x7F)
            let b2 = Int((raw >> 8) & 0x7F)
            let b3 = Int(raw & 0x7F)
            return (b0 << 21) | (b1 << 14) | (b2 << 7) | b3
        }
        // v2.3, or a v2.4 writer that forgot the sync-safe encoding: plain big-endian.
        return Int(exactly: raw)
    }

    // MARK: Collector

    /// Gathers frames (first occurrence wins) and builds the TagSet.
    struct Collector {
        var title: String?
        var artist: String?
        var album: String?
        var albumArtist: String?
        var trackNumber: Int?
        var trackTotal: Int?
        var discNumber: Int?
        var discTotal: Int?
        var yearFromDate: Int?
        var yearFromYER: Int?
        var genre: String?
        var pictures: [TagArtwork] = []
        var replayGain = ReplayGainValues()
        var iTunNorm: Double?
        var recordingMBID: String?
        var releaseGroupMBID: String?
        var isrc: String?

        mutating func add(id: String, payload: [UInt8]) {
            switch id {
            case "TIT2":
                if title == nil { title = Self.joinedText(payload) }
            case "TPE1":
                if artist == nil { artist = Self.joinedText(payload) }
            case "TALB":
                if album == nil { album = Self.joinedText(payload) }
            case "TPE2":
                if albumArtist == nil { albumArtist = Self.joinedText(payload) }
            case "TRCK":
                if trackNumber == nil, let first = Self.textValues(payload).first {
                    let pair = TagText.numberPair(first)
                    trackNumber = pair.number
                    trackTotal = pair.total
                }
            case "TPOS":
                if discNumber == nil, let first = Self.textValues(payload).first {
                    let pair = TagText.numberPair(first)
                    discNumber = pair.number
                    discTotal = pair.total
                }
            case "TYER":
                if yearFromYER == nil, let first = Self.textValues(payload).first {
                    yearFromYER = TagText.leadingYear(first)
                }
            case "TDRC":
                if yearFromDate == nil, let first = Self.textValues(payload).first {
                    yearFromDate = TagText.leadingYear(first)
                }
            case "TCON":
                if genre == nil, let first = Self.textValues(payload).first {
                    genre = TagText.normalizeGenre(first)
                }
            case "APIC":
                if let picture = Self.parsePicture(payload) { pictures.append(picture) }
            case "TXXX":
                addUserText(payload)
            case "COMM":
                addComment(payload)
            case "UFID":
                if recordingMBID == nil { recordingMBID = Self.musicBrainzRecordingID(payload) }
            case "TSRC":
                if isrc == nil { isrc = MusicIdentifiers.isrc(Self.textValues(payload).first) }
            default:
                break
            }
        }

        func tagSet() -> TagSet {
            var chosen: TagArtwork?
            for picture in pictures where picture.pictureType == 3 {
                chosen = picture
                break
            }
            if chosen == nil { chosen = pictures.first }
            return TagSet(
                title: title,
                artist: artist,
                album: album,
                albumArtist: albumArtist,
                trackNumber: trackNumber,
                trackTotal: trackTotal,
                discNumber: discNumber,
                discTotal: discTotal,
                year: yearFromDate ?? yearFromYER,
                genre: genre,
                artwork: chosen,
                replayGain: replayGain,
                iTunNormGainDB: iTunNorm,
                recordingMBID: recordingMBID,
                releaseGroupMBID: releaseGroupMBID,
                isrc: isrc)
        }

        /// UFID: owner (Latin-1, NUL-terminated) + identifier bytes. Only MusicBrainz's owner is read.
        private static func musicBrainzRecordingID(_ payload: [UInt8]) -> String? {
            var reader = ByteReader(payload)
            let owner = TagText.latin1(TagText.readTerminated(&reader, encoding: 0))
            guard owner.lowercased() == "http://musicbrainz.org" else { return nil }
            let count = reader.remaining
            guard count > 0, count <= 64, let data = reader.readBytes(count) else { return nil }
            return MusicIdentifiers.mbid(TagText.latin1(data.filter { (byte: UInt8) -> Bool in byte != 0 }))
        }

        private static func textValues(_ payload: [UInt8]) -> [String] {
            guard let encoding = payload.first else { return [] }
            return TagText.id3Values(Array(payload.dropFirst()), encoding: encoding)
        }

        private static func joinedText(_ payload: [UInt8]) -> String? {
            TagText.joined(textValues(payload))
        }

        private static func parsePicture(_ payload: [UInt8]) -> TagArtwork? {
            var reader = ByteReader(payload)
            guard let encoding = reader.readU8() else { return nil }
            let mimeBytes = TagText.readTerminated(&reader, encoding: 0)
            guard let pictureType = reader.readU8() else { return nil }
            _ = TagText.readTerminated(&reader, encoding: encoding)  // description
            let count = reader.remaining
            guard count > 0, count <= ParserLimits.maxElementBytes, let data = reader.readBytes(count) else {
                return nil
            }
            var mime = TagText.latin1(mimeBytes)
            let lowered = mime.lowercased()
            if mime == "-->" { return nil }  // link to an external image
            if lowered == "png" {
                mime = "image/png"
            } else if lowered == "jpg" || lowered == "jpeg" {
                mime = "image/jpeg"
            } else if mime.isEmpty {
                mime = TagText.sniffImageMime(data)
            }
            return TagArtwork(bytes: data, mimeType: mime, pictureType: Int(pictureType))
        }

        private mutating func addUserText(_ payload: [UInt8]) {
            var reader = ByteReader(payload)
            guard let encoding = reader.readU8() else { return }
            let descriptionBytes = TagText.readTerminated(&reader, encoding: encoding)
            let description = TagText.decodeSingle(descriptionBytes, encoding: encoding).uppercased()
            let count = reader.remaining
            guard let valueBytes = reader.readBytes(count),
                let value = TagText.id3Values(valueBytes, encoding: encoding).first
            else { return }
            switch description {
            case "REPLAYGAIN_TRACK_GAIN":
                if replayGain.trackGainDB == nil { replayGain.trackGainDB = ReplayGain.parseGain(value) }
            case "REPLAYGAIN_TRACK_PEAK":
                if replayGain.trackPeak == nil { replayGain.trackPeak = ReplayGain.parsePeak(value) }
            case "REPLAYGAIN_ALBUM_GAIN":
                if replayGain.albumGainDB == nil { replayGain.albumGainDB = ReplayGain.parseGain(value) }
            case "REPLAYGAIN_ALBUM_PEAK":
                if replayGain.albumPeak == nil { replayGain.albumPeak = ReplayGain.parsePeak(value) }
            case "MUSICBRAINZ RELEASE GROUP ID":
                if releaseGroupMBID == nil { releaseGroupMBID = MusicIdentifiers.mbid(value) }
            default:
                break
            }
        }

        private mutating func addComment(_ payload: [UInt8]) {
            var reader = ByteReader(payload)
            guard let encoding = reader.readU8(), reader.readBytes(3) != nil else { return }
            let descriptionBytes = TagText.readTerminated(&reader, encoding: encoding)
            let description = TagText.decodeSingle(descriptionBytes, encoding: encoding).lowercased()
            guard description == "itunnorm" else { return }
            let count = reader.remaining
            guard let textBytes = reader.readBytes(count) else { return }
            let text = TagText.decodeSingle(textBytes, encoding: encoding)
            if iTunNorm == nil { iTunNorm = ReplayGain.parseITunNorm(text) }
        }
    }
}

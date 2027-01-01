// MP4 / M4A tag reader: moov > udta > meta > ilst (import pipeline, ADR 0019 and 0030; SPEC 9.2; origin: spike S0.5). Pure, no Foundation,
// never traps on bad input.
//
// Items: (c)nam title, (c)ART artist, (c)alb album, aART album artist, (c)day year, (c)gen genre,
// trkn / disk (number + total), covr (data type 13 JPEG, 14 PNG), and freeform "----" items with mean
// "com.apple.iTunes" and name replaygain_track_gain / _peak, replaygain_album_gain / _peak, iTunNORM, "MusicBrainz
// Track Id" (the recording ID), "MusicBrainz Release Group Id" or ISRC (ADR 0034 #3).
// "(c)" is the single byte 0xA9 in the file.

/// One ISO base media box located inside a byte array.
public struct MP4Box: Sendable, Equatable {
    /// Four characters, each byte read as Latin-1 (so 0xA9 shows as the copyright sign).
    public var type: String
    public var start: Int
    public var headerSize: Int
    /// End of the box, clipped to the enclosing range.
    public var end: Int
    /// Size the header declares (the rest of the range for size 0).
    public var declaredSize: UInt64
    /// The declared size runs past the enclosing range.
    public var isTruncated: Bool

    public var payloadStart: Int { start + headerSize }
    public var payloadRange: Range<Int> { payloadStart ..< end }
}

public enum MP4Boxes {
    /// Boxes found directly inside `range`, in order. Stops at the first malformed or truncated box
    /// (a truncated box is still returned, flagged, as the last one).
    public static func children(in bytes: [UInt8], range: Range<Int>) -> [MP4Box] {
        var result: [MP4Box] = []
        let upper = min(range.upperBound, bytes.count)
        var cursor = max(0, range.lowerBound)
        while upper - cursor >= 8 {
            var reader = ByteReader(bytes, range: cursor ..< upper)
            guard let size32 = reader.readU32BE(), let typeBytes = reader.readBytes(4) else { break }
            var headerSize = 8
            var declared = UInt64(size32)
            if size32 == 1 {
                guard let large = reader.readU64BE() else { break }
                declared = large
                headerSize = 16
            } else if size32 == 0 {
                declared = UInt64(upper - cursor)
            }
            guard declared >= UInt64(headerSize) else { break }
            let available = UInt64(upper - cursor)
            let truncated = declared > available
            let endIndex = truncated ? upper : cursor + Int(declared)
            result.append(
                MP4Box(
                    type: TagText.latin1(typeBytes),
                    start: cursor,
                    headerSize: headerSize,
                    end: endIndex,
                    declaredSize: declared,
                    isTruncated: truncated))
            if truncated { break }
            cursor = endIndex
        }
        return result
    }
}

public enum MP4Tags {
    /// Tags of the first `ilst` found under moov > udta > meta (or moov > meta). Nil when there is no
    /// moov box, or when moov, udta, meta or ilst declares more than `ParserLimits.maxElementBytes`.
    /// An MP4 without an `ilst` gives an empty TagSet.
    public static func parse(_ bytes: [UInt8]) -> TagSet? {
        let top = MP4Boxes.children(in: bytes, range: 0 ..< bytes.count)
        guard let moov = top.first(where: { $0.type == "moov" }) else { return nil }
        guard isAcceptable(moov) else { return nil }

        var metaBoxes: [MP4Box] = []
        for child in MP4Boxes.children(in: bytes, range: moov.payloadRange) {
            if child.type == "meta" {
                metaBoxes.append(child)
            } else if child.type == "udta" {
                guard isAcceptable(child) else { return nil }
                for inner in MP4Boxes.children(in: bytes, range: child.payloadRange) where inner.type == "meta" {
                    metaBoxes.append(inner)
                }
            }
        }

        for meta in metaBoxes {
            guard isAcceptable(meta) else { return nil }
            let contentStart = metaContentStart(bytes, meta)
            guard contentStart <= meta.end else { continue }
            let children = MP4Boxes.children(in: bytes, range: contentStart ..< meta.end)
            // Only an iTunes-style `meta` (handler "mdir") holds the items we read; a QuickTime `meta` with
            // handler "mdta" (keys + ilst of indices) or a `meta` without hdlr is skipped, the next one wins.
            guard hasMetadataDirectoryHandler(bytes, children) else { continue }
            for child in children where child.type == "ilst" {
                guard isAcceptable(child) else { return nil }
                return parseItems(bytes, ilst: child)
            }
        }
        return TagSet()
    }

    /// `hdlr` payload: version + flags (4), pre_defined (4), handler_type (4) = "mdir".
    private static func hasMetadataDirectoryHandler(_ bytes: [UInt8], _ children: [MP4Box]) -> Bool {
        for child in children where child.type == "hdlr" {
            let start = child.payloadStart
            guard child.end - start >= 12, start + 12 <= bytes.count else { return false }
            return bytes[start + 8] == 0x6D && bytes[start + 9] == 0x64 && bytes[start + 10] == 0x69
                && bytes[start + 11] == 0x72
        }
        return false
    }

    /// `meta` is a full box (4 bytes of version and flags) except in old QuickTime files, where the
    /// first child follows the header directly.
    private static func metaContentStart(_ bytes: [UInt8], _ meta: MP4Box) -> Int {
        let start = meta.payloadStart
        if start + 8 <= meta.end,
            bytes[start + 4] == 0x68, bytes[start + 5] == 0x64, bytes[start + 6] == 0x6C, bytes[start + 7] == 0x72
        {
            return start  // "hdlr" at +4: this is a child header, not version/flags
        }
        return start + 4
    }

    private static func isAcceptable(_ box: MP4Box) -> Bool {
        box.declaredSize <= UInt64(ParserLimits.maxElementBytes)
    }

    // MARK: Items

    private struct DataAtom {
        var type: Int
        var payload: [UInt8]
    }

    private static func parseItems(_ bytes: [UInt8], ilst: MP4Box) -> TagSet {
        var tags = TagSet()
        for item in MP4Boxes.children(in: bytes, range: ilst.payloadRange) {
            switch item.type {
            case "\u{A9}nam":
                if tags.title == nil { tags.title = text(bytes, item) }
            case "\u{A9}ART":
                if tags.artist == nil { tags.artist = text(bytes, item) }
            case "\u{A9}alb":
                if tags.album == nil { tags.album = text(bytes, item) }
            case "aART":
                if tags.albumArtist == nil { tags.albumArtist = text(bytes, item) }
            case "\u{A9}gen":
                if tags.genre == nil { tags.genre = text(bytes, item) }
            case "\u{A9}day":
                if tags.year == nil, let value = text(bytes, item) { tags.year = TagText.leadingYear(value) }
            case "trkn":
                if tags.trackNumber == nil, let pair = numberPair(bytes, item) {
                    tags.trackNumber = pair.number
                    tags.trackTotal = pair.total
                }
            case "disk":
                if tags.discNumber == nil, let pair = numberPair(bytes, item) {
                    tags.discNumber = pair.number
                    tags.discTotal = pair.total
                }
            case "covr":
                if tags.artwork == nil { tags.artwork = cover(bytes, item) }
            case "----":
                applyFreeform(bytes, item, to: &tags)
            default:
                break
            }
        }
        return tags
    }

    private static func dataAtoms(_ bytes: [UInt8], _ item: MP4Box) -> [DataAtom] {
        var atoms: [DataAtom] = []
        for child in MP4Boxes.children(in: bytes, range: item.payloadRange) where child.type == "data" {
            if let atom = parseDataBox(bytes, child) { atoms.append(atom) }
        }
        return atoms
    }

    private static func text(_ bytes: [UInt8], _ item: MP4Box) -> String? {
        guard let atom = dataAtoms(bytes, item).first else { return nil }
        return decodeText(atom)
    }

    private static func decodeText(_ atom: DataAtom) -> String? {
        let value = atom.type == 2
            ? TagText.utf16(atom.payload, defaultBigEndian: true)
            : TagText.utf8Lossy(atom.payload)
        return value.isEmpty ? nil : value
    }

    private static func numberPair(_ bytes: [UInt8], _ item: MP4Box) -> (number: Int?, total: Int?)? {
        guard let atom = dataAtoms(bytes, item).first, atom.payload.count >= 6 else { return nil }
        var reader = ByteReader(atom.payload)
        guard reader.skip(2), let number = reader.readU16BE(), let total = reader.readU16BE() else { return nil }
        var numberValue: Int?
        var totalValue: Int?
        if number != 0 { numberValue = Int(number) }
        if total != 0 { totalValue = Int(total) }
        return (numberValue, totalValue)
    }

    private static func cover(_ bytes: [UInt8], _ item: MP4Box) -> TagArtwork? {
        for atom in dataAtoms(bytes, item) where !atom.payload.isEmpty {
            let mime: String
            switch atom.type {
            case 13: mime = "image/jpeg"
            case 14: mime = "image/png"
            case 27: mime = "image/bmp"
            default: mime = TagText.sniffImageMime(atom.payload)
            }
            return TagArtwork(bytes: atom.payload, mimeType: mime, pictureType: nil)
        }
        return nil
    }

    private static func applyFreeform(_ bytes: [UInt8], _ item: MP4Box, to tags: inout TagSet) {
        var meanText: String?
        var nameText: String?
        var valueText: String?
        for child in MP4Boxes.children(in: bytes, range: item.payloadRange) {
            switch child.type {
            case "mean", "name":
                guard isAcceptable(child) else { continue }
                var reader = ByteReader(bytes, range: child.payloadRange)
                guard reader.skip(4) else { continue }
                let count = reader.remaining
                guard let raw = reader.readBytes(count) else { continue }
                if child.type == "mean" { meanText = TagText.utf8Lossy(raw) } else { nameText = TagText.utf8Lossy(raw) }
            case "data":
                if valueText == nil, let atom = parseDataBox(bytes, child) { valueText = decodeText(atom) }
            default:
                break
            }
        }
        guard let mean = meanText, mean.lowercased() == "com.apple.itunes",
            let name = nameText, let value = valueText
        else { return }
        switch name.lowercased() {
        case "replaygain_track_gain":
            if tags.replayGain.trackGainDB == nil { tags.replayGain.trackGainDB = ReplayGain.parseGain(value) }
        case "replaygain_track_peak":
            if tags.replayGain.trackPeak == nil { tags.replayGain.trackPeak = ReplayGain.parsePeak(value) }
        case "replaygain_album_gain":
            if tags.replayGain.albumGainDB == nil { tags.replayGain.albumGainDB = ReplayGain.parseGain(value) }
        case "replaygain_album_peak":
            if tags.replayGain.albumPeak == nil { tags.replayGain.albumPeak = ReplayGain.parsePeak(value) }
        case "itunnorm":
            if tags.iTunNormGainDB == nil { tags.iTunNormGainDB = ReplayGain.parseITunNorm(value) }
        case "musicbrainz track id":  // Picard: the recording ID ("Release Track Id" is the release track)
            if tags.recordingMBID == nil { tags.recordingMBID = MusicIdentifiers.mbid(value) }
        case "musicbrainz release group id":
            if tags.releaseGroupMBID == nil { tags.releaseGroupMBID = MusicIdentifiers.mbid(value) }
        case "isrc":
            if tags.isrc == nil { tags.isrc = MusicIdentifiers.isrc(value) }
        default:
            break
        }
    }

    private static func parseDataBox(_ bytes: [UInt8], _ box: MP4Box) -> DataAtom? {
        guard isAcceptable(box) else { return nil }
        var reader = ByteReader(bytes, range: box.payloadRange)
        guard let flags = reader.readU32BE(), reader.skip(4) else { return nil }
        let count = reader.remaining
        guard let payload = reader.readBytes(count) else { return nil }
        return DataAtom(type: Int(flags & 0x00FF_FFFF), payload: payload)
    }
}

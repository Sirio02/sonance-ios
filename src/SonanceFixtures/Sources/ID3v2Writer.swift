// ID3v2.3 / v2.4 tag writer for synthetic fixtures (spike S0.5). Pure, no Foundation.
//
// v2.3 writes UTF-16 with BOM and TYER; v2.4 writes UTF-8 and TDRC. Frames: TIT2 TPE1 TALB TPE2 TRCK TPOS
// TYER/TDRC TCON APIC TXXX (REPLAYGAIN_*) COMM (iTunNORM).

import SonanceCore

public enum ID3TextEncoding: UInt8, Sendable {
    case latin1 = 0
    case utf16WithBOM = 1
    case utf16BE = 2
    case utf8 = 3
}

public enum ID3v2Writer {
    public enum Version: Int, Sendable {
        case v23 = 3
        case v24 = 4
    }

    public struct Options: Sendable {
        public var version: Version
        /// Zero bytes after the last frame (inside the tag size).
        public var paddingBytes: Int
        /// v2.3: unsynchronise the whole tag body (header flag). v2.4: unsynchronise every frame
        /// (frame flag) and set the header flag.
        public var unsynchronise: Bool
        /// Raw iTunNORM string for the COMM frame (the TagSet only keeps the derived gain).
        public var iTunNORM: String?

        public init(
            version: Version = .v24,
            paddingBytes: Int = 0,
            unsynchronise: Bool = false,
            iTunNORM: String? = nil
        ) {
            self.version = version
            self.paddingBytes = paddingBytes
            self.unsynchronise = unsynchronise
            self.iTunNORM = iTunNORM
        }
    }

    /// A complete ID3v2 tag (header + frames + padding) for `tags`. Only fields that are present are written.
    public static func build(tags: TagSet, options: Options = Options()) -> [UInt8] {
        let version = options.version
        let encoding: ID3TextEncoding = (version == .v23) ? .utf16WithBOM : .utf8
        let frameFlags: UInt8 = (version == .v24 && options.unsynchronise) ? 0x02 : 0
        var frames: [[UInt8]] = []

        func add(_ id: String, _ payload: [UInt8]) {
            frames.append(frame(id: id, payload: payload, version: version, formatFlags: frameFlags))
        }
        func addText(_ id: String, _ text: String?) {
            guard let text = text, !text.isEmpty else { return }
            add(id, textFramePayload(text, encoding: encoding))
        }

        addText("TIT2", tags.title)
        addText("TPE1", tags.artist)
        addText("TALB", tags.album)
        addText("TPE2", tags.albumArtist)
        addText("TRCK", pairText(tags.trackNumber, tags.trackTotal))
        addText("TPOS", pairText(tags.discNumber, tags.discTotal))
        if let year = tags.year {
            addText(version == .v23 ? "TYER" : "TDRC", String(year))
        }
        addText("TCON", tags.genre)
        if let artwork = tags.artwork {
            add("APIC", pictureFramePayload(artwork, encoding: encoding))
        }
        let gain = tags.replayGain
        if let value = gain.trackGainDB {
            add("TXXX", userTextPayload("REPLAYGAIN_TRACK_GAIN", gainText(value), encoding))
        }
        if let value = gain.trackPeak {
            add("TXXX", userTextPayload("REPLAYGAIN_TRACK_PEAK", peakText(value), encoding))
        }
        if let value = gain.albumGainDB {
            add("TXXX", userTextPayload("REPLAYGAIN_ALBUM_GAIN", gainText(value), encoding))
        }
        if let value = gain.albumPeak {
            add("TXXX", userTextPayload("REPLAYGAIN_ALBUM_PEAK", peakText(value), encoding))
        }
        if let norm = options.iTunNORM {
            add("COMM", commentPayload(description: "iTunNORM", text: norm, encoding: encoding))
        }
        // Identifiers the way Picard writes them (ADR 0034 #3); only when set, so older fixtures are unchanged.
        if let recording = tags.recordingMBID {
            add("UFID", Array("http://musicbrainz.org".utf8) + [0] + Array(recording.utf8))
        }
        if let group = tags.releaseGroupMBID {
            add("TXXX", userTextPayload("MusicBrainz Release Group Id", group, encoding))
        }
        addText("TSRC", tags.isrc)

        var headerFlags: UInt8 = 0
        if options.unsynchronise { headerFlags |= 0x80 }
        return tag(
            frames: frames,
            version: version,
            flags: headerFlags,
            paddingBytes: options.paddingBytes,
            unsynchroniseBody: version == .v23 && options.unsynchronise)
    }

    // MARK: Building blocks (public so tests can craft unusual tags)

    /// Header + `frames` + padding. `unsynchroniseBody` applies unsynchronisation to the whole body (v2.3).
    public static func tag(
        frames: [[UInt8]],
        version: Version,
        flags: UInt8 = 0,
        paddingBytes: Int = 0,
        unsynchroniseBody: Bool = false
    ) -> [UInt8] {
        var body: [UInt8] = []
        for frame in frames { body.append(contentsOf: frame) }
        if unsynchroniseBody { body = unsynchronise(body) }
        if paddingBytes > 0 { body.append(contentsOf: [UInt8](repeating: 0, count: paddingBytes)) }
        var out: [UInt8] = [0x49, 0x44, 0x33, UInt8(version.rawValue), 0, flags]
        out.appendSyncSafe32(body.count)
        out.append(contentsOf: body)
        return out
    }

    /// One frame: ID, size (plain for v2.3, sync-safe for v2.4), two flag bytes, payload. For v2.4 with
    /// the unsynchronisation format flag (0x02) the payload is unsynchronised here.
    public static func frame(
        id: String,
        payload: [UInt8],
        version: Version,
        formatFlags: UInt8 = 0
    ) -> [UInt8] {
        var data = payload
        if version == .v24 && (formatFlags & 0x02) != 0 { data = unsynchronise(data) }
        var out: [UInt8] = Array(id.utf8)
        if version == .v23 {
            out.appendU32BE(UInt32(truncatingIfNeeded: data.count))
        } else {
            out.appendSyncSafe32(data.count)
        }
        out.append(0)
        out.append(formatFlags)
        out.append(contentsOf: data)
        return out
    }

    /// Text without terminator, in the given encoding (UTF-16 with BOM is little-endian).
    public static func encodeText(_ text: String, encoding: ID3TextEncoding) -> [UInt8] {
        switch encoding {
        case .latin1:
            return FixtureBytes.latin1(text)
        case .utf8:
            return Array(text.utf8)
        case .utf16WithBOM:
            var out: [UInt8] = [0xFF, 0xFE]
            for unit in text.utf16 { out.appendU16LE(unit) }
            return out
        case .utf16BE:
            var out: [UInt8] = []
            for unit in text.utf16 { out.appendU16BE(unit) }
            return out
        }
    }

    /// Encoding byte + text.
    public static func textFramePayload(_ text: String, encoding: ID3TextEncoding) -> [UInt8] {
        [encoding.rawValue] + encodeText(text, encoding: encoding)
    }

    /// Encoding byte + several values separated by the encoding's terminator (v2.4 multi-value).
    public static func multiValueTextPayload(_ values: [String], encoding: ID3TextEncoding) -> [UInt8] {
        var out: [UInt8] = [encoding.rawValue]
        var first = true
        for value in values {
            if !first { out.append(contentsOf: terminator(encoding)) }
            out.append(contentsOf: encodeText(value, encoding: encoding))
            first = false
        }
        return out
    }

    public static func terminator(_ encoding: ID3TextEncoding) -> [UInt8] {
        switch encoding {
        case .latin1, .utf8: return [0]
        case .utf16WithBOM, .utf16BE: return [0, 0]
        }
    }

    /// Inserts a zero byte after every 0xFF that is followed by 0x00, 0xE0 or more, or ends the data.
    public static func unsynchronise(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 16)
        for index in 0 ..< bytes.count {
            let byte = bytes[index]
            out.append(byte)
            if byte == 0xFF {
                if index + 1 == bytes.count || bytes[index + 1] == 0 || bytes[index + 1] >= 0xE0 {
                    out.append(0)
                }
            }
        }
        return out
    }

    public static func pictureFramePayload(_ artwork: TagArtwork, encoding: ID3TextEncoding) -> [UInt8] {
        var out: [UInt8] = [encoding.rawValue]
        out.appendLatin1(artwork.mimeType)
        out.append(0)
        out.append(UInt8(truncatingIfNeeded: artwork.pictureType ?? 3))
        // Empty description: BOM only (UTF-16) plus the terminator.
        out.append(contentsOf: encodeText("", encoding: encoding))
        out.append(contentsOf: terminator(encoding))
        out.append(contentsOf: artwork.bytes)
        return out
    }

    public static func userTextPayload(_ description: String, _ value: String, _ encoding: ID3TextEncoding) -> [UInt8] {
        var out: [UInt8] = [encoding.rawValue]
        out.append(contentsOf: encodeText(description, encoding: encoding))
        out.append(contentsOf: terminator(encoding))
        out.append(contentsOf: encodeText(value, encoding: encoding))
        return out
    }

    public static func commentPayload(description: String, text: String, encoding: ID3TextEncoding) -> [UInt8] {
        var out: [UInt8] = [encoding.rawValue, 0x65, 0x6E, 0x67]  // "eng"
        out.append(contentsOf: encodeText(description, encoding: encoding))
        out.append(contentsOf: terminator(encoding))
        out.append(contentsOf: encodeText(text, encoding: encoding))
        return out
    }

    // MARK: Text formats

    static func pairText(_ number: Int?, _ total: Int?) -> String? {
        guard let number = number else { return nil }
        if let total = total { return String(number) + "/" + String(total) }
        return String(number)
    }

    /// "-6.54 dB"
    public static func gainText(_ value: Double) -> String {
        FixtureBytes.decimal(value, places: 2) + " dB"
    }

    /// "0.988000"
    public static func peakText(_ value: Double) -> String {
        FixtureBytes.decimal(value, places: 6)
    }
}

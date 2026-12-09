// Maps what AVFoundation exposes for one metadata item onto a `TagSet` (import pipeline, ADR 0019 and 0030; origin: spike S0.5). The item itself is
// not Sendable and its values load asynchronously, so `SystemTagReader` first copies everything it needs
// into a plain `MetadataItemInfo`; this mapper is pure and testable without AVFoundation.

import Foundation
import SonanceCore

/// Plain copy of one `AVMetadataItem` (strings and bytes only).
struct MetadataItemInfo: Sendable, Equatable {
    /// `AVMetadataItem.identifier` raw value, e.g. "id3/TIT2" or "itsk/(c)nam".
    var identifier: String?
    var keySpace: String?
    /// The key as text (a numeric FourCC key is turned into its four Latin-1 characters).
    var key: String?
    /// `AVMetadataItem.commonKey` raw value ("title", "artist", "albumName", "artwork", ...).
    var commonKey: String?
    /// Names of the extra attributes (e.g. "info").
    var attributeKeys: [String] = []
    /// String values of the extra attributes (for ID3 TXXX / COMM this is where a description may show).
    var attributeStrings: [String] = []
    var stringValue: String?
    var numberValue: Int?
    var dataValue: [UInt8]?

    init(
        identifier: String? = nil,
        keySpace: String? = nil,
        key: String? = nil,
        commonKey: String? = nil,
        attributeKeys: [String] = [],
        attributeStrings: [String] = [],
        stringValue: String? = nil,
        numberValue: Int? = nil,
        dataValue: [UInt8]? = nil
    ) {
        self.identifier = identifier
        self.keySpace = keySpace
        self.key = key
        self.commonKey = commonKey
        self.attributeKeys = attributeKeys
        self.attributeStrings = attributeStrings
        self.stringValue = stringValue
        self.numberValue = numberValue
        self.dataValue = dataValue
    }
}

enum AVTagMapper {
    enum Slot: Sendable, Equatable {
        case title
        case artist
        case album
        case albumArtist
        case track
        case trackTotal
        case disc
        case discTotal
        case year
        case genre
        case artwork
        case replayGainTrackGain
        case replayGainTrackPeak
        case replayGainAlbumGain
        case replayGainAlbumPeak
        case iTunNorm
    }

    /// Lowercased key name without its "info-" / "info/" prefix (CAF and AudioFile info keys) and without
    /// spaces, hyphens and underscores, so "track number", "TRACK_NUMBER" and "info-tracknumber" agree.
    static func normalizedName(_ token: String) -> String {
        var name: String = token.lowercased()
        for prefix in ["info-", "info/"] where name.hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
            break
        }
        return name.filter { $0 != " " && $0 != "-" && $0 != "_" }
    }

    /// The tag field a key name stands for (ID3v2.2/2.3/2.4, iTunes, Vorbis comment, RIFF INFO, CAF info,
    /// AudioFile info, AV common keys), or nil. Any key space is accepted: only the normalized name counts.
    static func slot(forToken token: String) -> Slot? {
        switch normalizedName(token) {
        case "tit2", "tt2", "\u{A9}nam", "title", "name", "inam": return .title
        case "tpe1", "tp1", "\u{A9}art", "artist", "iart": return .artist
        case "talb", "tal", "\u{A9}alb", "album", "albumname", "iprd": return .album
        case "tpe2", "tp2", "aart", "albumartist": return .albumArtist
        case "trck", "trk", "trkn", "tracknumber", "track", "itrk": return .track
        case "tracktotal", "totaltracks", "tracks": return .trackTotal
        case "tpos", "tpa", "disk", "discnumber", "disc": return .disc
        case "disctotal", "totaldiscs", "discs": return .discTotal
        case "tyer", "tye", "tdrc", "\u{A9}day", "date", "year", "icrd", "creationdate", "recordeddate":
            return .year
        case "tcon", "tco", "\u{A9}gen", "genre", "ignr", "type": return .genre
        case "apic", "pic", "covr", "metadatablockpicture", "artwork": return .artwork
        default: return nil
        }
    }

    /// Lowercased key names of the item: key, identifier tail, common key.
    static func keyTokens(_ info: MetadataItemInfo) -> [String] {
        var tokens: [String] = []
        if let key = info.key { tokens.append(key.lowercased()) }
        if let identifier = info.identifier {
            if let slash = identifier.firstIndex(of: "/") {
                tokens.append(String(identifier[identifier.index(after: slash)...]).lowercased())
            } else {
                tokens.append(identifier.lowercased())
            }
        }
        if let common = info.commonKey { tokens.append(common.lowercased()) }
        return tokens
    }

    /// Which field the item is, or nil. Explicit names (ReplayGain, iTunNORM) win over the generic table,
    /// because ID3 TXXX / COMM and MP4 freeform items share one key and differ only by description.
    static func classify(_ info: MetadataItemInfo) -> Slot? {
        let tokens: [String] = keyTokens(info)
        var haystack: [String] = tokens
        for text in info.attributeStrings { haystack.append(text.lowercased()) }
        if let identifier = info.identifier { haystack.append(identifier.lowercased()) }
        // Some stacks put "NAME<NUL>value" or "NAME=value" into the string value.
        if let text = info.stringValue, text.count < 200 { haystack.append(text.lowercased()) }

        func has(_ needle: String) -> Bool {
            for entry in haystack where entry.contains(needle) { return true }
            return false
        }
        if has("replaygain_track_gain") { return .replayGainTrackGain }
        if has("replaygain_track_peak") { return .replayGainTrackPeak }
        if has("replaygain_album_gain") { return .replayGainAlbumGain }
        if has("replaygain_album_peak") { return .replayGainAlbumPeak }
        if has("itunnorm") { return .iTunNorm }

        for token in tokens {
            if let slot = slot(forToken: token) { return slot }
        }
        // An ID3 comment frame whose description is hidden: recognize iTunNORM by its value.
        if tokens.contains("comm"), let text = info.stringValue, looksLikeITunNorm(text) { return .iTunNorm }
        return nil
    }

    /// Adds the item's value to `tags` when its field is still empty (first value wins; several artists are
    /// joined with "; ").
    static func apply(_ info: MetadataItemInfo, to tags: inout TagSet) {
        guard let slot = classify(info) else { return }
        let text: String? = textValue(info)
        switch slot {
        case .title:
            if tags.title == nil, let text = text, !text.isEmpty { tags.title = text }
        case .artist:
            if let text = text, !text.isEmpty { tags.artist = joinedArtist(tags.artist, adding: text) }
        case .album:
            if tags.album == nil, let text = text, !text.isEmpty { tags.album = text }
        case .albumArtist:
            if tags.albumArtist == nil, let text = text, !text.isEmpty { tags.albumArtist = text }
        case .genre:
            if tags.genre == nil, let text = text, !text.isEmpty { tags.genre = text }
        case .year:
            if tags.year == nil, let text = text, let year = year(from: text) { tags.year = year }
        case .track:
            if let pair = numberPair(info) {
                if tags.trackNumber == nil { tags.trackNumber = pair.number }
                if tags.trackTotal == nil { tags.trackTotal = pair.total }
            }
        case .trackTotal:
            if tags.trackTotal == nil, let text = text, let total = positiveInt(text) { tags.trackTotal = total }
        case .disc:
            if let pair = numberPair(info) {
                if tags.discNumber == nil { tags.discNumber = pair.number }
                if tags.discTotal == nil { tags.discTotal = pair.total }
            }
        case .discTotal:
            if tags.discTotal == nil, let text = text, let total = positiveInt(text) { tags.discTotal = total }
        case .artwork:
            if tags.artwork == nil, let data = info.dataValue, !data.isEmpty {
                tags.artwork = TagArtwork(bytes: data, mimeType: imageMimeType(data), pictureType: nil)
            }
        case .replayGainTrackGain:
            if tags.replayGain.trackGainDB == nil, let value = valueAfterName(text), let gain = ReplayGain.parseGain(value) {
                tags.replayGain.trackGainDB = gain
            }
        case .replayGainTrackPeak:
            if tags.replayGain.trackPeak == nil, let value = valueAfterName(text), let peak = ReplayGain.parsePeak(value) {
                tags.replayGain.trackPeak = peak
            }
        case .replayGainAlbumGain:
            if tags.replayGain.albumGainDB == nil, let value = valueAfterName(text), let gain = ReplayGain.parseGain(value) {
                tags.replayGain.albumGainDB = gain
            }
        case .replayGainAlbumPeak:
            if tags.replayGain.albumPeak == nil, let value = valueAfterName(text), let peak = ReplayGain.parsePeak(value) {
                tags.replayGain.albumPeak = peak
            }
        case .iTunNorm:
            if tags.iTunNormGainDB == nil, let value = valueAfterName(text), looksLikeITunNorm(value),
                let gain = ReplayGain.parseITunNorm(value)
            {
                tags.iTunNormGainDB = gain
            }
        }
    }

    // MARK: Values

    /// The string value, or the number as text when the item has no string.
    static func textValue(_ info: MetadataItemInfo) -> String? {
        if let text = info.stringValue { return text }
        if let number = info.numberValue { return String(number) }
        return nil
    }

    /// If the text still starts with the field name ("replaygain_track_gain" + separator), the part after
    /// the separator; otherwise the text unchanged.
    static func valueAfterName(_ text: String?) -> String? {
        guard let text = text else { return nil }
        if text.lowercased().hasPrefix("replaygain_") || text.lowercased().hasPrefix("itunnorm") {
            for separator in ["\u{0}", "=", ":"] {
                if let range = text.range(of: separator) { return String(text[range.upperBound...]) }
            }
        }
        return text
    }

    static func joinedArtist(_ existing: String?, adding text: String) -> String {
        guard let existing = existing, !existing.isEmpty else { return text }
        let parts: [String] = existing.components(separatedBy: "; ")
        if parts.contains(text) { return existing }
        return existing + "; " + text
    }

    /// First four characters as a year ("2019", "2019-05-01").
    static func year(from text: String) -> Int? {
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix: String = String(trimmed.prefix(4))
        guard prefix.count == 4 else { return nil }
        for scalar in prefix.unicodeScalars where scalar.value < 0x30 || scalar.value > 0x39 { return nil }
        return Int(prefix)
    }

    static func positiveInt(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 else { return nil }
        return value
    }

    /// "3", "3/12", " 3 / 12 " -> (3, 12).
    static func numberPair(text: String) -> (number: Int, total: Int?)? {
        let parts: [String] = text.components(separatedBy: "/")
        guard let first = parts.first else { return nil }
        guard let number = Int(first.trimmingCharacters(in: .whitespacesAndNewlines)), number > 0 else { return nil }
        var total: Int?
        if parts.count > 1 {
            let parsed: Int? = Int(parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
            if let parsed = parsed, parsed > 0 { total = parsed }
        }
        return (number, total)
    }

    /// MP4 trkn / disk payload: 2 reserved bytes, number (u16 BE), total (u16 BE), optional padding.
    static func numberPair(data: [UInt8]) -> (number: Int, total: Int?)? {
        guard data.count >= 4 else { return nil }
        let number: Int = Int(data[2]) << 8 | Int(data[3])
        guard number > 0 else { return nil }
        var total: Int?
        if data.count >= 6 {
            let value: Int = Int(data[4]) << 8 | Int(data[5])
            if value > 0 { total = value }
        }
        return (number, total)
    }

    /// Track or disc number: MP4 data payload first for trkn / disk, then text, then the plain number.
    static func numberPair(_ info: MetadataItemInfo) -> (number: Int, total: Int?)? {
        let tokens: [String] = keyTokens(info)
        let isMP4Pair: Bool = tokens.contains("trkn") || tokens.contains("disk")
        if isMP4Pair, let data = info.dataValue, let pair = numberPair(data: data) { return pair }
        if let text = info.stringValue, let pair = numberPair(text: text) { return pair }
        if let number = info.numberValue, number > 0 { return (number, nil) }
        if let data = info.dataValue, let pair = numberPair(data: data) { return pair }
        return nil
    }

    static func imageMimeType(_ data: [UInt8]) -> String {
        if data.count >= 8, Array(data[0 ..< 8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return "image/png" }
        if data.count >= 3, data[0] == 0xFF, data[1] == 0xD8, data[2] == 0xFF { return "image/jpeg" }
        return "application/octet-stream"
    }

    /// At least 8 hex fields of at most 8 digits, separated by spaces (what iTunes writes: 10 fields).
    static func looksLikeITunNorm(_ text: String) -> Bool {
        let fields: [Substring] = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        guard fields.count >= 8 else { return false }
        for field in fields {
            if field.count > 8 { return false }
            for scalar in field.unicodeScalars {
                let value: UInt32 = scalar.value
                let isHex: Bool = (value >= 0x30 && value <= 0x39) || (value >= 0x41 && value <= 0x46)
                    || (value >= 0x61 && value <= 0x66)
                if !isHex { return false }
            }
        }
        return true
    }

    /// "keySpace/key" or identifier string for the keys list (no values). Attribute strings are included
    /// because they name the field of a TXXX / COMM / freeform item; they are only ever printed for
    /// synthetic fixtures.
    static func keyName(_ info: MetadataItemInfo) -> String {
        var name: String
        if let identifier = info.identifier {
            name = identifier
        } else {
            name = (info.keySpace ?? "?") + "/" + (info.key ?? "?")
        }
        if !info.attributeStrings.isEmpty {
            let shown: [String] = info.attributeStrings.map { String($0.prefix(40)) }
            name += " [" + shown.joined(separator: ",") + "]"
        }
        return name
    }
}

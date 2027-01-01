// Writes iTunes-style tags (moov > udta > meta > ilst) into an existing M4A (spike S0.5). Pure, no Foundation.
//
// The M4A itself (AAC or ALAC) is produced later by an Apple encoder; this only rewrites the `moov` box:
// an existing `meta` under `udta` is replaced, keeping its ilst items we do not write (e.g. iTunSMPB) and the
// other udta children; a missing `udta` is added at
// the end of `moov`. When the size of `moov` changes, every stco / co64 chunk offset that points behind the
// old `moov` (mdat after moov) is shifted by the difference; files with mdat before moov need no shift.

import SonanceCore

public enum MP4MetadataInjector {
    private static let copyright: UInt8 = 0xA9

    /// Returns `file` with `tags` written as iTunes metadata, or nil when `file` is not a well-formed MP4
    /// (no complete `moov`, truncated boxes, broken chunk-offset tables, `moov` too large).
    /// `iTunNORM` is the raw Sound Check string for the freeform iTunNORM item (the TagSet only keeps the
    /// derived gain). Fragmented MP4 (moof) is not supported.
    public static func inject(into file: [UInt8], tags: TagSet, iTunNORM: String? = nil) -> [UInt8]? {
        let top = MP4Boxes.children(in: file, range: 0 ..< file.count)
        guard let moov = top.first(where: { $0.type == "moov" }), !moov.isTruncated else { return nil }
        let moovChildren = MP4Boxes.children(in: file, range: moov.payloadRange)
        for child in moovChildren where child.isTruncated { return nil }

        // Items of an existing iTunes meta that we do not write (e.g. the encoder's iTunSMPB gapless info,
        // which the decoder needs to trim priming) are kept verbatim.
        var preserved: [UInt8] = []
        if let udta = moovChildren.first(where: { $0.type == "udta" }) {
            preserved = preservedItems(in: file, udta: udta)
        }
        let meta = metaBox(tags: tags, iTunNORM: iTunNORM, preserved: preserved)

        // New moov payload.
        var payload: [UInt8] = []
        var replacedUdta = false
        for child in moovChildren {
            if child.type == "udta" && !replacedUdta {
                let inner = MP4Boxes.children(in: file, range: child.payloadRange)
                for entry in inner where entry.isTruncated { return nil }
                var udtaPayload: [UInt8] = []
                for entry in inner where entry.type != "meta" {
                    udtaPayload.append(contentsOf: file[entry.start ..< entry.end])
                }
                udtaPayload.append(contentsOf: meta)
                payload.append(contentsOf: box("udta", udtaPayload))
                replacedUdta = true
            } else {
                payload.append(contentsOf: file[child.start ..< child.end])
            }
        }
        if !replacedUdta { payload.append(contentsOf: box("udta", meta)) }
        guard payload.count <= ParserLimits.maxElementBytes else { return nil }

        let oldSize = moov.end - moov.start
        let delta = (payload.count + 8) - oldSize
        if delta != 0 {
            guard shiftChunkOffsets(in: &payload, threshold: moov.end, delta: delta) else { return nil }
        }

        var out: [UInt8] = []
        out.reserveCapacity(file.count + max(0, delta))
        out.append(contentsOf: file[0 ..< moov.start])
        out.append(contentsOf: box("moov", payload))
        out.append(contentsOf: file[moov.end ..< file.count])
        return out
    }

    // MARK: Boxes

    /// size (32-bit) + four-character type + payload.
    static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.appendU32BE(UInt32(truncatingIfNeeded: payload.count + 8))
        out.append(contentsOf: fourCC(type))
        out.append(contentsOf: payload)
        return out
    }

    private static func fourCC(_ type: String) -> [UInt8] {
        var out: [UInt8] = []
        for scalar in type.unicodeScalars { out.append(UInt8(truncatingIfNeeded: scalar.value)) }
        while out.count < 4 { out.append(0x20) }
        return Array(out.prefix(4))
    }

    /// Item types this injector writes (freeform items are matched by their `name` instead).
    private static let writtenTypes: Set<String> = [
        "\u{A9}nam", "\u{A9}ART", "\u{A9}alb", "aART", "\u{A9}gen", "\u{A9}day", "trkn", "disk", "covr",
    ]
    private static let writtenFreeformNames: Set<String> = [
        "replaygain_track_gain", "replaygain_track_peak", "replaygain_album_gain", "replaygain_album_peak",
        "iTunNORM", "MusicBrainz Track Id", "MusicBrainz Release Group Id", "ISRC",
    ]

    /// ilst items under `udta > meta` (any meta) that `metaBox` will not write again, as raw bytes.
    static func preservedItems(in file: [UInt8], udta: MP4Box) -> [UInt8] {
        var out: [UInt8] = []
        for meta in MP4Boxes.children(in: file, range: udta.payloadRange)
        where meta.type == "meta" && !meta.isTruncated {
            let start = meta.payloadStart + 4  // full box: version and flags
            guard start <= meta.end else { continue }
            for ilst in MP4Boxes.children(in: file, range: start ..< meta.end)
            where ilst.type == "ilst" && !ilst.isTruncated {
                for item in MP4Boxes.children(in: file, range: ilst.payloadRange) where !item.isTruncated {
                    let keep: Bool
                    if item.type == "----" {
                        keep = !writtenFreeformNames.contains(freeformName(in: file, item: item) ?? "")
                    } else {
                        keep = !writtenTypes.contains(item.type)
                    }
                    if keep { out.append(contentsOf: file[item.start ..< item.end]) }
                }
            }
        }
        return out
    }

    /// The `name` of a freeform (`----`) item: a full box whose payload follows 4 bytes of version/flags.
    private static func freeformName(in file: [UInt8], item: MP4Box) -> String? {
        for child in MP4Boxes.children(in: file, range: item.payloadRange) where child.type == "name" && !child.isTruncated {
            let start = child.payloadStart + 4
            guard start <= child.end else { return nil }
            return String(decoding: file[start ..< child.end], as: UTF8.self)
        }
        return nil
    }

    private static func metaBox(tags: TagSet, iTunNORM: String?, preserved: [UInt8] = []) -> [UInt8] {
        var content: [UInt8] = [0, 0, 0, 0]  // version and flags

        // hdlr: handler type "mdir", manufacturer "appl", one NUL name byte (33 bytes in total).
        var handler: [UInt8] = [0, 0, 0, 0]
        handler.appendU32BE(0)
        handler.append(contentsOf: Array("mdir".utf8))
        handler.append(contentsOf: Array("appl".utf8))
        handler.appendU32BE(0)
        handler.appendU32BE(0)
        handler.append(0)
        content.append(contentsOf: box("hdlr", handler))

        var items: [UInt8] = []
        func text(_ type: String, _ value: String?) {
            guard let value = value, !value.isEmpty else { return }
            items.append(contentsOf: box(type, dataBox(type: 1, payload: Array(value.utf8))))
        }
        func freeform(_ name: String, _ value: String) {
            var inner: [UInt8] = []
            inner.append(contentsOf: box("mean", [0, 0, 0, 0] + Array("com.apple.iTunes".utf8)))
            inner.append(contentsOf: box("name", [0, 0, 0, 0] + Array(name.utf8)))
            inner.append(contentsOf: dataBox(type: 1, payload: Array(value.utf8)))
            items.append(contentsOf: box("----", inner))
        }
        let copyrightText = String(Character(Unicode.Scalar(copyright)))
        text(copyrightText + "nam", tags.title)
        text(copyrightText + "ART", tags.artist)
        text(copyrightText + "alb", tags.album)
        text("aART", tags.albumArtist)
        text(copyrightText + "gen", tags.genre)
        text(copyrightText + "day", tags.year.map { String($0) })
        if let number = tags.trackNumber {
            var value: [UInt8] = [0, 0]
            value.appendU16BE(UInt16(truncatingIfNeeded: number))
            value.appendU16BE(UInt16(truncatingIfNeeded: tags.trackTotal ?? 0))
            value.append(contentsOf: [0, 0])  // trkn is 8 bytes
            items.append(contentsOf: box("trkn", dataBox(type: 0, payload: value)))
        }
        if let number = tags.discNumber {
            var value: [UInt8] = [0, 0]
            value.appendU16BE(UInt16(truncatingIfNeeded: number))
            value.appendU16BE(UInt16(truncatingIfNeeded: tags.discTotal ?? 0))  // disk is 6 bytes
            items.append(contentsOf: box("disk", dataBox(type: 0, payload: value)))
        }
        if let artwork = tags.artwork, !artwork.bytes.isEmpty {
            let imageType: UInt32 = artwork.mimeType == "image/jpeg" ? 13 : 14
            items.append(contentsOf: box("covr", dataBox(type: imageType, payload: artwork.bytes)))
        }
        let gain = tags.replayGain
        if let value = gain.trackGainDB { freeform("replaygain_track_gain", ID3v2Writer.gainText(value)) }
        if let value = gain.trackPeak { freeform("replaygain_track_peak", ID3v2Writer.peakText(value)) }
        if let value = gain.albumGainDB { freeform("replaygain_album_gain", ID3v2Writer.gainText(value)) }
        if let value = gain.albumPeak { freeform("replaygain_album_peak", ID3v2Writer.peakText(value)) }
        if let norm = iTunNORM { freeform("iTunNORM", norm) }
        if let recording = tags.recordingMBID { freeform("MusicBrainz Track Id", recording) }
        if let group = tags.releaseGroupMBID { freeform("MusicBrainz Release Group Id", group) }
        if let isrc = tags.isrc { freeform("ISRC", isrc) }
        items.append(contentsOf: preserved)

        content.append(contentsOf: box("ilst", items))
        return box("meta", content)
    }

    /// `data` atom: version 0, 24-bit type flags, 32-bit locale 0, payload.
    private static func dataBox(type: UInt32, payload: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0]
        out.appendU24BE(type)
        out.appendU32BE(0)
        out.append(contentsOf: payload)
        return box("data", out)
    }

    // MARK: Chunk offsets

    /// Adds `delta` to every stco / co64 entry >= `threshold` in the trak boxes of a moov payload.
    private static func shiftChunkOffsets(in payload: inout [UInt8], threshold: Int, delta: Int) -> Bool {
        let total = payload.count
        return shiftIn(&payload, range: 0 ..< total, threshold: threshold, delta: delta, depth: 0)
    }

    private static func shiftIn(
        _ bytes: inout [UInt8],
        range: Range<Int>,
        threshold: Int,
        delta: Int,
        depth: Int
    ) -> Bool {
        guard depth < 6 else { return false }
        let children = MP4Boxes.children(in: bytes, range: range)
        for child in children {
            switch child.type {
            case "trak", "mdia", "minf", "stbl":
                if child.isTruncated { return false }
                if !shiftIn(&bytes, range: child.payloadRange, threshold: threshold, delta: delta, depth: depth + 1) {
                    return false
                }
            case "stco":
                if !shiftTable(&bytes, box: child, entrySize: 4, threshold: threshold, delta: delta) { return false }
            case "co64":
                if !shiftTable(&bytes, box: child, entrySize: 8, threshold: threshold, delta: delta) { return false }
            default:
                break
            }
        }
        return true
    }

    private static func shiftTable(
        _ bytes: inout [UInt8],
        box: MP4Box,
        entrySize: Int,
        threshold: Int,
        delta: Int
    ) -> Bool {
        if box.isTruncated { return false }
        var reader = ByteReader(bytes, range: box.payloadRange)
        guard reader.skip(4), let countRaw = reader.readU32BE(), let count = Int(exactly: countRaw) else {
            return false
        }
        let tableStart = box.payloadStart + 8
        let (needed, overflow) = count.multipliedReportingOverflow(by: entrySize)
        guard !overflow, needed <= box.end - tableStart else { return false }
        for index in 0 ..< count {
            let at = tableStart + index * entrySize
            var value: UInt64 = 0
            for part in 0 ..< entrySize { value = (value << 8) | UInt64(bytes[at + part]) }
            guard let signedValue = Int64(exactly: value) else { return false }
            if signedValue < Int64(threshold) { continue }
            let (shifted, addOverflow) = signedValue.addingReportingOverflow(Int64(delta))
            guard !addOverflow, shifted >= 0 else { return false }
            if entrySize == 4 && shifted > Int64(UInt32.max) { return false }
            for part in 0 ..< entrySize {
                let shift = Int64(8 * (entrySize - 1 - part))
                bytes[at + part] = UInt8(truncatingIfNeeded: shifted >> shift)
            }
        }
        return true
    }
}

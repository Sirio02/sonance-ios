// FLAC encoder for synthetic fixtures (spike S0.5; format: RFC 9639). Pure, no Foundation.
//
// 16-bit PCM, 1 or 2 independent channels, 44.1 kHz, fixed block size 4096 (last block shorter).
// Subframes are CONSTANT when every sample of the block is equal, else VERBATIM. Every field of the
// frame header and the subframes is a whole number of bytes, so no bit-level padding is needed
// (the "zero bits to byte alignment" of the spec is empty). Frames carry CRC-8 (header) and CRC-16.

import SonanceCore

public enum FLACWriter {
    public static let blockSize = 4096
    public static let sampleRate = 44100

    public struct Metadata: Sendable {
        /// Vorbis comments; nil writes no VORBIS_COMMENT block.
        public var comments: [FLACComment]?
        public var vendor: String
        /// nil writes no PICTURE block.
        public var picture: TagArtwork?
        /// Size of a trailing PADDING block; nil writes none.
        public var paddingBytes: Int?

        public init(
            comments: [FLACComment]? = nil,
            vendor: String = "Sonance fixture",
            picture: TagArtwork? = nil,
            paddingBytes: Int? = nil
        ) {
            self.comments = comments
            self.vendor = vendor
            self.picture = picture
            self.paddingBytes = paddingBytes
        }
    }

    /// Encodes `channels` (all the same length, at least one sample) as a FLAC file. Nil when the
    /// input is not 1 or 2 equal-length, non-empty channels.
    public static func build(channels: [[Int16]], metadata: Metadata = Metadata()) -> [UInt8]? {
        guard channels.count == 1 || channels.count == 2, let first = channels.first, !first.isEmpty else {
            return nil
        }
        for channel in channels where channel.count != first.count { return nil }
        let total = first.count

        // Audio frames.
        var frames: [[UInt8]] = []
        var offset = 0
        var frameNumber = 0
        while offset < total {
            let count = min(blockSize, total - offset)
            var channelBlocks: [[Int16]] = []
            for channel in channels { channelBlocks.append(Array(channel[offset ..< offset + count])) }
            frames.append(encodeFrame(channelBlocks, frameNumber: frameNumber))
            offset += count
            frameNumber += 1
        }

        let smallest = frames.map { $0.count }.min() ?? 0
        let largest = frames.map { $0.count }.max() ?? 0
        let lastBlock = total - (frames.count - 1) * blockSize
        let blockMaximum = frames.count > 1 ? blockSize : max(16, lastBlock)
        let blockMinimum = frames.count > 1 ? blockSize : max(16, lastBlock)

        // Metadata blocks: (type, data).
        var blocks: [(Int, [UInt8])] = []
        blocks.append((0, streamInfo(
            blockMinimum: blockMinimum, blockMaximum: blockMaximum,
            frameMinimum: smallest, frameMaximum: largest,
            channelCount: channels.count, totalSamples: total)))
        if let comments = metadata.comments {
            blocks.append((4, vorbisComment(vendor: metadata.vendor, comments: comments)))
        }
        if let picture = metadata.picture {
            blocks.append((6, pictureBlock(picture)))
        }
        if let padding = metadata.paddingBytes {
            blocks.append((1, [UInt8](repeating: 0, count: max(0, padding))))
        }

        var out: [UInt8] = [0x66, 0x4C, 0x61, 0x43]  // "fLaC"
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            out.append(UInt8(block.0) | (isLast ? 0x80 : 0))
            out.appendU24BE(UInt32(truncatingIfNeeded: block.1.count))
            out.append(contentsOf: block.1)
        }
        for frame in frames { out.append(contentsOf: frame) }
        return out
    }

    /// Standard Vorbis comment keys for `tags`: TITLE, ARTIST, ALBUM, ALBUMARTIST, TRACKNUMBER, TRACKTOTAL,
    /// DISCNUMBER, DISCTOTAL, DATE, GENRE and the four REPLAYGAIN_* keys (only those that are present).
    public static func vorbisComments(from tags: TagSet) -> [FLACComment] {
        var out: [FLACComment] = []
        func add(_ key: String, _ value: String?) {
            guard let value = value, !value.isEmpty else { return }
            out.append(FLACComment(key: key, value: value))
        }
        add("TITLE", tags.title)
        add("ARTIST", tags.artist)
        add("ALBUM", tags.album)
        add("ALBUMARTIST", tags.albumArtist)
        add("TRACKNUMBER", tags.trackNumber.map { String($0) })
        add("TRACKTOTAL", tags.trackTotal.map { String($0) })
        add("DISCNUMBER", tags.discNumber.map { String($0) })
        add("DISCTOTAL", tags.discTotal.map { String($0) })
        add("DATE", tags.year.map { String($0) })
        add("GENRE", tags.genre)
        add("REPLAYGAIN_TRACK_GAIN", tags.replayGain.trackGainDB.map { ID3v2Writer.gainText($0) })
        add("REPLAYGAIN_TRACK_PEAK", tags.replayGain.trackPeak.map { ID3v2Writer.peakText($0) })
        add("REPLAYGAIN_ALBUM_GAIN", tags.replayGain.albumGainDB.map { ID3v2Writer.gainText($0) })
        add("REPLAYGAIN_ALBUM_PEAK", tags.replayGain.albumPeak.map { ID3v2Writer.peakText($0) })
        add("MUSICBRAINZ_TRACKID", tags.recordingMBID)
        add("MUSICBRAINZ_RELEASEGROUPID", tags.releaseGroupMBID)
        add("ISRC", tags.isrc)
        return out
    }

    // MARK: Metadata blocks

    static func streamInfo(
        blockMinimum: Int,
        blockMaximum: Int,
        frameMinimum: Int,
        frameMaximum: Int,
        channelCount: Int,
        totalSamples: Int
    ) -> [UInt8] {
        var out: [UInt8] = []
        out.appendU16BE(UInt16(truncatingIfNeeded: blockMinimum))
        out.appendU16BE(UInt16(truncatingIfNeeded: blockMaximum))
        out.appendU24BE(UInt32(truncatingIfNeeded: frameMinimum))
        out.appendU24BE(UInt32(truncatingIfNeeded: frameMaximum))
        // 20 bits sample rate, 3 bits channels - 1, 5 bits bits per sample - 1, 36 bits total samples.
        var packed: UInt64 = UInt64(sampleRate) << 44
        packed |= UInt64(channelCount - 1) << 41
        packed |= UInt64(15) << 36
        packed |= UInt64(truncatingIfNeeded: totalSamples) & 0xF_FFFF_FFFF
        out.appendU64BE(packed)
        out.append(contentsOf: [UInt8](repeating: 0, count: 16))  // MD5 0 = unknown
        return out
    }

    static func vorbisComment(vendor: String, comments: [FLACComment]) -> [UInt8] {
        var out: [UInt8] = []
        let vendorBytes = Array(vendor.utf8)
        out.appendU32LE(UInt32(truncatingIfNeeded: vendorBytes.count))
        out.append(contentsOf: vendorBytes)
        out.appendU32LE(UInt32(truncatingIfNeeded: comments.count))
        for comment in comments {
            let entry = Array((comment.key + "=" + comment.value).utf8)
            out.appendU32LE(UInt32(truncatingIfNeeded: entry.count))
            out.append(contentsOf: entry)
        }
        return out
    }

    static func pictureBlock(_ picture: TagArtwork) -> [UInt8] {
        var out: [UInt8] = []
        out.appendU32BE(UInt32(truncatingIfNeeded: picture.pictureType ?? 3))
        let mime = Array(picture.mimeType.utf8)
        out.appendU32BE(UInt32(truncatingIfNeeded: mime.count))
        out.append(contentsOf: mime)
        out.appendU32BE(0)  // description length
        out.appendU32BE(0)  // width (unknown)
        out.appendU32BE(0)  // height
        out.appendU32BE(0)  // colour depth
        out.appendU32BE(0)  // indexed colours
        out.appendU32BE(UInt32(truncatingIfNeeded: picture.bytes.count))
        out.append(contentsOf: picture.bytes)
        return out
    }

    // MARK: Frames

    /// One audio frame holding `blocks` (one array per channel, equal length 1...4096).
    static func encodeFrame(_ blocks: [[Int16]], frameNumber: Int) -> [UInt8] {
        let count = blocks.first?.count ?? 0
        var frame: [UInt8] = [0xFF, 0xF8]  // sync, fixed block size
        var tail: [UInt8] = []
        let sizeCode: UInt8
        if count == blockSize {
            sizeCode = 0b1100  // 4096
        } else if count <= 256 {
            sizeCode = 0b0110  // 8-bit (size - 1) at the end of the header
            tail = [UInt8(truncatingIfNeeded: count - 1)]
        } else {
            sizeCode = 0b0111  // 16-bit (size - 1)
            tail.appendU16BE(UInt16(truncatingIfNeeded: count - 1))
        }
        frame.append((sizeCode << 4) | 0b1001)  // block size code, sample rate code 44.1 kHz
        // Channel assignment: independent channels (count - 1); sample size code 100 = 16 bits.
        frame.append(UInt8(truncatingIfNeeded: blocks.count - 1) << 4 | 0b1000)
        frame.append(contentsOf: utf8Coded(frameNumber))
        frame.append(contentsOf: tail)
        frame.append(Checksums.crc8(frame))

        for block in blocks {
            var allEqual = true
            if let first = block.first {
                for sample in block where sample != first {
                    allEqual = false
                    break
                }
            }
            if allEqual, let first = block.first {
                frame.append(0b0_000000_0)  // CONSTANT, no wasted bits
                frame.appendU16BE(UInt16(bitPattern: first))
            } else {
                frame.append(0b0_000001_0)  // VERBATIM, no wasted bits
                for sample in block { frame.appendU16BE(UInt16(bitPattern: sample)) }
            }
        }
        frame.appendU16BE(Checksums.crc16(frame))
        return frame
    }

    /// The frame number in the "UTF-8" scheme of the spec (up to 31 bits).
    static func utf8Coded(_ value: Int) -> [UInt8] {
        let number = UInt32(truncatingIfNeeded: max(0, min(value, 0x7FFF_FFFF)))
        if number < 0x80 { return [UInt8(truncatingIfNeeded: number)] }
        let total: Int
        if number < 0x800 {
            total = 2
        } else if number < 0x1_0000 {
            total = 3
        } else if number < 0x20_0000 {
            total = 4
        } else if number < 0x400_0000 {
            total = 5
        } else {
            total = 6
        }
        var bytes: [UInt8] = []
        var rest = number
        for _ in 0 ..< total - 1 {
            bytes.append(0x80 | UInt8(truncatingIfNeeded: rest & 0x3F))
            rest >>= 6
        }
        let markers: [UInt8] = [0, 0, 0xC0, 0xE0, 0xF0, 0xF8, 0xFC]
        bytes.append(markers[total] | UInt8(truncatingIfNeeded: rest))
        return Array(bytes.reversed())
    }
}

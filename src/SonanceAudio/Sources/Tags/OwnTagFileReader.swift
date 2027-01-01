// Our tag reader for files on disk (import pipeline, ADR 0019 and 0030; origin: spike S0.5): it never loads a whole file. It walks the container by
// seeking (ID3 header, FLAC metadata blocks, RIFF chunk headers, top-level MP4 boxes), reads only the
// metadata it needs (each piece capped at `ParserLimits.maxElementBytes`) and feeds the pure parsers of
// SonanceCore with the assembled slices. Truncated or oversized files set `capped`, they never trap.

import Foundation
import SonanceCore

/// Random access to the bytes of a file (or of an array in tests). Counts what it hands out.
final class TagByteSource {
    let size: UInt64
    private let reader: (UInt64, Int) -> [UInt8]?
    private(set) var bytesRead: Int = 0

    init(size: UInt64, reader: @escaping (UInt64, Int) -> [UInt8]?) {
        self.size = size
        self.reader = reader
    }

    static func memory(_ bytes: [UInt8]) -> TagByteSource {
        TagByteSource(size: UInt64(bytes.count)) { offset, count in
            guard let start = Int(exactly: offset), count >= 0, start <= bytes.count,
                count <= bytes.count - start
            else { return nil }
            return Array(bytes[start ..< start + count])
        }
    }

    static func file(_ handle: FileHandle) throws -> TagByteSource {
        let end: UInt64 = try handle.seekToEnd()
        return TagByteSource(size: end) { offset, count in
            do {
                try handle.seek(toOffset: offset)
                // The bytes read stay in memory until the thread's pool is emptied: at once, not after a whole import.
                return try autoreleasepool { () throws -> [UInt8]? in
                    guard let data = try handle.read(upToCount: count) else { return nil }
                    return [UInt8](data)
                }
            } catch {
                return nil
            }
        }
    }

    /// Exactly `count` bytes at `offset`, or nil when they are not all there.
    func read(_ offset: UInt64, _ count: Int) -> [UInt8]? {
        guard count >= 0, offset <= size, UInt64(count) <= size - offset else { return nil }
        if count == 0 { return [] }
        guard let bytes = reader(offset, count), bytes.count == count else { return nil }
        bytesRead = bytesRead &+ count
        return bytes
    }

    /// Up to `maxCount` bytes at `offset` (fewer at the end of the data), nil when `offset` is past the end.
    func readUpTo(_ offset: UInt64, _ maxCount: Int) -> [UInt8]? {
        guard maxCount >= 0, offset <= size else { return nil }
        let available: UInt64 = size - offset
        let count: Int = Int(min(UInt64(maxCount), available))
        return read(offset, count)
    }
}

enum OwnTagFileReader {
    /// Largest piece of metadata read in one go (and in total for FLAC, RIFF).
    static let cap: Int = ParserLimits.maxElementBytes
    /// Upper bound on blocks / chunks / boxes walked, against files made of millions of tiny entries.
    static let maxSteps: Int = 100_000

    private static let fLaC: [UInt8] = [0x66, 0x4C, 0x61, 0x43]
    private static let info: [UInt8] = [0x49, 0x4E, 0x46, 0x4F]

    static func read(_ source: TagByteSource) -> TagReadResult {
        var result = TagReadResult()
        fill(source, into: &result)
        result.bytesRead = source.bytesRead
        return result
    }

    private static func fill(_ source: TagByteSource, into result: inout TagReadResult) {
        guard let head = source.readUpTo(0, 16), !head.isEmpty else {
            result.container = .unknown
            return
        }
        if hasBytes(head, at: 0, fLaC) {
            readFLAC(source, start: 0, into: &result)
            return
        }
        if hasBytes(head, at: 0, [0x49, 0x44, 0x33]) {
            readID3(source, head: head, into: &result)
            return
        }
        if hasBytes(head, at: 0, [0x52, 0x49, 0x46, 0x46]) && hasBytes(head, at: 8, [0x57, 0x41, 0x56, 0x45]) {
            readRIFF(source, into: &result)
            return
        }
        if hasBytes(head, at: 4, [0x66, 0x74, 0x79, 0x70]) {
            readMP4(source, into: &result)
            return
        }
        if head.count >= 2 && head[0] == 0xFF && (head[1] & 0xE0) == 0xE0 {
            result.container = .mpegSync
            result.opened = true
            result.diagnostics.append("MPEG senza ID3v2 iniziale: nessun tag letto")
            return
        }
        result.container = .unknown
    }

    // MARK: ID3 (MPEG audio, or FLAC behind a tag)

    private static func readID3(_ source: TagByteSource, head: [UInt8], into result: inout TagReadResult) {
        guard let tagSize = ID3v2.leadingTagSize(in: head) else {
            result.container = .unknown
            return
        }
        if let after = source.read(UInt64(tagSize), 4), after == fLaC {
            readFLAC(source, start: UInt64(tagSize), into: &result)
            return
        }
        let major: Int = Int(head[3])
        guard major == 3 || major == 4 else {
            result.container = .id3Unsupported(major: major)
            return
        }
        result.container = .id3Mpeg
        if tagSize > cap {
            result.capped = true
            return
        }
        guard let bytes = source.readUpTo(0, tagSize) else { return }
        if bytes.count < tagSize { result.capped = true }
        if let tag = ID3v2.parse(bytes) {
            result.opened = true
            result.tags = tag.tags
        }
    }

    // MARK: FLAC

    /// Reads the STREAMINFO, VORBIS_COMMENT and PICTURE blocks that follow "fLaC" at `start`; other blocks
    /// (padding, seek table, ...) are stepped over without being read.
    private static func readFLAC(_ source: TagByteSource, start: UInt64, into result: inout TagReadResult) {
        result.container = start == 0 ? .flac : .flacWithID3
        var assembled: [UInt8] = fLaC
        var offset: UInt64 = start + 4
        var finished = false
        var steps = 0
        while steps < maxSteps {
            steps += 1
            guard let header = source.read(offset, 4) else {
                result.capped = true  // the file ends inside the block list
                break
            }
            let isLast: Bool = (header[0] & 0x80) != 0
            let type: Int = Int(header[0] & 0x7F)
            let length: Int = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            offset += 4
            if type == 127 { break }
            if type == 0 || type == 4 || type == 6 {
                if assembled.count + 4 + length > cap {
                    result.capped = true
                    break
                }
                guard let body = source.read(offset, length) else {
                    result.capped = true
                    break
                }
                assembled.append(contentsOf: header)
                assembled.append(contentsOf: body)
            }
            offset += UInt64(length)
            if isLast {
                finished = true
                break
            }
        }
        if !finished && steps >= maxSteps { result.capped = true }
        if let metadata = FLACMetadata.parse(assembled) {
            result.opened = true
            result.tags = metadata.tags
        }
    }

    // MARK: RIFF / WAVE

    /// Walks the chunk headers and reads only LIST/INFO and "id3 " bodies (audio data is never read).
    private static func readRIFF(_ source: TagByteSource, into result: inout TagReadResult) {
        result.container = .riffWave
        var assembled: [UInt8] = [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45]
        var offset: UInt64 = 12
        var steps = 0
        while steps < maxSteps, offset <= source.size, source.size - offset >= 8 {
            steps += 1
            guard let header = source.read(offset, 8) else { break }
            var size: UInt64 = 0
            for index in (4 ..< 8).reversed() { size = size << 8 | UInt64(header[index]) }
            let bodyOffset: UInt64 = offset + 8
            let id: [UInt8] = Array(header[0 ..< 4])
            var isTagChunk = false
            if id == [0x69, 0x64, 0x33, 0x20] || id == [0x49, 0x44, 0x33, 0x20] {  // "id3 " / "ID3 "
                isTagChunk = true
            } else if id == [0x4C, 0x49, 0x53, 0x54], size >= 4, let type = source.read(bodyOffset, 4), type == info {
                isTagChunk = true  // LIST of type INFO (adtl and others are skipped)
            }
            if isTagChunk {
                if size > UInt64(cap) || assembled.count + 8 + Int(size) > cap {
                    result.capped = true
                } else {
                    let length: Int = Int(size)
                    let body: [UInt8] = source.readUpTo(bodyOffset, length) ?? []
                    assembled.append(contentsOf: header)
                    assembled.append(contentsOf: body)
                    if body.count < length {
                        result.capped = true  // the file ends inside the chunk
                    } else if length % 2 == 1 {
                        assembled.append(0)
                    }
                }
            }
            let padded: UInt64 = size + (size & 1)
            let (next, overflow) = bodyOffset.addingReportingOverflow(padded)
            if overflow || next <= offset { break }
            offset = next
        }
        if steps >= maxSteps { result.capped = true }
        if let riff = RIFFTags.parse(assembled) {
            result.opened = true
            result.tags = riff.merged
        }
    }

    // MARK: MP4

    /// Walks the top-level boxes (mdat is stepped over) and reads only `moov`.
    private static func readMP4(_ source: TagByteSource, into result: inout TagReadResult) {
        result.container = .mp4
        var offset: UInt64 = 0
        var steps = 0
        while steps < maxSteps, offset < source.size {
            steps += 1
            guard let header = source.readUpTo(offset, 16), header.count >= 8 else { break }
            var size32: UInt64 = 0
            for index in 0 ..< 4 { size32 = size32 << 8 | UInt64(header[index]) }
            var headerSize: UInt64 = 8
            var total: UInt64 = size32
            if size32 == 1 {
                guard header.count >= 16 else { break }
                total = 0
                for index in 8 ..< 16 { total = total << 8 | UInt64(header[index]) }
                headerSize = 16
            } else if size32 == 0 {
                total = source.size - offset
            }
            guard total >= headerSize else { break }
            if hasBytes(header, at: 4, [0x6D, 0x6F, 0x6F, 0x76]) {  // "moov"
                if total > UInt64(cap) {
                    result.capped = true
                    break
                }
                guard let bytes = source.readUpTo(offset, Int(total)) else { break }
                if UInt64(bytes.count) < total { result.capped = true }
                if let tags = MP4Tags.parse(bytes) {
                    result.opened = true
                    result.tags = tags
                }
                return
            }
            let (next, overflow) = offset.addingReportingOverflow(total)
            if overflow { break }
            offset = next
        }
        if steps >= maxSteps { result.capped = true }
    }

    // MARK: Helpers

    static func hasBytes(_ bytes: [UInt8], at offset: Int, _ expected: [UInt8]) -> Bool {
        guard offset >= 0, offset <= bytes.count, expected.count <= bytes.count - offset else { return false }
        for index in 0 ..< expected.count where bytes[offset + index] != expected[index] { return false }
        return true
    }
}

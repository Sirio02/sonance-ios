// Bounds-checked byte cursor for the tag parsers (spike S0.5). Pure, no Foundation.
// Every read returns nil instead of trapping when the data is too short.

public enum ParserLimits {
    /// Largest single frame, block or box the tag parsers accept (64 MiB). A declared length above
    /// this is refused before anything is allocated.
    public static let maxElementBytes: Int = 64 * 1024 * 1024
}

/// Cursor over `bytes[position ..< limit]`. A value type: copies are independent.
public struct ByteReader: Sendable {
    public let bytes: [UInt8]
    public private(set) var position: Int
    public let limit: Int

    public init(_ bytes: [UInt8]) {
        self.bytes = bytes
        self.position = 0
        self.limit = bytes.count
    }

    /// Reader over `range`, clamped to the array.
    public init(_ bytes: [UInt8], range: Range<Int>) {
        let lower = max(0, min(range.lowerBound, bytes.count))
        let upper = max(lower, min(range.upperBound, bytes.count))
        self.bytes = bytes
        self.position = lower
        self.limit = upper
    }

    public var remaining: Int { limit - position }
    public var isAtEnd: Bool { position >= limit }

    /// Advances by `count` bytes. False (and no move) when fewer remain or `count` is negative.
    @discardableResult
    public mutating func skip(_ count: Int) -> Bool {
        guard count >= 0, count <= remaining else { return false }
        position += count
        return true
    }

    public func peekU8() -> UInt8? {
        guard position < limit else { return nil }
        return bytes[position]
    }

    public mutating func readU8() -> UInt8? {
        guard position < limit else { return nil }
        let value = bytes[position]
        position += 1
        return value
    }

    public mutating func readU16BE() -> UInt16? {
        guard let value = readBigEndian(2) else { return nil }
        return UInt16(truncatingIfNeeded: value)
    }

    public mutating func readU24BE() -> UInt32? {
        guard let value = readBigEndian(3) else { return nil }
        return UInt32(truncatingIfNeeded: value)
    }

    public mutating func readU32BE() -> UInt32? {
        guard let value = readBigEndian(4) else { return nil }
        return UInt32(truncatingIfNeeded: value)
    }

    public mutating func readU64BE() -> UInt64? {
        readBigEndian(8)
    }

    public mutating func readU16LE() -> UInt16? {
        guard let value = readLittleEndian(2) else { return nil }
        return UInt16(truncatingIfNeeded: value)
    }

    public mutating func readU32LE() -> UInt32? {
        guard let value = readLittleEndian(4) else { return nil }
        return UInt32(truncatingIfNeeded: value)
    }

    /// ID3v2 sync-safe integer: four bytes of seven bits. Nil (no move) if a byte has the high bit set.
    public mutating func readSyncSafe32() -> Int? {
        guard remaining >= 4 else { return nil }
        let b0 = Int(bytes[position])
        let b1 = Int(bytes[position + 1])
        let b2 = Int(bytes[position + 2])
        let b3 = Int(bytes[position + 3])
        guard (b0 | b1 | b2 | b3) & 0x80 == 0 else { return nil }
        position += 4
        return (b0 << 21) | (b1 << 14) | (b2 << 7) | b3
    }

    /// Copies the next `count` bytes. Nil (no move) when fewer remain or `count` is negative.
    public mutating func readBytes(_ count: Int) -> [UInt8]? {
        guard count >= 0, count <= remaining else { return nil }
        let result = Array(bytes[position ..< position + count])
        position += count
        return result
    }

    /// Sub-reader over the next `count` bytes (no copy); this reader moves past them.
    public mutating func slice(_ count: Int) -> ByteReader? {
        guard count >= 0, count <= remaining else { return nil }
        let sub = ByteReader(bytes, range: position ..< position + count)
        position += count
        return sub
    }

    private mutating func readBigEndian(_ count: Int) -> UInt64? {
        guard count >= 0, count <= 8, remaining >= count else { return nil }
        var value: UInt64 = 0
        for index in 0 ..< count {
            value = (value << 8) | UInt64(bytes[position + index])
        }
        position += count
        return value
    }

    private mutating func readLittleEndian(_ count: Int) -> UInt64? {
        guard count >= 0, count <= 8, remaining >= count else { return nil }
        var value: UInt64 = 0
        var index = count - 1
        while index >= 0 {
            value = (value << 8) | UInt64(bytes[position + index])
            index -= 1
        }
        position += count
        return value
    }
}

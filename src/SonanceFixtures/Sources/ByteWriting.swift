// Byte-level helpers for the fixture writers (spike S0.5). Pure, no Foundation.

extension Array where Element == UInt8 {
    mutating func appendU16BE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func appendU24BE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func appendU32BE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value >> 24))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func appendU64BE(_ value: UInt64) {
        var shift: UInt64 = 56
        while true {
            append(UInt8(truncatingIfNeeded: value >> shift))
            if shift == 0 { break }
            shift -= 8
        }
    }

    mutating func appendU16LE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendU32LE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }

    /// ID3v2 sync-safe integer (four bytes of seven bits). The value is clamped to 28 bits.
    mutating func appendSyncSafe32(_ value: Int) {
        let clamped = UInt32(truncatingIfNeeded: Swift.max(0, Swift.min(value, 0x0FFF_FFFF)))
        append(UInt8(truncatingIfNeeded: (clamped >> 21) & 0x7F))
        append(UInt8(truncatingIfNeeded: (clamped >> 14) & 0x7F))
        append(UInt8(truncatingIfNeeded: (clamped >> 7) & 0x7F))
        append(UInt8(truncatingIfNeeded: clamped & 0x7F))
    }

    /// Characters as single bytes (code points above 0xFF become "?").
    mutating func appendLatin1(_ text: String) {
        append(contentsOf: FixtureBytes.latin1(text))
    }

    mutating func appendUTF8(_ text: String) {
        append(contentsOf: Array(text.utf8))
    }
}

enum FixtureBytes {
    static func latin1(_ text: String) -> [UInt8] {
        var out: [UInt8] = []
        for scalar in text.unicodeScalars {
            out.append(scalar.value <= 0xFF ? UInt8(truncatingIfNeeded: scalar.value) : 0x3F)
        }
        return out
    }

    /// Fixed-point decimal text with `places` digits after the point ("-6.54"), no Foundation.
    static func decimal(_ value: Double, places: Int) -> String {
        guard value.isFinite, places >= 0, places <= 9 else { return "0" }
        var scale = 1
        for _ in 0 ..< places { scale *= 10 }
        let scaled = (abs(value) * Double(scale)).rounded()
        guard scaled < 1.0e15 else { return "0" }
        let total = Int(scaled)
        let whole = total / scale
        let fraction = total % scale
        var fractionText = String(fraction)
        while fractionText.count < places { fractionText = "0" + fractionText }
        let sign = (value < 0 && total != 0) ? "-" : ""
        return places == 0 ? sign + String(whole) : sign + String(whole) + "." + fractionText
    }
}

/// Checksums used by the container formats (FLAC, PNG).
public enum Checksums {
    /// CRC-8, polynomial 0x07, initial value 0, no reflection (FLAC frame headers). "123456789" -> 0xF4.
    public static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0 ..< 8 {
                if (crc & 0x80) != 0 {
                    crc = (crc << 1) ^ 0x07
                } else {
                    crc = crc << 1
                }
            }
        }
        return crc
    }

    /// CRC-16, polynomial 0x8005, initial value 0, no reflection (FLAC frames). "123456789" -> 0xFEE8.
    public static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0 ..< 8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x8005
                } else {
                    crc = crc << 1
                }
            }
        }
        return crc
    }

    /// CRC-32 (IEEE 802.3, reflected, as in PNG and zip). "123456789" -> 0xCBF43926.
    public static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc = crc >> 1
                }
            }
        }
        return ~crc
    }

    /// Adler-32 (zlib trailer). "Wikipedia" -> 0x11E60398.
    public static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }
}

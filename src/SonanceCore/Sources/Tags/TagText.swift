// Text helpers shared by the tag parsers. Pure, no Foundation. Nothing is normalised (NFC etc.):
// that is the caller's job (SPEC 9.2).

enum TagText {
    // MARK: Decoding

    static func latin1(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            scalars.append(Unicode.Scalar(byte))
        }
        return String(scalars)
    }

    /// Lossy: invalid sequences become U+FFFD.
    static func utf8Lossy(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// Nil when `bytes` is not valid UTF-8.
    static func utf8Strict(_ bytes: [UInt8]) -> String? {
        var iterator = bytes.makeIterator()
        var decoder = UTF8()
        var scalars = String.UnicodeScalarView()
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar):
                scalars.append(scalar)
            case .emptyInput:
                return String(scalars)
            case .error:
                return nil
            }
        }
    }

    /// UTF-16 with BOM detection. Without a BOM `defaultBigEndian` decides. A dangling odd byte is ignored.
    static func utf16(_ bytes: [UInt8], defaultBigEndian: Bool) -> String {
        var start = 0
        var bigEndian = defaultBigEndian
        if bytes.count >= 2 {
            if bytes[0] == 0xFF && bytes[1] == 0xFE {
                bigEndian = false
                start = 2
            } else if bytes[0] == 0xFE && bytes[1] == 0xFF {
                bigEndian = true
                start = 2
            }
        }
        var units: [UInt16] = []
        units.reserveCapacity((bytes.count - start) / 2)
        var index = start
        while index + 1 < bytes.count {
            let first = UInt16(bytes[index])
            let second = UInt16(bytes[index + 1])
            units.append(bigEndian ? ((first << 8) | second) : ((second << 8) | first))
            index += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: ID3v2 text fields

    /// Decodes the text of an ID3v2 text field (bytes after the encoding byte) into its NUL-separated
    /// values; empty values are dropped. Encodings: 0 Latin-1, 1 UTF-16 (BOM), 2 UTF-16BE, 3 UTF-8;
    /// anything else is read as Latin-1.
    static func id3Values(_ bytes: [UInt8], encoding: UInt8) -> [String] {
        var values: [String] = []
        if encoding == 1 || encoding == 2 {
            var segment: [UInt8] = []
            var index = 0
            while index < bytes.count {
                if index + 1 < bytes.count {
                    if bytes[index] == 0 && bytes[index + 1] == 0 {
                        appendUTF16Segment(segment, bigEndian: encoding == 2, to: &values)
                        segment = []
                    } else {
                        segment.append(bytes[index])
                        segment.append(bytes[index + 1])
                    }
                    index += 2
                } else {
                    index += 1  // dangling byte
                }
            }
            appendUTF16Segment(segment, bigEndian: encoding == 2, to: &values)
        } else {
            var segment: [UInt8] = []
            for byte in bytes {
                if byte == 0 {
                    appendByteSegment(segment, encoding: encoding, to: &values)
                    segment = []
                } else {
                    segment.append(byte)
                }
            }
            appendByteSegment(segment, encoding: encoding, to: &values)
        }
        return values
    }

    /// One field decoded as a single string (no splitting on NUL).
    static func decodeSingle(_ bytes: [UInt8], encoding: UInt8) -> String {
        switch encoding {
        case 1: return utf16(bytes, defaultBigEndian: false)
        case 2: return utf16(bytes, defaultBigEndian: true)
        case 3: return utf8Lossy(bytes)
        default: return latin1(bytes)
        }
    }

    /// Reads bytes up to the next terminator (one NUL for 8-bit encodings, an aligned 00 00 pair for
    /// UTF-16) and moves past it. Without a terminator the rest of the reader is returned.
    static func readTerminated(_ reader: inout ByteReader, encoding: UInt8) -> [UInt8] {
        var out: [UInt8] = []
        if encoding == 1 || encoding == 2 {
            while reader.remaining >= 2 {
                guard let first = reader.readU8(), let second = reader.readU8() else { break }
                if first == 0 && second == 0 { return out }
                out.append(first)
                out.append(second)
            }
            reader.skip(reader.remaining)
            return out
        }
        while let byte = reader.readU8() {
            if byte == 0 { return out }
            out.append(byte)
        }
        return out
    }

    private static func appendUTF16Segment(_ segment: [UInt8], bigEndian: Bool, to values: inout [String]) {
        if segment.isEmpty { return }
        let text = utf16(segment, defaultBigEndian: bigEndian)
        if !text.isEmpty { values.append(text) }
    }

    private static func appendByteSegment(_ segment: [UInt8], encoding: UInt8, to values: inout [String]) {
        if segment.isEmpty { return }
        let text = encoding == 3 ? utf8Lossy(segment) : latin1(segment)
        if !text.isEmpty { values.append(text) }
    }

    // MARK: Numbers

    /// "3" -> 3. Surrounding spaces and NULs are ignored; digits only, at most 9 of them.
    static func parseInt(_ text: String) -> Int? {
        let scalars = trimmed(Array(text.unicodeScalars))
        guard !scalars.isEmpty, scalars.count <= 9 else { return nil }
        var value = 0
        for scalar in scalars {
            guard scalar.value >= 0x30, scalar.value <= 0x39 else { return nil }
            value = value * 10 + Int(scalar.value - 0x30)
        }
        return value
    }

    /// "3/12" -> (3, 12); "3" -> (3, nil); "0" and "0/0" count as absent.
    static func numberPair(_ text: String) -> (number: Int?, total: Int?) {
        var numberText = text
        var totalText: String?
        let scalars = Array(text.unicodeScalars)
        if let slash = scalars.firstIndex(where: { $0.value == 0x2F }) {
            numberText = String(String.UnicodeScalarView(scalars[0 ..< slash]))
            totalText = String(String.UnicodeScalarView(scalars[(slash + 1)...]))
        }
        var number = parseInt(numberText)
        var total: Int?
        if let totalText = totalText { total = parseInt(totalText) }
        if number == 0 { number = nil }
        if total == 0 { total = nil }
        return (number, total)
    }

    /// First four characters as a year ("2019-05-03" -> 2019). Nil unless they are four digits.
    static func leadingYear(_ text: String) -> Int? {
        let scalars = trimmed(Array(text.unicodeScalars))
        guard scalars.count >= 4 else { return nil }
        var value = 0
        for index in 0 ..< 4 {
            let digit = scalars[index].value
            guard digit >= 0x30, digit <= 0x39 else { return nil }
            value = value * 10 + Int(digit - 0x30)
        }
        return value
    }

    /// ID3v2 TCON: "(17)Rock" -> "Rock"; "((x" -> "(x". A bare reference such as "(17)" or "17" is
    /// kept raw (mapping the ID3v1 genre table is not done here).
    static func normalizeGenre(_ raw: String) -> String {
        let scalars = Array(raw.unicodeScalars)
        if scalars.count >= 2, scalars[0].value == 0x28, scalars[1].value == 0x28 {
            return String(String.UnicodeScalarView(scalars[1...]))
        }
        var index = 0
        var removedReference = false
        while index < scalars.count, scalars[index].value == 0x28 {
            var close = index + 1
            while close < scalars.count, scalars[close].value != 0x29 { close += 1 }
            guard close < scalars.count else { break }
            index = close + 1
            removedReference = true
        }
        if removedReference, index < scalars.count {
            return String(String.UnicodeScalarView(scalars[index...]))
        }
        return raw
    }

    // MARK: Small helpers

    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return value == 0x20 || value == 0x09 || value == 0x0A || value == 0x0D || value == 0 || value == 0xA0
    }

    static func trimmed(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var start = 0
        var end = scalars.count
        while start < end, isSpace(scalars[start]) { start += 1 }
        while end > start, isSpace(scalars[end - 1]) { end -= 1 }
        return Array(scalars[start ..< end])
    }

    /// Sniffs an image MIME type from its first bytes.
    static func sniffImageMime(_ bytes: [UInt8]) -> String {
        if bytes.count >= 8, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return "image/png"
        }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return "image/jpeg"
        }
        if bytes.count >= 3, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46 {
            return "image/gif"
        }
        return "application/octet-stream"
    }

    /// Joins values with "; ", nil when there are none.
    static func joined(_ values: [String]) -> String? {
        values.isEmpty ? nil : values.joined(separator: "; ")
    }
}

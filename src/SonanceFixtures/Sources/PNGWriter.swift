// Minimal PNG encoder for the synthetic cover art (spike S0.5). RGB 8-bit, filter 0 on every row,
// zlib stream made of stored (uncompressed) deflate blocks. Pure, no Foundation.

public enum PNGWriter {
    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// Encodes `pixels` (RGB, row by row, 3 bytes per pixel) as a PNG. Empty when the arguments do not
    /// describe an image (non-positive size or wrong pixel count).
    public static func encodeRGB8(width: Int, height: Int, pixels: [UInt8]) -> [UInt8] {
        guard width > 0, height > 0, width <= 16384, height <= 16384, pixels.count == width * height * 3 else {
            return []
        }
        var raw: [UInt8] = []
        raw.reserveCapacity(height * (1 + width * 3))
        let rowBytes = width * 3
        for row in 0 ..< height {
            raw.append(0)  // filter type 0 (None)
            raw.append(contentsOf: pixels[row * rowBytes ..< (row + 1) * rowBytes])
        }

        var header: [UInt8] = []
        header.appendU32BE(UInt32(truncatingIfNeeded: width))
        header.appendU32BE(UInt32(truncatingIfNeeded: height))
        header.append(contentsOf: [8, 2, 0, 0, 0])  // 8 bit, colour type 2 (RGB), deflate, filter 0, no interlace

        var png = signature
        png.append(contentsOf: chunk("IHDR", header))
        png.append(contentsOf: chunk("IDAT", zlibStored(raw)))
        png.append(contentsOf: chunk("IEND", []))
        return png
    }

    /// Deterministic test image: a red/green gradient with concentric rings in the blue channel.
    public static func testImage(size: Int = 64) -> [UInt8] {
        let side = max(2, min(size, 1024))
        var pixels: [UInt8] = []
        pixels.reserveCapacity(side * side * 3)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let dx = x * 2 - (side - 1)
                let dy = y * 2 - (side - 1)
                let distanceSquared = dx * dx + dy * dy
                pixels.append(UInt8(truncatingIfNeeded: x * 255 / (side - 1)))
                pixels.append(UInt8(truncatingIfNeeded: y * 255 / (side - 1)))
                pixels.append(((distanceSquared / 64) % 2 == 0) ? 220 : 40)
            }
        }
        return encodeRGB8(width: side, height: side, pixels: pixels)
    }

    /// zlib stream: 0x78 0x01 header, stored deflate blocks of at most 65535 bytes, Adler-32 trailer.
    static func zlibStored(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        if raw.isEmpty {
            out.append(contentsOf: [0x01, 0x00, 0x00, 0xFF, 0xFF])
        }
        var offset = 0
        while offset < raw.count {
            let count = min(65535, raw.count - offset)
            let isFinal = offset + count == raw.count
            out.append(isFinal ? 1 : 0)  // BFINAL, BTYPE = 00 (stored)
            out.appendU16LE(UInt16(truncatingIfNeeded: count))
            out.appendU16LE(~UInt16(truncatingIfNeeded: count))
            out.append(contentsOf: raw[offset ..< offset + count])
            offset += count
        }
        out.appendU32BE(Checksums.adler32(raw))
        return out
    }

    private static func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        var typeAndData: [UInt8] = Array(type.utf8)
        typeAndData.append(contentsOf: data)
        var out: [UInt8] = []
        out.appendU32BE(UInt32(truncatingIfNeeded: data.count))
        out.append(contentsOf: typeAndData)
        out.appendU32BE(Checksums.crc32(typeAndData))
        return out
    }
}

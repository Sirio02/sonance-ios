import SonanceCore
import SonanceFixtures
import XCTest

final class ChecksumTests: XCTestCase {
    private let check = asciiBytes("123456789")

    func testCRC8() {
        XCTAssertEqual(Checksums.crc8(check), 0xF4)
        XCTAssertEqual(Checksums.crc8([]), 0)
    }

    func testCRC16() {
        XCTAssertEqual(Checksums.crc16(check), 0xFEE8)
        XCTAssertEqual(Checksums.crc16([]), 0)
    }

    func testCRC32() {
        XCTAssertEqual(Checksums.crc32(check), 0xCBF4_3926)
        XCTAssertEqual(Checksums.crc32([]), 0)
    }

    func testAdler32() {
        XCTAssertEqual(Checksums.adler32(asciiBytes("Wikipedia")), 0x11E6_0398)
        XCTAssertEqual(Checksums.adler32([]), 1)
    }
}

final class PNGWriterTests: XCTestCase {
    private struct Chunk {
        var type: String
        var data: [UInt8]
        var crcOK: Bool
    }

    private func chunks(of png: [UInt8]) -> [Chunk]? {
        guard png.count >= 8, Array(png[0 ..< 8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] else {
            return nil
        }
        var result: [Chunk] = []
        var reader = ByteReader(png, range: 8 ..< png.count)
        while !reader.isAtEnd {
            guard let length = reader.readU32BE(), let body = reader.readBytes(Int(length) + 4),
                let crc = reader.readU32BE()
            else { return nil }
            let type = String(decoding: body[0 ..< 4], as: UTF8.self)
            let data = Array(body[4...])
            result.append(Chunk(type: type, data: data, crcOK: Checksums.crc32(body) == crc))
        }
        return result
    }

    func testStructureAndChecksums() throws {
        let png = PNGWriter.testImage(size: 64)
        let list = try XCTUnwrap(chunks(of: png))
        XCTAssertEqual(list.map { $0.type }, ["IHDR", "IDAT", "IEND"])
        for chunk in list { XCTAssertTrue(chunk.crcOK, chunk.type) }

        let header = list[0].data
        XCTAssertEqual(header.count, 13)
        var reader = ByteReader(header)
        XCTAssertEqual(reader.readU32BE(), 64)
        XCTAssertEqual(reader.readU32BE(), 64)
        XCTAssertEqual(Array(header[8...]), [8, 2, 0, 0, 0])
    }

    func testZlibStoredBlocksReproduceTheRows() throws {
        let width = 5
        let height = 3
        var pixels: [UInt8] = []
        for index in 0 ..< width * height * 3 { pixels.append(UInt8(truncatingIfNeeded: index * 7)) }
        let png = PNGWriter.encodeRGB8(width: width, height: height, pixels: pixels)
        let idat = try XCTUnwrap(chunks(of: png)?.first(where: { $0.type == "IDAT" })).data

        XCTAssertEqual(Array(idat[0 ..< 2]), [0x78, 0x01])
        XCTAssertEqual((Int(idat[0]) * 256 + Int(idat[1])) % 31, 0, "zlib header check bits")
        // One stored block: BFINAL = 1, LEN, NLEN, data, Adler-32.
        XCTAssertEqual(idat[2], 1)
        var reader = ByteReader(idat, range: 3 ..< idat.count)
        let length = try XCTUnwrap(reader.readU16LE())
        let inverse = try XCTUnwrap(reader.readU16LE())
        XCTAssertEqual(length, ~inverse)
        let raw = try XCTUnwrap(reader.readBytes(Int(length)))
        XCTAssertEqual(raw.count, height * (1 + width * 3))
        XCTAssertEqual(try XCTUnwrap(reader.readU32BE()), Checksums.adler32(raw))
        XCTAssertTrue(reader.isAtEnd)
        for row in 0 ..< height {
            let start = row * (1 + width * 3)
            XCTAssertEqual(raw[start], 0, "filter type 0")
            XCTAssertEqual(Array(raw[start + 1 ..< start + 1 + width * 3]), Array(pixels[row * width * 3 ..< (row + 1) * width * 3]))
        }
    }

    func testLargeImageUsesSeveralStoredBlocks() throws {
        // 200 x 200 x 3 + 200 = 120200 bytes: two blocks.
        let png = PNGWriter.testImage(size: 200)
        let idat = try XCTUnwrap(chunks(of: png)?.first(where: { $0.type == "IDAT" })).data
        XCTAssertEqual(idat[2], 0, "first block is not final")
        var reader = ByteReader(idat, range: 3 ..< idat.count)
        XCTAssertEqual(reader.readU16LE(), 65535)
    }

    func testInvalidArgumentsGiveNoImage() {
        XCTAssertTrue(PNGWriter.encodeRGB8(width: 0, height: 1, pixels: []).isEmpty)
        XCTAssertTrue(PNGWriter.encodeRGB8(width: 2, height: 2, pixels: [1, 2, 3]).isEmpty)
    }

    func testTestImageIsDeterministic() {
        XCTAssertEqual(PNGWriter.testImage(), PNGWriter.testImage())
        XCTAssertNotEqual(PNGWriter.testImage(size: 64), PNGWriter.testImage(size: 32))
    }
}

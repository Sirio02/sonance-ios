import SonanceCore
import XCTest

/// The vectors of docs/design/tv-link.md, which the television's app checks too.
final class TVLinkTests: XCTestCase {
    private struct Vector {
        let name: String
        let message: TVLinkMessage
        let hex: String
    }

    private let vectors: [Vector] = [
        Vector(
            name: "hello", message: .hello(version: 1, sampleRate: 48_000, channels: 2, format: 1),
            hex: "534e010008000000010080bb00000201"),
        Vector(
            name: "welcome", message: .welcome(version: 1, androidLevel: 25, bufferMilliseconds: 150, model: "AFTMM"),
            hex: "534e02000d00000001001900960000004146544d4d"),
        Vector(
            name: "audio", message: .audio(firstFrame: 96_000, samples: [0, -1, 32_767, -32_768]),
            hex: "534e03001000000000770100000000000000ffffff7f0080"),
        Vector(
            name: "state", message: .state(frame: 96_000, angle: 123.5, turn: 200, isPlaying: true),
            hex: "534e04001400000000770100000000000000f7420000484301000000"),
        Vector(
            name: "ping", message: .ping(id: 7, phoneClock: 1_234_567_890_123),
            hex: "534e06000c00000007000000cb04fb711f010000"),
        Vector(
            name: "pong", message: .pong(id: 7, phoneClock: 1_234_567_890_123, televisionClock: 987_654_321_000),
            hex: "534e07001400000007000000cb04fb711f01000068f3c8f4e5000000"),
        Vector(
            name: "stats",
            message: .stats(
                TVLinkStats(
                    clock: 987_654_321_000, playedFrame: 91_200, bufferedFrames: 7_200, underruns: 0, droppedFrames: 48,
                    insertedFrames: 96, drawnPerSecondTimes10: 598)),
            hex: "534e08002400000068f3c8f4e50000004064010000000000201c000000000000300000006000000056020000"),
        Vector(name: "key", message: .key(.next), hex: "534e09000100000002"),
    ]

    private func bytes(_ hex: String) -> [UInt8] {
        let digits: [Character] = Array(hex)
        return stride(from: 0, to: digits.count - 1, by: 2).map { (index: Int) -> UInt8 in
            UInt8(String(digits[index ... index + 1]), radix: 16) ?? 0
        }
    }

    private func messages(_ decoder: inout TVLinkDecoder) throws -> [TVLinkMessage] {
        var found: [TVLinkMessage] = []
        while let message: TVLinkMessage = try decoder.next() { found.append(message) }
        return found
    }

    func testVectorsToBytes() {
        for vector: Vector in vectors {
            XCTAssertEqual(TVLinkCodec.encode(vector.message), bytes(vector.hex), vector.name)
        }
    }

    func testVectorsFromBytes() throws {
        for vector: Vector in vectors {
            var decoder: TVLinkDecoder = TVLinkDecoder()
            decoder.append(bytes(vector.hex))
            XCTAssertEqual(try messages(&decoder), [vector.message], vector.name)
        }
    }

    func testByteByByte() throws {
        var decoder: TVLinkDecoder = TVLinkDecoder()
        var found: [TVLinkMessage] = []
        for byte: UInt8 in vectors.flatMap({ (vector: Vector) -> [UInt8] in bytes(vector.hex) }) {
            decoder.append([byte])
            found += try messages(&decoder)
        }
        XCTAssertEqual(found, vectors.map { (vector: Vector) -> TVLinkMessage in vector.message })
    }

    func testAllTogetherAndASplitInTheMiddle() throws {
        let all: [UInt8] = vectors.flatMap { (vector: Vector) -> [UInt8] in bytes(vector.hex) }
        let expected: [TVLinkMessage] = vectors.map { (vector: Vector) -> TVLinkMessage in vector.message }
        var whole: TVLinkDecoder = TVLinkDecoder()
        whole.append(all)
        XCTAssertEqual(try messages(&whole), expected)
        var split: TVLinkDecoder = TVLinkDecoder()
        split.append(all[..<50])
        var found: [TVLinkMessage] = try messages(&split)
        split.append(all[50...])
        found += try messages(&split)
        XCTAssertEqual(found, expected)
    }

    func testArtAndAStillRecord() throws {
        let art: TVLinkMessage = .art([0x89, 0x50, 0x4E, 0x47])
        let still: TVLinkMessage = .state(frame: 0, angle: 0, turn: 0, isPlaying: false)
        XCTAssertEqual(TVLinkCodec.encode(art), bytes("534e05000400000089504e47"))
        var decoder: TVLinkDecoder = TVLinkDecoder()
        decoder.append(TVLinkCodec.encode(art) + TVLinkCodec.encode(still))
        XCTAssertEqual(try messages(&decoder), [art, still])
    }

    func testUnknownPlayedFrameIsAllOnes() throws {
        let stats: TVLinkMessage = .stats(
            TVLinkStats(
                clock: 1, playedFrame: nil, bufferedFrames: 2, underruns: 3, droppedFrames: 4, insertedFrames: 5,
                drawnPerSecondTimes10: 6))
        let encoded: [UInt8] = TVLinkCodec.encode(stats)
        XCTAssertEqual(Array(encoded[16 ..< 24]), [UInt8](repeating: 0xFF, count: 8))
        var decoder: TVLinkDecoder = TVLinkDecoder()
        decoder.append(encoded)
        XCTAssertEqual(try messages(&decoder), [stats])
    }

    func testWrongMagic() {
        for start: [UInt8] in [[0x54], [0x53, 0x4F]] {
            var decoder: TVLinkDecoder = TVLinkDecoder()
            decoder.append(start)
            XCTAssertThrowsError(try decoder.next()) { (error: any Error) in
                XCTAssertEqual(error as? TVLinkError, .badMagic)
            }
        }
    }

    func testTooLong() throws {
        var decoder: TVLinkDecoder = TVLinkDecoder()
        decoder.append(bytes("534e050001004000"))  // 4 194 305
        XCTAssertThrowsError(try decoder.next()) { (error: any Error) in
            XCTAssertEqual(error as? TVLinkError, .tooLong)
        }
        var atTheLimit: TVLinkDecoder = TVLinkDecoder()
        atTheLimit.append(bytes("534e050000004000"))
        XCTAssertNil(try atTheLimit.next(), "waits for the payload")
    }

    func testUnknownTypeIsSkipped() throws {
        let unknown: [UInt8] = bytes("534e630003000000") + [0x53, 0x4E, 0x01]
        let key: [UInt8] = TVLinkCodec.encode(.key(.previous))
        var whole: TVLinkDecoder = TVLinkDecoder()
        whole.append(unknown + key)
        XCTAssertEqual(try messages(&whole), [.key(.previous)])
        var split: TVLinkDecoder = TVLinkDecoder()
        var found: [TVLinkMessage] = []
        for byte: UInt8 in unknown + key {
            split.append([byte])
            found += try messages(&split)
        }
        XCTAssertEqual(found, [.key(.previous)])
    }

    func testUnknownKeyIsSkipped() throws {
        var decoder: TVLinkDecoder = TVLinkDecoder()
        decoder.append(bytes("534e0900010000002a") + TVLinkCodec.encode(.key(.playPause)))
        XCTAssertEqual(try messages(&decoder), [.key(.playPause)])
    }

    func testMalformed() {
        for (type, hex) in [(UInt8(7), "534e070002000000ffff"), (UInt8(3), "534e03000a0000000000000000000000ffff")] {
            var decoder: TVLinkDecoder = TVLinkDecoder()
            decoder.append(bytes(hex))
            XCTAssertThrowsError(try decoder.next()) { (error: any Error) in
                XCTAssertEqual(error as? TVLinkError, .malformed(type: type))
            }
        }
    }
}

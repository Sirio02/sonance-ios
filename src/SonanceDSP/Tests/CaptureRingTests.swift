import SonanceDSP
import XCTest

/// The ring that takes the finished sound off the render thread (ADR 0070). A test sample is a number of 32768ths, so that
/// it comes back as that number.
final class CaptureRingTests: XCTestCase {
    /// The sample of a frame, on the left; the right one is its opposite.
    private static func level(_ frame: Int) -> Int { frame % 20_000 }

    /// Writes frames `first ..< first + count` and returns what is left in the source buffers.
    @discardableResult
    private func write(
        _ ring: CaptureRing, first: Int, count: Int, hostTime: UInt64 = 0
    ) -> (left: [Float], right: [Float]) {
        var left: [Float] = (first..<(first + count)).map { (n: Int) -> Float in Float(Self.level(n)) / 32_768 }
        var right: [Float] = left.map { (x: Float) -> Float in -x }
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                ring.capture(left: l.baseAddress!, right: r.baseAddress!, frameCount: count, hostTime: hostTime)
            }
        }
        return (left, right)
    }

    private func read(_ reader: CaptureReader, _ capacity: Int) -> (chunk: CaptureChunk, samples: [Int16]) {
        var samples = [Int16](repeating: 0, count: 2 * max(capacity, 1))
        let chunk: CaptureChunk = samples.withUnsafeMutableBufferPointer { buffer -> CaptureChunk in
            reader.read(into: buffer.baseAddress!, capacityFrames: capacity)
        }
        return (chunk, Array(samples[0..<(2 * chunk.frames)]))
    }

    /// Frames `first ..< first + count` as they must come out.
    private func expected(_ first: Int, _ count: Int) -> [Int16] {
        (first..<(first + count)).flatMap { (n: Int) -> [Int16] in [Int16(Self.level(n)), Int16(-Self.level(n))] }
    }

    func testOffCopiesNothingAndLeavesTheSamples() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 64)
        let reader = CaptureReader(ring: ring)
        let source = write(ring, first: 1, count: 8, hostTime: 5)
        XCTAssertEqual(source.left[0], 1.0 / 32_768)
        XCTAssertEqual(read(reader, 64).chunk.frames, 0)
        XCTAssertNil(reader.anchor)
        XCTAssertEqual(reader.lastChunkFrames, 0)
    }

    func testSilencingHappensAfterTheCopy() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 64)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: true)
        let silenced = write(ring, first: 1, count: 8)
        XCTAssertEqual(silenced.left, [Float](repeating: 0, count: 8))
        XCTAssertEqual(silenced.right, [Float](repeating: 0, count: 8))
        XCTAssertEqual(read(reader, 64).samples, expected(1, 8))

        ring.start(silencing: false)
        let heard = write(ring, first: 9, count: 8)
        XCTAssertEqual(heard.left[0], 9.0 / 32_768)
        XCTAssertEqual(read(reader, 64).samples, expected(9, 8))

        ring.stop()
        write(ring, first: 17, count: 8)
        XCTAssertEqual(read(reader, 64).chunk.frames, 0)
    }

    func testFramesAreContinuousAcrossManyWraps() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 100)
        XCTAssertEqual(ring.capacity, 128)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        var written = 0
        var next = 0
        for round in 0..<500 {
            let count: Int = 1 + (round * 7) % 61
            write(ring, first: written, count: count)
            written += count
            XCTAssertEqual(reader.lastChunkFrames, count)
            // Reads shorter and longer than the writes, so that both ends of the ring are crossed in every way.
            while true {
                let got = read(reader, 1 + round % 50)
                if got.chunk.frames == 0 { break }
                XCTAssertEqual(got.chunk.firstFrame, UInt64(next))
                XCTAssertEqual(got.samples, expected(next, got.chunk.frames))
                next += got.chunk.frames
            }
            XCTAssertEqual(next, written)
        }
        XCTAssertEqual(reader.lostFrames, 0)
    }

    func testALateReaderLosesTheOldestFramesAndCountsThem() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 128)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        for block in 0..<5 { write(ring, first: block * 50, count: 50) }  // 250 frames in a ring of 128
        let got = read(reader, 1_000)
        XCTAssertEqual(got.chunk, CaptureChunk(firstFrame: 122, frames: 128))
        XCTAssertEqual(got.samples, expected(122, 128))
        XCTAssertEqual(reader.lostFrames, 122)

        write(ring, first: 250, count: 10)
        XCTAssertEqual(read(reader, 1_000).chunk, CaptureChunk(firstFrame: 250, frames: 10))
        XCTAssertEqual(reader.lostFrames, 122)
    }

    func testABlockLongerThanTheRingLeavesItsEnd() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 16)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        write(ring, first: 0, count: 5)
        write(ring, first: 5, count: 40)
        let got = read(reader, 100)
        XCTAssertEqual(got.chunk, CaptureChunk(firstFrame: 29, frames: 16))
        XCTAssertEqual(got.samples, expected(29, 16))
    }

    func testARestartIsTakenUpByAReadWithoutFrames() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 128)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        write(ring, first: 0, count: 30, hostTime: 1_000)
        XCTAssertEqual(read(reader, 20).chunk, CaptureChunk(firstFrame: 0, frames: 20))

        ring.restart(sampleRate: 44_100)
        XCTAssertNil(reader.anchor, "the old stream's anchor is not one of the new stream")
        write(ring, first: 500, count: 12, hostTime: 2_000)
        XCTAssertEqual(reader.generation, 0)
        XCTAssertEqual(reader.sampleRate, 48_000)
        XCTAssertNil(reader.anchor, "nothing of a stream that was not taken up yet")

        XCTAssertEqual(read(reader, 100).chunk.frames, 0)
        XCTAssertEqual(reader.generation, 1)
        XCTAssertEqual(reader.sampleRate, 44_100)
        XCTAssertEqual(reader.anchor, CaptureAnchor(frame: 0, hostTime: 2_000))
        let got = read(reader, 100)
        XCTAssertEqual(got.chunk, CaptureChunk(firstFrame: 0, frames: 12))
        XCTAssertEqual(got.samples, expected(500, 12))
        XCTAssertEqual(reader.lostFrames, 0)
    }

    func testAReaderMadeLaterStartsAtItsOwnStream() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 128)
        let first = CaptureReader(ring: ring)
        ring.start(silencing: false)
        write(ring, first: 0, count: 30)
        ring.stop()
        first.end()
        ring.restart(sampleRate: 48_000)
        let second = CaptureReader(ring: ring)
        ring.start(silencing: false)
        write(ring, first: 30, count: 10, hostTime: 7)
        XCTAssertEqual(second.generation, 0)
        XCTAssertEqual(read(second, 100).chunk, CaptureChunk(firstFrame: 0, frames: 10))
        XCTAssertEqual(second.anchor, CaptureAnchor(frame: 0, hostTime: 7))
        XCTAssertEqual(read(first, 100).chunk.frames, 0)
        XCTAssertNil(first.anchor)
    }

    func testTheAnchorIsThatOfTheNewestBlockWithATime() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 128)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        write(ring, first: 0, count: 10)
        XCTAssertNil(reader.anchor)
        write(ring, first: 10, count: 10, hostTime: 100)
        XCTAssertEqual(reader.anchor, CaptureAnchor(frame: 10, hostTime: 100))
        write(ring, first: 20, count: 10)
        XCTAssertEqual(reader.anchor, CaptureAnchor(frame: 10, hostTime: 100))
        write(ring, first: 30, count: 10, hostTime: 120)
        XCTAssertEqual(reader.anchor, CaptureAnchor(frame: 30, hostTime: 120))
    }

    func testSamplesAreClampedAndRounded() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 16)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        var left: [Float] = [1, -1, 1.5, -1.5, .infinity, .nan, 1.4 / 32_768, -1.6 / 32_768]
        let count: Int = left.count
        left.withUnsafeMutableBufferPointer { buffer in
            ring.capture(left: buffer.baseAddress!, right: nil, frameCount: count, hostTime: 0)
        }
        let samples: [Int16] = read(reader, 16).samples
        let wanted: [Int16] = [32_767, -32_768, 32_767, -32_768, 32_767, 0, 1, -2]
        for (frame, value) in wanted.enumerated() {
            XCTAssertEqual(samples[2 * frame], value, "left \(frame)")
            XCTAssertEqual(samples[2 * frame + 1], value, "a single channel is on both sides, \(frame)")
        }
    }

    func testTheGainIsReachedWithoutAStep() {
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 4_096)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        var left = [Float](repeating: 0.5, count: 2_000)
        reader.setGain(0)
        left.withUnsafeMutableBufferPointer { buffer in
            ring.capture(left: buffer.baseAddress!, right: nil, frameCount: 2_000, hostTime: 0)
        }
        let samples: [Int16] = read(reader, 2_000).samples
        var previous = 16_384
        for frame in 0..<2_000 {
            let value = Int(samples[2 * frame])
            XCTAssertLessThanOrEqual(value, previous)
            XCTAssertLessThan(previous - value, 20, "frame \(frame)")
            previous = value
        }
        XCTAssertEqual(samples[2 * 1_000], 0)
    }

    /// A writer that never waits against a reader that checks every frame: what comes out is always what was written at
    /// that place, and every frame is either read or counted as lost.
    func testWriterAndReaderAtTheSameTime() async {
        let total = 2_000_000
        let block = 480
        let ring = CaptureRing(sampleRate: 48_000, minimumCapacity: 2_048)
        let reader = CaptureReader(ring: ring)
        ring.start(silencing: false)
        let writer: Task<Void, Never> = Task.detached {
            let left = UnsafeMutablePointer<Float>.allocate(capacity: block)
            defer { left.deallocate() }
            var first = 0
            while first < total {
                let count: Int = min(block, total - first)
                for n in 0..<count { left[n] = Float((first + n) % 20_000) / 32_768 }
                ring.capture(left: left, right: nil, frameCount: count, hostTime: UInt64(first) * 3 + 1)
                first += count
            }
        }

        var samples = [Int16](repeating: 0, count: 2 * 1_024)
        var next: UInt64 = 0
        var taken: UInt64 = 0
        var wrong = 0
        let deadline: ContinuousClock.Instant = ContinuousClock.now + .seconds(60)
        while next < UInt64(total) && ContinuousClock.now < deadline {
            let chunk: CaptureChunk = samples.withUnsafeMutableBufferPointer { buffer -> CaptureChunk in
                reader.read(into: buffer.baseAddress!, capacityFrames: 1_024)
            }
            if let anchor: CaptureAnchor = reader.anchor, anchor.hostTime != anchor.frame * 3 + 1 { wrong += 1 }
            if chunk.frames == 0 {
                await Task.yield()
                continue
            }
            if chunk.firstFrame < next { wrong += 1 }
            for n in 0..<chunk.frames {
                let value = Int16((Int(chunk.firstFrame) + n) % 20_000)
                if samples[2 * n] != value || samples[2 * n + 1] != value { wrong += 1 }
            }
            taken += UInt64(chunk.frames)
            next = chunk.firstFrame + UInt64(chunk.frames)
        }
        await writer.value
        XCTAssertEqual(wrong, 0)
        XCTAssertEqual(next, UInt64(total))
        XCTAssertEqual(taken + reader.lostFrames, UInt64(total))
    }
}

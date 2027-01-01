// The finished sound, on its way out of the render thread (ADR 0070): a preallocated ring that the audio thread writes
// and never waits for, and the reader that turns its floats into 16-bit samples on another thread. No Foundation: of the C
// library only `memcpy` and `memset`.

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif
import Synchronization

/// A frame of a stream and the host time at which it reaches the output.
public struct CaptureAnchor: Sendable, Equatable {
    public var frame: UInt64
    public var hostTime: UInt64

    public init(frame: UInt64, hostTime: UInt64) {
        self.frame = frame
        self.hostTime = hostTime
    }
}

/// What one read gave: `frames` frames, the first of which is frame `firstFrame` of the stream.
public struct CaptureChunk: Sendable, Equatable {
    public var firstFrame: UInt64
    public var frames: Int

    public init(firstFrame: UInt64, frames: Int) {
        self.firstFrame = firstFrame
        self.frames = frames
    }
}

/// One stretch of sound at one sample rate, counted from its own frame 0.
struct CaptureStream {
    /// Grows by 1 at every restart.
    var epoch: UInt64
    /// Frame of the ring that is frame 0 of the stream.
    var base: UInt64
    var sampleRate: Double
}

/// Single writer (the render thread, or the thread of a tap), one reader thread per `CaptureReader`.
///
/// The writer never looks at the readers: it overwrites the oldest frames, and a reader that was late finds out by
/// itself. Inside the ring the frames are counted without ever starting again; a stream is a number of that count
/// (`base`), so a restart touches neither the samples nor the writer.
///
/// - The writer stores `claimed` (the end of what it is about to overwrite), then the samples, then `written`. A reader
///   copies, then looks at `claimed`: a frame more than one `capacity` behind it may have changed under the copy, and is
///   dropped and counted as lost. The two fences are the usual ones of a sequence lock.
/// - `restart` is called by the thread that owns the writer's life, with no write in progress. A last write of an earlier
///   capture may still be ending then: its frames are sound like any other, and the new stream simply begins with them.
public final class CaptureRing: @unchecked Sendable {
    /// Frames the ring holds.
    public let capacity: Int
    let mask: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>

    /// 0 = off, 1 = copy, 2 = copy and silence the source.
    private let mode = Atomic<UInt8>(0)
    let claimed = Atomic<UInt64>(0)
    let written = Atomic<UInt64>(0)
    private let newestChunk = Atomic<Int>(0)

    // Anchor of the newest write, sequence-checked like `PlatterStateMailbox` (0 = none yet).
    private let anchorSequence = Atomic<UInt64>(0)
    private let anchorFrame = Atomic<UInt64>(0)
    private let anchorTime = Atomic<UInt64>(0)

    // The current stream, sequence-checked too; its epoch is half the sequence.
    private let streamSequence = Atomic<UInt64>(2)
    private let streamBase = Atomic<UInt64>(0)
    private let streamRate: Atomic<UInt64>

    /// - Parameter minimumCapacity: rounded up to a power of two, between 16 and 1 048 576 frames. The default is 1.37 s at
    ///   48 kHz. The memory is only reserved here: it costs nothing until the first write.
    public init(sampleRate: Double, minimumCapacity: Int = 65_536) {
        var size = 16
        while size < minimumCapacity && size < 1_048_576 { size *= 2 }
        capacity = size
        mask = size - 1
        // Not filled: no reader looks at a frame before it was written.
        left = UnsafeMutablePointer<Float>.allocate(capacity: size)
        right = UnsafeMutablePointer<Float>.allocate(capacity: size)
        streamRate = Atomic<UInt64>(sampleRate.bitPattern)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    // MARK: Owner (main thread; the tap's own thread for a tap)

    /// From now on every block is copied; `silencing`: and its samples are then set to 0.
    public func start(silencing: Bool) { mode.store(silencing ? 2 : 1, ordering: .releasing) }

    public func stop() { mode.store(0, ordering: .releasing) }

    /// A new stream begins with the next frame written. No write may be in progress (see the type's comment).
    public func restart(sampleRate: Double) {
        let current: UInt64 = streamSequence.load(ordering: .relaxed)
        streamSequence.store(current &+ 1, ordering: .sequentiallyConsistent)  // odd: being changed
        streamBase.store(written.load(ordering: .sequentiallyConsistent), ordering: .sequentiallyConsistent)
        streamRate.store(sampleRate.bitPattern, ordering: .sequentiallyConsistent)
        newestChunk.store(0, ordering: .relaxed)
        streamSequence.store(current &+ 2, ordering: .sequentiallyConsistent)
    }

    // MARK: Writer

    /// Copies a finished block into the ring and, if asked to, silences it. Off: one atomic load, nothing is touched.
    /// - Parameter hostTime: when its first frame reaches the output; 0 = not known, and then there is no new anchor.
    public func capture(
        left source: UnsafeMutablePointer<Float>, right other: UnsafeMutablePointer<Float>?, frameCount: Int,
        hostTime: UInt64
    ) {
        // REAL-TIME: atomic loads and stores and bounded copies into memory allocated once; never waits.
        let mode: UInt8 = self.mode.load(ordering: .acquiring)
        if mode == 0 || frameCount <= 0 { return }
        var second: UnsafeMutablePointer<Float> = source
        if let other { second = other }

        let start: UInt64 = written.load(ordering: .relaxed)  // ours: nobody else stores it
        let end: UInt64 = start &+ UInt64(truncatingIfNeeded: frameCount)
        claimed.store(end, ordering: .relaxed)
        atomicMemoryFence(ordering: .releasing)  // `claimed` is seen before any sample below

        // A block longer than the ring (never, in practice) leaves its last frames.
        let skipped: Int = frameCount > capacity ? frameCount - capacity : 0
        let count: Int = frameCount - skipped
        let index: Int = (Int(truncatingIfNeeded: start) &+ skipped) & mask
        let room: Int = capacity - index
        let head: Int = count < room ? count : room
        let sampleSize: Int = MemoryLayout<Float>.size
        memcpy(left + index, source + skipped, head * sampleSize)
        memcpy(right + index, second + skipped, head * sampleSize)
        if count > head {
            memcpy(left, source + skipped + head, (count - head) * sampleSize)
            memcpy(right, second + skipped + head, (count - head) * sampleSize)
        }

        if hostTime != 0 {
            let sequence: UInt64 = anchorSequence.load(ordering: .relaxed)
            anchorSequence.store(sequence &+ 1, ordering: .sequentiallyConsistent)  // odd: being changed
            anchorFrame.store(start, ordering: .sequentiallyConsistent)
            anchorTime.store(hostTime, ordering: .sequentiallyConsistent)
            anchorSequence.store(sequence &+ 2, ordering: .sequentiallyConsistent)
        }
        newestChunk.store(frameCount, ordering: .relaxed)
        written.store(end, ordering: .releasing)

        if mode == 2 {
            memset(source, 0, frameCount * sampleSize)
            memset(second, 0, frameCount * sampleSize)
        }
    }

    // MARK: Readers (any thread but the writer)

    /// Frames of the newest block of the current stream; 0 before the first.
    public var lastChunkFrames: Int { newestChunk.load(ordering: .relaxed) }

    /// The current stream; nil if it was being changed all the while.
    func stream() -> CaptureStream? {
        var attempt = 0
        while attempt < 16 {
            let before: UInt64 = streamSequence.load(ordering: .sequentiallyConsistent)
            let base: UInt64 = streamBase.load(ordering: .sequentiallyConsistent)
            let rate: UInt64 = streamRate.load(ordering: .sequentiallyConsistent)
            let after: UInt64 = streamSequence.load(ordering: .sequentiallyConsistent)
            if before == after && before & 1 == 0 {
                return CaptureStream(epoch: before / 2, base: base, sampleRate: Double(bitPattern: rate))
            }
            attempt += 1
        }
        return nil
    }

    /// The newest anchor, its frame counted as the ring counts; nil before the first one.
    func newestAnchor() -> CaptureAnchor? {
        var attempt = 0
        while attempt < 16 {
            let before: UInt64 = anchorSequence.load(ordering: .sequentiallyConsistent)
            let frame: UInt64 = anchorFrame.load(ordering: .sequentiallyConsistent)
            let time: UInt64 = anchorTime.load(ordering: .sequentiallyConsistent)
            let after: UInt64 = anchorSequence.load(ordering: .sequentiallyConsistent)
            if before == after && before & 1 == 0 {
                return before == 0 ? nil : CaptureAnchor(frame: frame, hostTime: time)
            }
            attempt += 1
        }
        return nil
    }
}

/// Reads a `CaptureRing` from the stream that is current when it is made. `read` belongs to one thread; everything else may
/// be asked from any. Never on the audio thread, never waits for it.
///
/// A new stream is taken up by `read`, by a call that returns no frames: `generation` and `sampleRate` change there and
/// nowhere else, so what they say always fits the frames of the next `read`. What was left of the old stream is dropped.
public final class CaptureReader: @unchecked Sendable {
    private let ring: CaptureRing
    private let firstEpoch: UInt64
    private let epoch: Atomic<UInt64>
    private let rateBits: Atomic<UInt64>
    private let lost = Atomic<UInt64>(0)
    private let ended = Atomic<Bool>(false)
    private let wantedGain: Atomic<UInt32>

    // The reading thread only.
    private var stream: CaptureStream
    /// Next frame to read, as the ring counts.
    private var position: UInt64
    private var gain: Float
    /// From silence to full in 960 frames (20 ms at 48 kHz).
    private let gainStep: Float = 1.0 / 960

    /// - Parameter gain: of the samples read; see `setGain`.
    public init(ring: CaptureRing, gain: Float = 1) {
        self.ring = ring
        self.gain = gain
        let current: CaptureStream = ring.stream() ?? CaptureStream(epoch: 0, base: 0, sampleRate: 0)
        stream = current
        position = current.base
        firstEpoch = current.epoch
        epoch = Atomic<UInt64>(current.epoch)
        rateBits = Atomic<UInt64>(current.sampleRate.bitPattern)
        wantedGain = Atomic<UInt32>(gain.bitPattern)
    }

    // MARK: Any thread

    public var sampleRate: Double { Double(bitPattern: rateBits.load(ordering: .acquiring)) }

    /// Restarts of the stream since this reader was made.
    public var generation: UInt32 {
        UInt32(truncatingIfNeeded: epoch.load(ordering: .acquiring) &- firstEpoch)
    }

    /// Frames overwritten before they were read, all streams together.
    public var lostFrames: UInt64 { lost.load(ordering: .relaxed) }

    public var lastChunkFrames: Int { ring.lastChunkFrames }

    /// Of the stream `generation` names; nil before its first block with a known time.
    public var anchor: CaptureAnchor? {
        guard !ended.load(ordering: .acquiring) else { return nil }
        // The anchor first: if the stream is still the same afterwards, the anchor is not from a newer one.
        guard let newest: CaptureAnchor = ring.newestAnchor(), let current: CaptureStream = ring.stream(),
            current.epoch == epoch.load(ordering: .acquiring), newest.frame >= current.base
        else { return nil }
        return CaptureAnchor(frame: newest.frame - current.base, hostTime: newest.hostTime)
    }

    /// Volume of the samples read, reached over 20 ms. At 1 they are what was written.
    public func setGain(_ value: Float) { wantedGain.store(value.bitPattern, ordering: .relaxed) }

    /// From now on `read` gives nothing.
    public func end() { ended.store(true, ordering: .releasing) }

    // MARK: The reading thread

    /// Copies up to `capacityFrames` of the oldest frames not read yet, interleaved (L R L R), full scale = 32768, clamped.
    public func read(into samples: UnsafeMutablePointer<Int16>, capacityFrames: Int) -> CaptureChunk {
        let nothing = CaptureChunk(firstFrame: position &- stream.base, frames: 0)
        guard !ended.load(ordering: .acquiring) else { return nothing }
        // `written` before the stream: if the stream is still ours after that, so is every frame below `end`.
        let end: UInt64 = ring.written.load(ordering: .acquiring)
        guard let current: CaptureStream = ring.stream() else { return nothing }
        if current.epoch != stream.epoch {
            stream = current
            position = current.base
            rateBits.store(current.sampleRate.bitPattern, ordering: .releasing)
            epoch.store(current.epoch, ordering: .releasing)
            return CaptureChunk(firstFrame: 0, frames: 0)
        }
        guard capacityFrames > 0, end > position else { return nothing }

        skip(to: oldest(behind: end))
        let first: UInt64 = position
        let count: Int = min(Int(end - first), capacityFrames)
        convert(from: first, count: count, into: samples)
        position = first + UInt64(count)

        // What the writer claimed meanwhile may have changed under the copy.
        atomicMemoryFence(ordering: .acquiring)
        let safe: UInt64 = oldest(behind: ring.claimed.load(ordering: .relaxed))
        guard safe > first else { return CaptureChunk(firstFrame: first - stream.base, frames: count) }
        let torn: Int = min(Int(safe - first), count)
        addLost(UInt64(torn))
        let kept: Int = count - torn
        if kept > 0 { samples.update(from: UnsafePointer(samples + 2 * torn), count: 2 * kept) }
        return CaptureChunk(firstFrame: first + UInt64(torn) - stream.base, frames: kept)
    }

    /// First frame the ring still holds when it was written up to `end`.
    private func oldest(behind end: UInt64) -> UInt64 {
        let capacity = UInt64(ring.capacity)
        return end > capacity ? end - capacity : 0
    }

    private func skip(to frame: UInt64) {
        guard frame > position else { return }
        addLost(frame - position)
        position = frame
    }

    private func addLost(_ frames: UInt64) { _ = lost.wrappingAdd(frames, ordering: .relaxed) }

    private func convert(from first: UInt64, count: Int, into samples: UnsafeMutablePointer<Int16>) {
        let wanted = Float(bitPattern: wantedGain.load(ordering: .relaxed))
        let left: UnsafeMutablePointer<Float> = ring.left
        let right: UnsafeMutablePointer<Float> = ring.right
        let mask: Int = ring.mask
        var gain: Float = self.gain
        var index: Int = Int(truncatingIfNeeded: first) & mask
        for frame: Int in 0..<count {
            if gain < wanted {
                gain = min(wanted, gain + gainStep)
            } else if gain > wanted {
                gain = max(wanted, gain - gainStep)
            }
            samples[2 * frame] = Self.sample(left[index] * gain)
            samples[2 * frame + 1] = Self.sample(right[index] * gain)
            index = (index + 1) & mask
        }
        self.gain = gain
    }

    /// 16 bits, rounded: a sample that came from a 16-bit file is that sample again.
    static func sample(_ value: Float) -> Int16 {
        let scaled: Float = value * 32_768
        if scaled >= 32_767 { return 32_767 }
        if scaled <= -32_768 { return -32_768 }
        guard scaled.isFinite else { return 0 }  // not a number
        return Int16(scaled.rounded())
    }
}

// The engine's finished sound, taken out of the app's own output (ADR 0070): `PlaybackEngine.startOutputCapture`.

import AVFoundation
import SonanceDSP
import Synchronization

/// Where the finished sound is taken.
public enum OutputCaptureSource: Sendable {
    /// On the render thread, after the last stage of ours: every callback is readable at once, as long as the IO buffer, at
    /// the rate of the track. The phone's own output can be silenced.
    case renderRing
    /// A tap on the main mixer, on a thread of the system: its buffers are as long as the system likes, at the rate of the
    /// output. The phone stays audible (`PlaybackEngine.startOutputCapture`).
    case mixerTap
}

public struct OutputCaptureChunk: Sendable, Equatable {
    /// Index, in the capture's stream, of the first frame copied.
    public var firstFrame: UInt64
    /// 0 when nothing is new.
    public var frames: Int

    public init(firstFrame: UInt64, frames: Int) {
        self.firstFrame = firstFrame
        self.frames = frames
    }
}

/// A frame of the stream and the mach host time at which it reaches the phone's output: the time the system gave to the
/// render callback or to the tap's buffer. The latency of the hardware after it is not in it (`routeInfo`).
public struct OutputCaptureAnchor: Sendable, Equatable {
    public var frame: UInt64
    public var hostTime: UInt64

    public init(frame: UInt64, hostTime: UInt64) {
        self.frame = frame
        self.hostTime = hostTime
    }
}

/// The sound of the engine as a stream of frames counted from 0. `read` belongs to one thread, never the audio thread, and
/// neither blocks nor waits; the rest may be asked from any thread.
///
/// A pause or a stopped engine is no frames at all: the count goes on where it was, and the next `anchor` tells how long it
/// lasted. When the engine is rebuilt the stream starts again from 0. The change is taken up inside `read`, by a call
/// that returns no frames: `generation`, `sampleRate` and `anchor` change then and not before, so whoever looks at
/// `generation` after every `read` never takes frames of one stream for the other's.
public final class OutputCapture: @unchecked Sendable {
    public let source: OutputCaptureSource
    private let reader: CaptureReader

    init(source: OutputCaptureSource, ring: CaptureRing, volume: Float) {
        self.source = source
        reader = CaptureReader(ring: ring, gain: source == .renderRing ? volume : 1)
    }

    /// Of the current stream.
    public var sampleRate: Double { reader.sampleRate }

    /// 0 at first, +1 each time the stream starts again from frame 0.
    public var generation: UInt32 { reader.generation }

    /// Interleaved stereo (L R L R), at most `capacityFrames` frames. Call it again until it returns no frames. Nothing any
    /// more after `stopOutputCapture`.
    public func read(into samples: UnsafeMutablePointer<Int16>, capacityFrames: Int) -> OutputCaptureChunk {
        let chunk: CaptureChunk = reader.read(into: samples, capacityFrames: capacityFrames)
        return OutputCaptureChunk(firstFrame: chunk.firstFrame, frames: chunk.frames)
    }

    /// Of the newest callback or tap buffer. Nil before the first one of a stream, and where buffers carry no host time
    /// (offline rendering).
    public var anchor: OutputCaptureAnchor? {
        guard let anchor: CaptureAnchor = reader.anchor else { return nil }
        return OutputCaptureAnchor(frame: anchor.frame, hostTime: anchor.hostTime)
    }

    /// Frames overwritten before `read` took them: it was more than about a second late.
    public var lostFrames: UInt64 { reader.lostFrames }

    /// Frames of the newest render callback or tap buffer: how finely the sound arrives.
    public var lastChunkFrames: Int { reader.lastChunkFrames }

    /// The app's slow fades (`PlaybackEngine.outputVolume`) happen in the main mixer, after the ring and before the tap: for
    /// the ring they are applied here, over 20 ms a step.
    func follow(volume: Float) {
        if source == .renderRing { reader.setGain(volume) }
    }

    func end() { reader.end() }
}

/// What a tap on the main mixer writes into. Its block runs on a thread of the system that is not the audio thread, so a
/// lock is allowed here: it keeps a restart asked for by the main thread and a buffer of the tap apart.
final class OutputTap: Sendable {
    let ring: CaptureRing
    private let rate: Mutex<Double>

    init(sampleRate: Double) {
        ring = CaptureRing(sampleRate: sampleRate)
        rate = Mutex<Double>(sampleRate)
        ring.start(silencing: false)
    }

    /// The stream starts again from 0 with the next buffer.
    func restart() {
        rate.withLock { rate in ring.restart(sampleRate: rate) }
    }

    /// The tap's thread.
    func take(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        let frames = Int(buffer.frameLength)
        guard frames > 0, buffer.stride == 1, let channels = buffer.floatChannelData else { return }
        let left: UnsafeMutablePointer<Float> = channels[0]
        let right: UnsafeMutablePointer<Float> = channels[buffer.format.channelCount > 1 ? 1 : 0]
        let hostTime: UInt64 = time.isHostTimeValid ? time.hostTime : 0
        let bufferRate: Double = buffer.format.sampleRate
        rate.withLock { rate in
            if rate != bufferRate {  // the output changed
                rate = bufferRate
                ring.restart(sampleRate: bufferRate)
            }
            ring.capture(left: left, right: right, frameCount: frames, hostTime: hostTime)
        }
    }
}

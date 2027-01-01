// A non-owning view of decoded PCM around the playhead (SPEC 7.3: window of +-30-60 s).
// No Foundation. The caller owns the memory and keeps it alive and unchanged while a view is in use.

/// Decoded, non-interleaved Float32 PCM for a contiguous range of track frames.
///
/// Frames are addressed by their absolute index in the track, so two windows that overlap hold the
/// same samples at the same indices and swapping one for the other is inaudible.
///
/// Frames outside the track (`< 0` or `>= trackFrameCount`) are true silence and read as zero.
/// Frames inside the track but outside the window are missing PCM: the reader fades to silence
/// before reaching them (see `VariableRateReader.edgeGain`).
public struct PCMWindow: @unchecked Sendable {
    /// First channel (left, or mono). `nil` means there is no PCM at all.
    public var channel0: UnsafePointer<Float>?
    /// Second channel (right). `nil` for mono sources.
    public var channel1: UnsafePointer<Float>?
    /// Track frame index of element 0 of the channel buffers.
    public var startFrame: Int
    /// Number of frames in each channel buffer.
    public var frameCount: Int
    /// Total number of frames of the track, or `Int.max` when unknown.
    public var trackFrameCount: Int

    public init(
        channel0: UnsafePointer<Float>?,
        channel1: UnsafePointer<Float>?,
        startFrame: Int,
        frameCount: Int,
        trackFrameCount: Int
    ) {
        self.channel0 = channel0
        self.channel1 = channel1
        self.startFrame = startFrame
        self.frameCount = channel0 == nil ? 0 : max(frameCount, 0)
        self.trackFrameCount = trackFrameCount
    }

    /// A window with no PCM: everything inside the track is missing, the reader outputs silence.
    public static var empty: PCMWindow {
        PCMWindow(channel0: nil, channel1: nil, startFrame: 0, frameCount: 0, trackFrameCount: Int.max)
    }

    /// One past the last frame held by the window.
    public var endFrame: Int { startFrame &+ frameCount }
}

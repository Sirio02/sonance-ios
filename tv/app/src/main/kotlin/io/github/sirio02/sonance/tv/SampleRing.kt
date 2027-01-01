package io.github.sirio02.sonance.tv

/** Stereo 16-bit frames in a ring allocated once. Not synchronized: [SoundQueue] holds the lock. */
class SampleRing(val capacity: Int) {
    private val data = ShortArray(capacity * 2)

    /** Frames ever written and ever taken: positions that only grow. */
    var written = 0L
        private set
    var taken = 0L
        private set

    val fill: Int get() = (written - taken).toInt()
    val free: Int get() = capacity - fill

    fun write(source: ShortArray, fromFrame: Int, frames: Int) {
        require(frames in 0..free)
        val at = (written % capacity).toInt()
        val first = minOf(frames, capacity - at)
        source.copyInto(data, at * 2, fromFrame * 2, (fromFrame + first) * 2)
        source.copyInto(data, 0, (fromFrame + first) * 2, (fromFrame + frames) * 2)
        written += frames
    }

    fun writeSilence(frames: Int) {
        require(frames in 0..free)
        val at = (written % capacity).toInt()
        val first = minOf(frames, capacity - at)
        data.fill(0, at * 2, (at + first) * 2)
        data.fill(0, 0, (frames - first) * 2)
        written += frames
    }

    /** Copies [frames] frames that start [offset] frames after the oldest one, and leaves them in the ring. */
    fun peek(offset: Int, target: ShortArray, frames: Int) {
        require(offset >= 0 && frames >= 0 && offset + frames <= fill)
        val at = ((taken + offset) % capacity).toInt()
        val first = minOf(frames, capacity - at)
        data.copyInto(target, 0, at * 2, (at + first) * 2)
        data.copyInto(target, first * 2, 0, (frames - first) * 2)
    }

    fun skip(frames: Int) {
        require(frames in 0..fill)
        taken += frames
    }
}

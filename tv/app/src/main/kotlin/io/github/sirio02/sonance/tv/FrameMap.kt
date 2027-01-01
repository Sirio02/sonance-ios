package io.github.sirio02.sonance.tv

/**
 * Which frame of the phone's stream lies at a position that only grows (frames put in the ring, or given to the system's
 * track). Runs of frames in a row are one segment: a gap, a drop or a repeat starts a new one. The oldest segments are
 * forgotten. Not synchronized: [SoundQueue] holds the lock.
 */
class FrameMap(private val slots: Int = 512) {
    private val starts = LongArray(slots)
    private val frames = LongArray(slots)
    private var count = 0L // segments ever begun
    private var end = 0L // the position after the last one

    /** [length] positions in a row hold the frames from [frame] on, or nothing of the stream ([Wire.UNKNOWN_FRAME]). */
    fun append(frame: Long, length: Int) {
        if (length <= 0) return
        val goesOn = count > 0 && run {
            val last = slot(count - 1)
            if (frame == Wire.UNKNOWN_FRAME || frames[last] == Wire.UNKNOWN_FRAME) {
                frame == frames[last]
            } else {
                frame == frames[last] + (end - starts[last])
            }
        }
        if (!goesOn) {
            val next = slot(count)
            starts[next] = end
            frames[next] = frame
            count++
        }
        end += length
    }

    fun frameAt(position: Long): Long {
        val segment = find(position)
        if (segment < 0) return Wire.UNKNOWN_FRAME
        val at = slot(segment)
        return if (frames[at] == Wire.UNKNOWN_FRAME) Wire.UNKNOWN_FRAME else frames[at] + (position - starts[at])
    }

    /** How many positions from this one on belong to the same segment; 0 when the position is not known. */
    fun runAt(position: Long): Long {
        val segment = find(position)
        if (segment < 0) return 0
        return (if (segment == count - 1) end else starts[slot(segment + 1)]) - position
    }

    private fun slot(segment: Long): Int = (segment % slots).toInt()

    private fun find(position: Long): Long {
        if (position < 0 || position >= end) return -1
        var segment = count - 1
        val oldest = maxOf(0L, count - slots)
        while (segment >= oldest) {
            if (starts[slot(segment)] <= position) return segment
            segment--
        }
        return -1
    }
}

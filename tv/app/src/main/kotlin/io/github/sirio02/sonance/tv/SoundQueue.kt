package io.github.sirio02.sonance.tv

import kotlin.math.roundToInt

/**
 * The sound between the network and the system's track: one stream, from its `hello` to the next. The network's thread puts
 * messages in, the sound's thread takes blocks out. Takes always succeed: silence fills what is missing, so the track's own
 * clock never stops. Every frame given out is mapped to the stream's frame it came from.
 */
class SoundQueue(rate: Int, private val target: Int, blockFrames: Int) {
    private val ring = SampleRing(rate * 2)
    private val waiting = FrameMap() // over the ring's positions
    private val given = FrameMap() // over the frames given to the track
    private val drift = DriftRule(rate, target)
    private val splice = ShortArray(blockFrames * 2)

    private var nextFrame = Wire.UNKNOWN_FRAME
    private var sent = 0L
    private var buffering = true
    private var quiet = 0 // frames given out since the last message

    private var underruns = 0
    private var dropped = 0
    private var inserted = 0

    /** What the last `state` said. */
    private var playing = false

    data class Counts(val buffered: Int, val underruns: Int, val dropped: Int, val inserted: Int)

    @Synchronized
    fun counts() = Counts(ring.fill, underruns, dropped, inserted)

    @Synchronized
    fun setPlaying(value: Boolean) {
        playing = value
    }

    /** True while music is expected and coming out: a fault of the track counts only then. */
    @Synchronized
    fun isSounding() = playing && !buffering

    @Synchronized
    fun push(firstFrame: Long, samples: ShortArray) {
        val frames = samples.size / 2
        if (frames == 0) return
        quiet = 0
        val gap = if (nextFrame == Wire.UNKNOWN_FRAME) 0L else firstFrame - nextFrame
        // A gap is silence as long as something before it still waits. With the ring empty that time has already gone by.
        // The silence never takes the ring beyond twice the target: a long hole must not become a long delay.
        if (gap > 0 && ring.fill > 0) {
            val silence = minOf(gap, (2L * target - ring.fill).coerceAtLeast(0), ring.free.toLong()).toInt()
            waiting.append(nextFrame, silence)
            ring.writeSilence(silence)
        }
        val kept = minOf(frames, ring.free)
        waiting.append(firstFrame, kept)
        ring.write(samples, 0, kept)
        dropped += frames - kept
        nextFrame = firstFrame + kept
    }

    /** Fills [block], of the size given at the start, with the next frames. */
    @Synchronized
    fun take(block: ShortArray) {
        val frames = block.size / 2
        quiet = minOf(quiet + frames, Int.MAX_VALUE / 2)
        if (buffering) {
            // The tail of a pause may be shorter than the target: it must not wait for the next song.
            val tail = !playing && ring.fill > 0 && quiet >= target
            if (ring.fill < target && !tail) {
                block.fill(0)
                given.append(Wire.UNKNOWN_FRAME, frames)
                sent += frames
                return
            }
            buffering = false
            drift.restart(ring.fill)
        }

        val fill = ring.fill
        if (fill < frames) {
            ring.peek(0, block, fill)
            block.fill(0, fill * 2, block.size)
            giveOut(ring.taken, fill)
            given.append(Wire.UNKNOWN_FRAME, frames - fill)
            sent += frames - fill
            ring.skip(fill)
            buffering = true
            if (playing) underruns++
            return
        }

        val step = if (playing) drift.step(fill, frames) else 0
        ring.peek(0, block, frames)
        when {
            step > 0 && fill >= frames + step -> {
                ring.peek(step, splice, frames)
                blend(block, splice, 0, frames)
                giveOut(ring.taken + step, frames)
                ring.skip(frames + step)
                dropped += step
            }
            step < 0 && -step < frames -> {
                block.copyInto(splice)
                blend(block, splice, step, frames)
                giveOut(ring.taken, frames)
                ring.skip(frames + step)
                inserted -= step
            }
            else -> {
                giveOut(ring.taken, frames)
                ring.skip(frames)
            }
        }
    }

    /** The stream's frame at a position of the track; [Wire.UNKNOWN_FRAME] in the silence of a wait. */
    @Synchronized
    fun streamFrameAt(position: Long): Long = given.frameAt(minOf(position, sent - 1))

    /** Passes from [block] to [other] (read [shift] frames away) along the block, so that no step is heard. */
    private fun blend(block: ShortArray, other: ShortArray, shift: Int, frames: Int) {
        for (frame in 0 until frames) {
            val weight = (frame + 1).toFloat() / frames
            val from = maxOf(0, frame + shift)
            for (side in 0..1) {
                val at = frame * 2 + side
                block[at] = (block[at] * (1 - weight) + other[from * 2 + side] * weight).roundToInt().toShort()
            }
        }
    }

    private fun giveOut(from: Long, frames: Int) {
        var at = from
        var left = frames
        while (left > 0) {
            val run = waiting.runAt(at)
            val length = if (run <= 0) left else minOf(run, left.toLong()).toInt()
            given.append(waiting.frameAt(at), length)
            at += length
            left -= length
        }
        sent += frames
    }
}

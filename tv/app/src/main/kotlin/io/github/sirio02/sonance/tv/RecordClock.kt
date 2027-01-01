package io.github.sirio02.sonance.tv

/**
 * The record's angle at the frame that is heard. States wait here until their frame sounds; between two of them the record
 * goes on at its speed. Written by the network's thread, read by the screen's.
 */
class RecordClock(private val rate: Int) {
    private val pending = ArrayDeque<Message.State>()
    private var current: Message.State? = null
    private var lastAngle = 0f
    private var lastNanos = 0L

    @Synchronized
    fun add(state: Message.State) {
        if (!state.angle.isFinite() || !state.turn.isFinite()) return
        if (pending.size >= MAX_PENDING) pending.removeFirst()
        pending.addLast(state)
    }

    /**
     * [heardFrame] is the stream's frame at the loudspeaker at [nanos], or [Wire.UNKNOWN_FRAME] when none sounds (a pause, a
     * hole, the wait before the start). A still state is then taken at once: it may name a frame that never comes. A turning
     * one waits for its sound.
     */
    @Synchronized
    fun angle(heardFrame: Long, nanos: Long): Float {
        if (heardFrame == Wire.UNKNOWN_FRAME) {
            val still = pending.indexOfLast { it.turn == 0f && !it.playing }
            if (still >= 0) {
                repeat(still) { pending.removeFirst() }
                val state = pending.removeFirst()
                current = state
                lastAngle = state.angle
            } else {
                lastAngle += (current?.turn ?: 0f) * seconds(nanos - lastNanos)
            }
        } else {
            while (pending.isNotEmpty() && pending.first().frame <= heardFrame) current = pending.removeFirst()
            val state = current
            if (state != null) {
                lastAngle = (state.angle + state.turn * ((heardFrame - state.frame).toDouble() / rate)).mod(360.0).toFloat()
            }
        }
        lastAngle = lastAngle.mod(360f)
        lastNanos = nanos
        return lastAngle
    }

    private fun seconds(nanos: Long): Float = (nanos.coerceIn(0L, 1_000_000_000L) / 1e9).toFloat()

    private companion object {
        const val MAX_PENDING = 256
    }
}
